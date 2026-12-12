#!/bin/bash
# 源码提交变了（hermes update 之后）→ 后台重建 Webapp 渲染器与 TUI。
# 由 watchdog.sh 在 HEAD 与 $DIST_MARK 不一致时拉起；flock 保证只有一个在跑。
# 重建期间旧渲染器继续服务，成功后写回 marker。
set -u
. "$(dirname "$0")/lib.sh"
LOG_TAG=rebuild-dist

export HOME="$DATA_DIR"
export HERMES_HOME="$DATA_DIR"
# 重建要用 pnpm/node，把 PM 管理的工具链排到 PATH 最前
for d in "$DATA_DIR"/tools/pnpm-*/ "$DATA_DIR"/tools/node-*/bin/; do
    [ -d "$d" ] && PATH="${d%/}:$PATH"
done
export PATH="$GIT_BIN_PREFIX$HOME_DIR/bin:$PATH"
# 直接用包内 CPython 跑（不经过 hermes 入口），要自己把源码挂上 sys.path
export PYTHONPATH="$SRC_DIR${PYTHONPATH:+:$PYTHONPATH}"

[ -x "$PY_BIN" ] || { log "no python, skip rebuild"; exit 0; }
have_src || { log "no src, skip rebuild"; exit 0; }

HEAD=$(git -c "safe.directory=$SRC_DIR" -C "$SRC_DIR" rev-parse HEAD 2>/dev/null) || { log "no git HEAD, skip"; exit 0; }
[ "$HEAD" = "$(cat "$DIST_MARK" 2>/dev/null)" ] && exit 0

# 串行化：拿不到锁说明已有重建在跑
exec 9>"$VAR_DIR/rebuild-dist.lock"
flock -n 9 || { log "another rebuild running, skip"; exit 0; }

log "source moved to ${HEAD:0:10}, rebuilding dist"
if "$PY_BIN" - "$SRC_DIR" <<'PY' >> "$VAR_DIR/rebuild-dist.log" 2>&1
import sys
from pathlib import Path
root = Path(sys.argv[1])
from hermes_cli.source_build import build_source_tui, source_build_env

ok = True
try:
    from hermes_cli.webapp import prepare_webapp_renderer
    prepare_webapp_renderer(root)
    print("webapp build: True", flush=True)
except Exception as exc:
    ok = False
    print("webapp build failed:", exc, flush=True)
    try:
        from hermes_cli.webapp import mark_webapp_stale
        mark_webapp_stale(root)
    except Exception:
        pass
try:
    build_source_tui(root, env=source_build_env())
    print("tui build: True", flush=True)
except Exception as exc:
    print("tui build failed:", exc, flush=True)
sys.exit(0 if ok else 1)
PY
then
    echo "$HEAD" > "$DIST_MARK"
    rm -f "$VAR_DIR/.rebuild_last_fail"
    log "dist rebuilt for ${HEAD:0:10}"
else
    # 记下失败时间，watchdog 据此退避（否则每 30 秒重跑一次完整构建）
    date +%s > "$VAR_DIR/.rebuild_last_fail" 2>/dev/null || true
    log "dist rebuild failed, see $VAR_DIR/rebuild-dist.log（已退避 ${HERMES_REBUILD_RETRY:-600}s）"
fi
