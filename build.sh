#!/bin/bash
# 打包脚本：把指定 Hermes 源码版本打成 fpk。
#
#   ./build.sh --from /vol1/@apphome/hermes-agent/src --no-web   # 用本机已构建源码（会先复制，不改原目录）
#   ./build.sh --tag 2026.10.30                                  # 克隆并构建前端（需网络）
#
# 可选: --version <pkgver> --kernel-version <tag> --port <port>
#       --no-web  复用已建好的前端产物
#       --in-place 直接在你给的源码目录上动手（默认先复制，避免删 tests/、改工作树）
#
# 默认值来自 build.env（PKG_VERSION / PKG_GIT_ACCEL），命令行参数优先。
# 产物: <项目根>/<appname>-<版本>.fpk（旧包会被清理，只留最新一个）
# 说明: 所有组装都在 .build/ 里做，项目目录只保留脚本与配置。
set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
# node 优先用 PATH 里的（CI/开发机）
NODE_BIN=${NODE_BIN:-$(dirname "$(command -v node 2>/dev/null || echo /usr/bin/node)")}
# fnOS 的 git fpk 有 --exec-path 指向不存在的目录，指回系统 git-core
if [ ! -d "$(git --exec-path 2>/dev/null)" ]; then export GIT_EXEC_PATH=/usr/lib/git-core; fi
WORK="$ROOT/.build"
PKG="$WORK/pkg"

SRC=""
TAG=""
DO_WEB=1
APPNAME="hermes-agent"   # 应用名固定：manifest 与 app/ui/config 里的 launch name 都按它写
# 本地与 CI 共用 build.env 的默认值（版本号、加速前缀）；命令行参数仍然优先。
# 注意：内核版本/commit 不从这里取——必须来自 --tag/--commit 或源码 .git，
# 否则用旧源码打新包会把戳记写错。
[ -f "$ROOT/build.env" ] && . "$ROOT/build.env"
VERSION="${PKG_VERSION:-0.0.0}"
KERNEL_VERSION=""
COMMIT=""
COMMIT_DATE=""
PORT="9219"

while [ $# -gt 0 ]; do
    case "$1" in
        --from) SRC="$2"; shift 2 ;;
        --tag) TAG="$2"; shift 2 ;;
        --no-web) DO_WEB=0; shift ;;
        --version) VERSION="$2"; shift 2 ;;
        --kernel-version) KERNEL_VERSION="$2"; shift 2 ;;
        --commit) COMMIT="$2"; shift 2 ;;
        --commit-date) COMMIT_DATE="$2"; shift 2 ;;
        --port) PORT="$2"; shift 2 ;;
        --in-place) IN_PLACE=1; shift ;;
        -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 0 ;;
        *) echo "unknown arg: $1" >&2; exit 2 ;;
    esac
done

[ -n "$SRC" ] || [ -n "$TAG" ] || { echo "需要 --from <dir> 或 --tag <tag>" >&2; exit 2; }

rm -rf "$WORK"
mkdir -p "$PKG/app"

# ---------------------------------------------------------------- 源码
if [ -n "$TAG" ]; then
    echo ">>> clone tag $TAG"
    SRC="$WORK/src"
    ok=0
    for URL in \
        "https://ghproxy.net/https://github.com/NousResearch/hermes-agent.git" \
        "https://github.com/NousResearch/hermes-agent.git"
    do
        if git clone --depth 1 --branch "$TAG" "$URL" "$SRC" 2>/dev/null; then ok=1; break; fi
    done
    [ "$ok" = 1 ] || { echo "clone failed (tag=$TAG)"; exit 1; }
elif [ "${IN_PLACE:-0}" != "1" ]; then
    # 打包会对源码做 sparse-checkout、删 tests/website、git checkout -- .
    # 默认先复制一份再动手，绝不改你给的目录（--in-place 可关闭，用于一次性构建机）。
    echo ">>> copy source to work dir: $SRC -> $WORK/src"
    mkdir -p "$WORK"
    cp -a --reflink=auto "$SRC" "$WORK/src" || { echo "source copy failed"; exit 1; }
    SRC="$WORK/src"
fi
[ -f "$SRC/pyproject.toml" ] || { echo "not a hermes source tree: $SRC" >&2; exit 1; }

# ---------------------------------------------------------------- 前端构建
if [ "$DO_WEB" = 1 ]; then
    export PATH="$NODE_BIN:$PATH"
    command -v node >/dev/null || { echo "node not found ($NODE_BIN)"; exit 1; }
    node -v
    echo ">>> build ui-tui"
    ( cd "$SRC/ui-tui" && npm ci --no-audit --no-fund && npm run build )
    [ -f "$SRC/ui-tui/dist/entry.js" ] || { echo "ui-tui dist missing"; exit 1; }
    echo ">>> build webapp"
    ( cd "$SRC" && node apps/desktop/scripts/build-webapp.mjs )
fi
# 网页界面由网关自带 Webapp 托管，渲染器必须在包里，否则装完 9219 没界面
[ -f "$SRC/apps/desktop/dist-webapp/index.html" ] || {
    echo "ERROR: 缺少 apps/desktop/dist-webapp（Webapp 渲染器），先跑 hermes webapp --build-only" >&2
    exit 1
}

[ -s "$SRC/ui-tui/dist/entry.js" ] || { echo "缺少预构建终端 ui-tui/dist/entry.js，停止打包" >&2; exit 1; }

# ---------------------------------------------------------------- 组装包根
echo ">>> assemble package"
cp -r "$ROOT/manifest" "$ROOT/cmd" "$ROOT/config" "$ROOT/wizard" \
      "$ROOT/ICON.PNG" "$ROOT/ICON_256.PNG" "$PKG/"
cp -r "$ROOT/app/ui" "$ROOT/app/scripts" "$ROOT/app/config" "$PKG/app/"

# 内置 Python 3.14（Hermes 0.21+ 依赖全部以 >=3.14 为条件，系统 3.11 会装出空依赖）
PYSRC=${HERMES_PYTHON_DIR:-$ROOT/.cache/python314}
# 打包脚本里的内置 Python 调用统一走这个变量（CI 是系统 python3，本机可指 PM 那份）
PYTHON=${PYTHON:-python3}
if [ -x "$PYSRC/bin/python3" ]; then
    echo ">>> bundling python: $PYSRC"
    # -L 解引用：$PYSRC 可能本身是个软链（uv 的 managed python），
    # 直接 cp -a 会把链接原样打进包里，装到用户机器上就指向构建机的路径。
    cp -aL "$PYSRC" "$PKG/app/python"
    if [ -L "$PKG/app/python" ] || [ ! -x "$PKG/app/python/bin/python3" ] || [ -L "$PKG/app/python/bin/python3" ]; then
        echo "ERROR: 包内 python 不是真文件（软链或缺失），打包停止" >&2; exit 1
    fi
else
    echo "ERROR: 未找到内置 Python 3.14（$PYSRC）；没有它安装必失败，先放到该路径或设 HERMES_PYTHON_DIR" >&2; exit 1
fi
mkdir -p "$PKG/app/src"

# 源码带 .git 时用 sparse 把 tests/website 从工作区拿掉，让索引与工作区一致，
# 包里 .git 的 status 才是干净的（网页更新不会因脏树拒绝）。
if [ -d "$SRC/.git" ] && { [ -d "$SRC/tests" ] || [ -d "$SRC/website" ]; }; then
    ( set +e
      git -C "$SRC" config core.fileMode false
      git -C "$SRC" checkout -- . 2>/dev/null
      echo ">>> preparing sparse checkout (exclude tests/apps/website)"
      git -C "$SRC" sparse-checkout init --no-cone
      printf '/*\n!/tests/\n!/website/\n' > "$SRC/.git/info/sparse-checkout"
      git -C "$SRC" read-tree -mu HEAD 2>&1 | grep -v "not uptodate" | head -3
      git -C "$SRC" sparse-checkout reapply 2>&1 | grep -v "not uptodate" | head -3
      git -C "$SRC" checkout -- . 2>/dev/null
      # apps/ 必须保留：npm workspaces 要扫 apps/* 才能链好 @hermes/shared，
      # 排掉它用户机器上任何一次 dist 重建都会挂在 Cannot find module '@hermes/shared'。
      rm -rf "$SRC/tests" "$SRC/website" 2>/dev/null
      echo ">>> source: files=$(git -C "$SRC" ls-files | wc -l) dirty=$(git -C "$SRC" status --porcelain | wc -l)"
      set -e
    )
fi

tar -C "$SRC" -cf - \
    --exclude='node_modules' \
    --exclude='*/node_modules' \
    --exclude='__pycache__' \
    --exclude='*.pyc' \
    --exclude='.venv' \
    --exclude='.mypy_cache' \
    --exclude='.pytest_cache' \
    . | tar -C "$PKG/app/src" -xf -

# ---------------------------------------------------------------- 包内 .git
# 包里带上游真 .git（真分支、真历史），Web 的「更新 Hermes」靠它 fetch。
# 安装期不跑 git，纯复制；代价是 .git 里带上游对象。
if [ -d "$PKG/app/src/.git" ]; then
    # 国内直连 GitHub 很慢：配一条 insteadOf 加速前缀，origin 地址不用改。
    if [ -n "${PKG_GIT_ACCEL:-}" ]; then
        git -C "$PKG/app/src" config "url.${PKG_GIT_ACCEL}/https://github.com/.insteadOf" "https://github.com/"
        echo ">>> accel -> $PKG_GIT_ACCEL"
    fi
    ( cd "$PKG/app/src" || exit 0
      git config core.fileMode false
      git config commit.gpgsign false
      echo ">>> embedded .git: HEAD=$(git rev-parse --short HEAD 2>/dev/null) status=$(git status --porcelain 2>/dev/null | wc -l) dirty"
    )
fi

# ---------------------------------------------------------------- manifest / 版本
# 仓库里的 manifest 是模板（版本/端口/checksum 都是占位值），build.sh 在打包副本上覆盖。
# 占位符被改掉说明模板被手工改过，直接停，避免打出带脏值的包。
grep -q '^checksum[[:space:]]*= *CHECKSUM_PLACEHOLDER' "$PKG/manifest" || {
    echo "ERROR: manifest 的 checksum 不是占位符（仓库模板被改过？）" >&2; exit 1; }
grep -q '^changelog[[:space:]]*= *CHANGELOG_PLACEHOLDER' "$PKG/manifest" || {
    echo "ERROR: manifest 的 changelog 不是占位符（仓库模板被改过？）" >&2; exit 1; }
sed -i -E "s/^appname[[:space:]]*=.*/appname               = $APPNAME/; s/^version[[:space:]]*=.*/version               = $VERSION/; s/^service_port[[:space:]]*=.*/service_port          = $PORT/; s/^desktop_applaunchname[[:space:]]*=.*/desktop_applaunchname = $APPNAME.Application/" "$PKG/manifest"
sed -i -E "s/\"port\": *\"[0-9]+\"/\"port\": \"$PORT\"/" "$PKG/app/ui/config"
echo "$PORT" > "$PKG/app/config/web_port"
# 端口写在三处（manifest / ui 入口 / web_port），必须一致，否则应用中心入口和网关监听对不上
[ "$(cat "$PKG/app/config/web_port")" = "$PORT" ] \
    && grep -q "\"port\": \"$PORT\"" "$PKG/app/ui/config" \
    && grep -q "^service_port *\(= *\|: *\)$PORT$" "$PKG/manifest" || {
    echo "ERROR: 端口未同步（manifest / app/ui/config / config/web_port 应都是 $PORT）" >&2; exit 1; }

if [ -z "$KERNEL_VERSION" ]; then KERNEL_VERSION="${TAG:-}"; fi
if [ -z "$KERNEL_VERSION" ] && [ -d "$SRC/.git" ]; then
    KERNEL_VERSION=$(git -C "$SRC" describe --tags --always 2>/dev/null || true)
fi
[ -n "$KERNEL_VERSION" ] || KERNEL_VERSION=$(date +%Y.%m.%d)

# 内核 commit：--commit 显式给 > 源码 .git > 源码里已有的有效 install-stamp.json。
# 这一步必须做对：Hermes 的 get_version_info() 把全零 commit 当「占位符」，
# 直接掉到 unknown（踩过：从解包后的 src 打包，Web 一直显示 version: unknown）。
if [ -z "$COMMIT" ] && [ -d "$SRC/.git" ]; then
    COMMIT=$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)
    [ -n "$COMMIT_DATE" ] || COMMIT_DATE=$(git -C "$SRC" log -1 --format=%ct 2>/dev/null || true)
fi
if [ -z "$COMMIT" ] && [ -f "$SRC/install-stamp.json" ]; then
    COMMIT=$("$PYTHON" -c 'import json,sys
d=json.load(open(sys.argv[1]))
c=(d.get("commit") or "").strip()
print("" if not c or set(c)<={"0"} else c)' "$SRC/install-stamp.json" 2>/dev/null || true)
    [ -n "$COMMIT_DATE" ] || COMMIT_DATE=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("commitDate") or "")' "$SRC/install-stamp.json" 2>/dev/null || true)
fi
mkdir -p "$PKG/app/config/bootstrap"
printf 'HERMES_VERSION=%s\n' "$KERNEL_VERSION" > "$PKG/app/config/bootstrap/hermes-version.env"
# 包自身版本：安装期 appcenter 还没把 manifest 落到 /var/apps/<app>/，只能自带一份
{
    printf 'PKG_VERSION=%s\n' "$VERSION"
    printf 'PKG_COMMIT=%s\n' "$COMMIT"
} > "$PKG/app/config/bootstrap/package-version.env"
echo ">>> kernel=$KERNEL_VERSION package=$VERSION appname=$APPNAME port=$PORT"

# 应用中心里显示的更新说明：每次打包按实际内容生成，不再是一句写死的文案
CHLOG="内核 ${KERNEL_VERSION} · 包 ${VERSION} · ${COMMIT:0:8} · $(date -u +%Y-%m-%d)"
"$PYTHON" - "$PKG/manifest" "$CHLOG" <<'PY'
import pathlib, re, sys
path, text = pathlib.Path(sys.argv[1]), sys.argv[2]
s = path.read_text(encoding="utf-8")
s2 = re.sub(r"^changelog\s*=.*$", lambda _m: f"changelog             = {text}", s, count=1, flags=re.M)
if s2 == s:
    raise SystemExit("build.sh: manifest 里没有 changelog 行")
path.write_text(s2, encoding="utf-8")
print(">>> changelog:", text)
PY

# ---------------------------------------------------------------- 安装戳（版本溯源）
# Hermes 的 get_version_info() 取 install-stamp.json → .git → unknown；pyproject 里是 0.0.0，
# 不写戳 Web 界面会显示 unknown。
# 用上游自带的 scripts/write_install_stamp.py 生成，updateMechanism 用 app-installer（应用中心装）。
if [ -f "$SRC/scripts/write_install_stamp.py" ]; then
    STAMP_ARGS=(--base-version "$KERNEL_VERSION" --distance 0 --update-mechanism app-installer --source fpk)
    [ -n "$COMMIT" ] && STAMP_ARGS+=(--commit "$COMMIT")
    [ -n "$COMMIT_DATE" ] && STAMP_ARGS+=(--commit-date "$COMMIT_DATE")
    if ( cd "$SRC" && "$PYTHON" scripts/write_install_stamp.py \
            -o "$PKG/app/src/install-stamp.json" "${STAMP_ARGS[@]}" ) >>"$WORK/build.log" 2>&1; then
        echo ">>> install-stamp: $(sed -n 's/.*"commit": "\(.\{8\}\).*/\1/p' "$PKG/app/src/install-stamp.json") @ $KERNEL_VERSION"
    else
        echo "NOTE: 上游 stamp 脚本失败，改用下面的兜底写入（$(tail -1 "$WORK/build.log" 2>/dev/null | cut -c1-80)）"
    fi
else
    echo "WARNING: 源码里没有 scripts/write_install_stamp.py，跳过版本戳" >&2
fi

# 兜底校验：戳里的 commit 必须非全零，否则 Hermes 当占位符 → Web 显示 unknown。
# 这里直接按 $COMMIT 重写关键字段，不依赖上游脚本的入参行为。
"$PYTHON" - "$PKG/app/src/install-stamp.json" "$COMMIT" "$COMMIT_DATE" "$KERNEL_VERSION" <<'PY'
import json, sys, pathlib
path, commit, cdate, ver = sys.argv[1:5]
p = pathlib.Path(path)
d = json.loads(p.read_text()) if p.is_file() else {}
if not commit or set(commit) <= {"0"}:
    sys.exit("build.sh: 没有可用的内核 commit（用 --commit 指定，或从带 .git 的源码打包）")
d["commit"] = commit
if cdate:
    try:
        d["commitDate"] = int(cdate)
    except ValueError:
        pass
d.setdefault("schemaVersion", 2)
d["baseVersion"] = ver
d["displayVersion"] = ver
d["source"] = "fpk"
d["payload"] = "bootstrap"
d["updateMechanism"] = "app-installer"
d.setdefault("distance", 0)
d["dirty"] = False
p.write_text(json.dumps(d, indent=2) + "\n")
print(">>> stamp ok: commit=%s baseVersion=%s" % (commit[:12], ver))
PY

# ---------------------------------------------------------------- 图标约束
"$PYTHON" - "$PKG" <<'PY'
import struct, sys, os
root = sys.argv[1]
for name, size in (("ICON.PNG", 64), ("ICON_256.PNG", 256)):
    d = open(os.path.join(root, name), "rb").read(33)
    w, h = struct.unpack(">II", d[16:24])
    if (w, h) != (size, size):
        sys.exit(f"{name} 必须是 {size}x{size}，实际 {w}x{h}")
print(">>> icons OK")
PY

chmod +x "$PKG"/cmd/* "$PKG"/app/scripts/*.sh

# 打包前清掉字节码：本地跑过 py_compile/测试会留下 __pycache__，进包就是垃圾
find "$PKG/app" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null || true
find "$PKG/app" -name "*.pyc" -delete 2>/dev/null || true

# 钩子在 fnOS 的 payload 目录里执行，那时安装目录的 scripts/ 可能已经不在。
# 把 lib.sh 复制一份进 cmd/，_lib.sh 优先加载它，钩子就不再依赖安装目录状态。
cp -f "$PKG/app/scripts/lib.sh" "$PKG/cmd/lib.sh"
[ -s "$PKG/cmd/lib.sh" ] || { echo "ERROR: cmd/lib.sh 缺失，钩子会加载失败" >&2; exit 1; }

# ---------------------------------------------------------------- 打包（自带实现）
# fpk 就是一个 gzip tar：app.tgz + manifest + cmd/ + config/ + wizard/ + 图标；
# manifest.checksum 必须等于 md5(app.tgz)，fnOS 安装时会校验。
# 不用 fnpack：它是 fnOS 的闭源 SDK 二进制，CI（GitHub 跑 Ubuntu）里没有它，
# 而 CI 出包是我们要的能力，所以这里自己拼——格式由解包实测得出。
echo ">>> packaging (self-contained)"
AT="$WORK/app.tgz"
# 必须含点文件（.git、.package-version…）：用 . 而不是 ls，ls -A 会漏掉它们
( cd "$PKG/app" && tar -czf "$AT" --transform 's|^\./||' . )
SUM=$(md5sum "$AT" | awk '{print $1}')
sed -i -E "s|^checksum[[:space:]]*=.*|checksum              = $SUM|" "$PKG/manifest"
cp -f "$AT" "$PKG/app.tgz"
FPK="$ROOT/$APPNAME-$VERSION.fpk"
( cd "$PKG" && tar -czf "$FPK" app.tgz manifest cmd config wizard ICON.PNG ICON_256.PNG )

# 自检：解包核对 checksum 与成员
X="$WORK/fpkx"; rm -rf "$X"; mkdir -p "$X"; tar xf "$FPK" -C "$X"
SUM2=$(md5sum "$X/app.tgz" | awk '{print $1}')
GOT=$(sed -n 's/^checksum[[:space:]]*=[[:space:]]*//p' "$X/manifest" | tr -d '\r[:space:]')
[ "$SUM" = "$SUM2" ] && [ "$SUM" = "$GOT" ] || {
    echo "自检失败: 计算=$SUM 归档内=$SUM2 manifest=$GOT" >&2; exit 1; }
echo ">>> checksum OK: $SUM"
# 收尾：打包工作区（含 2GB+ 的 python/源码副本）不再需要，清掉；旧 fpk 只留最新的
rm -rf "$WORK"
while IFS= read -r old; do
    [ "$old" = "$FPK" ] && continue
    rm -f "$old" && echo ">>> 清理旧包: $(basename "$old")"
done < <(ls -1t "$ROOT/$APPNAME"-*.fpk 2>/dev/null | tail -n +2)
echo ">>> done: $FPK ($(du -h "$FPK" | cut -f1))"