#!/bin/bash
# 公共路径与工具函数，生命周期脚本统一 source 本文件。
# 路径从脚本自身位置 / TRIM_* 推导，不硬编码 appname。

SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# installed: .../target/scripts → APP_DIR=.../target ; APP_ROOT=/var/apps/<app>
# project:   <proj>/scripts       → APP_DIR=<proj>
if [ -n "${TRIM_APPDEST:-}" ]; then
    APP_DIR=$TRIM_APPDEST
else
    APP_DIR=$(dirname "$SELF_DIR")
    # 从 cmd/ 被直接调用时，APP_DIR 会是 /var/apps/<app>，而脚本在 .../target/scripts
    [ -d "$APP_DIR/scripts" ] || [ ! -d "$APP_DIR/target/scripts" ] || APP_DIR="$APP_DIR/target"
fi
APP_ROOT=$(dirname "$APP_DIR")
HOME_DIR=${TRIM_PKGHOME:-$APP_ROOT/home}
VAR_DIR=${TRIM_PKGVAR:-$APP_ROOT/var}

DATA_DIR="$HOME_DIR/data"
SRC_DIR="$HOME_DIR/src"                                   # 内核源码，target 会被升级替换故放 PKGHOME
DIST_MARK="$DATA_DIR/.dist_commit"                        # dist 对应的源码 commit
WEBAPP_DIST="$SRC_DIR/apps/desktop/dist-webapp"           # 网页界面（网关自带的 Webapp 渲染器）

# 两个解释器：BOOT_PY 只用来点火 PM，PY_BIN 是运行服务/重建前端的那份
BOOT_PY="$HOME_DIR/python/bin/python3"
resolve_py() {
    local c
    for c in $(ls -d "$DATA_DIR"/tools/python-3.14*/bin/python3 2>/dev/null | sort -Vr); do
        [ -x "$c" ] && { echo "$c"; return 0; }
    done
    return 1
}
PY_BIN=$(resolve_py || true)
HERMES_BIN="$HOME_DIR/bin/hermes"

# fnOS 自带 git 2.39.5 版本偏旧；git 应用包的 2.56.1 存在就排到 PATH 最前（结尾带冒号，直接拼 PATH）
GIT_BIN_PREFIX=""
[ -x /var/apps/git/target/bin/git ] && GIT_BIN_PREFIX="/var/apps/git/target/bin:"

# 端口：以用户配置为准（config.yaml 的 webapp.port），读不到再回退打包写入的 config/web_port
# 两个来源必须同源，否则用户在配置里改了端口，watchdog/status 会一直报“9219 不应答”。
webapp_cfg_value() {   # webapp_cfg_value <enabled|host|port>
    local cfg="$HOME_DIR/data/config.yaml" key=$1
    [ -r "$cfg" ] || return 0
    awk -v key="$key" '
        /^webapp:[[:space:]]*(#.*)?$/ { inb = 1; next }
        inb && /^[^[:space:]#]/ { exit }
        inb && $0 ~ ("^[[:space:]]+" key ":") {
            sub("^[[:space:]]+" key ":[[:space:]]*", "")
            sub(/[[:space:]]*#.*/, "")
            gsub(/["\047]/, "")
            print
            exit
        }
    ' "$cfg"
}
WEB_PORT=${HERMES_WEB_PORT:-}
if [ -z "$WEB_PORT" ]; then
    WEB_PORT=$(webapp_cfg_value port)
    [ -n "$WEB_PORT" ] || WEB_PORT=$(cat "$APP_DIR/config/web_port" 2>/dev/null || true)
    [ -n "$WEB_PORT" ] || WEB_PORT=9219
fi
LOG_FILE="$VAR_DIR/info.log"

# fnOS 的 git helper 目录有时指向不存在的路径，git 就认不出 remote-https（网页更新失败）
if command -v git >/dev/null 2>&1; then
    ge=$(git --exec-path 2>/dev/null)
    if [ ! -e "$ge/git-remote-https" ]; then
        for c in /usr/lib/git-core /usr/libexec/git-core /usr/lib/git; do
            [ -e "$c/git-remote-https" ] && { export GIT_EXEC_PATH="$c"; break; }
        done
    fi
    unset ge
fi
export NPM_CONFIG_REGISTRY="${NPM_CONFIG_REGISTRY:-https://registry.npmmirror.com}"

# 包里带预构建的 TUI（没有 node_modules），Webapp 的终端复用它，避免在设备上现编
configure_bundled_tui() {
    local tui_dir="$SRC_DIR/ui-tui"
    [ -f "$tui_dir/dist/entry.js" ] || return 0    # 首次安装时 src 还没铺，静默跳过
    export HERMES_TUI_DIR="${HERMES_TUI_DIR:-$tui_dir}"
}

GATEWAY_PID="$VAR_DIR/gateway.pid"
WATCHDOG_PID="$VAR_DIR/watchdog.pid"

mkdir -p "$VAR_DIR" 2>/dev/null || true

log() {
    local msg; msg="$(date '+%Y-%m-%d %H:%M:%S') - [${LOG_TAG:-app}] $*"
    echo "$msg"
    echo "$msg" >> "$LOG_FILE" 2>/dev/null || true
}

die() {
    log "ERROR: $*"
    [ -n "${TRIM_TEMP_LOGFILE:-}" ] && echo "$*" > "$TRIM_TEMP_LOGFILE" 2>/dev/null
    exit 1
}

pid_alive() {
    local f=$1 p
    [ -r "$f" ] || return 1
    p=$(head -n1 "$f" 2>/dev/null | tr -d '[:space:]')
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null
}

read_pid() { head -n1 "$1" 2>/dev/null | tr -d '[:space:]'; }

# pid 文件可能指向被系统回收复用的 pid；下手前确认命令行属于本应用。
# 同时比对字面路径与 realpath：HOME_DIR 常见是 /var/apps/<app>/home 这类软链，
# 而进程命令行里是它解析后的真实路径（/vol1/@apphome/<app>/...）。
own_pid() {
    local p=$1 cmd real_home real_app
    [ -r "/proc/$p/cmdline" ] || return 1
    cmd=$(tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null)
    real_home=$(readlink -f "$HOME_DIR" 2>/dev/null || echo "$HOME_DIR")
    real_app=$(readlink -f "$APP_ROOT" 2>/dev/null || echo "$APP_ROOT")
    case "$cmd" in
        *"$HOME_DIR"*|*"$APP_ROOT"*|*"$real_home"*|*"$real_app"*) return 0 ;;
        *) return 1 ;;
    esac
}

stop_pid_file() {
    local f=$1 p
    p=$(read_pid "$f")
    if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
        if ! own_pid "$p"; then
            log "pid $p 不属于本应用（命令行不匹配），跳过不杀"
            rm -f "$f"; return 0
        fi
        kill -TERM "$p" 2>/dev/null || true
        for _ in 1 2 3 4 5; do
            kill -0 "$p" 2>/dev/null || break
            sleep 1
        done
        kill -KILL "$p" 2>/dev/null || true
    fi
    rm -f "$f"
}

# 只清理本安装目录下的进程，绝不误伤同机其它 Hermes。
# 路径变量为空时直接跳过：pkill -f "" 会匹配整机所有进程。
kill_own_processes() {
    local pat patterns=()
    # 路径变量缺失时绝不能拼出 "/src"、"/tools/python" 这种超宽模式
    [ -n "${HOME_DIR:-}" ] && [ -n "${DATA_DIR:-}" ] && [ -n "${APP_DIR:-}" ] \
        || { log "WARNING: 路径变量未定义，跳过进程清理"; return 0; }
    for pat in "$DATA_DIR/tools/python" "$HOME_DIR/src" "$HOME_DIR/bin/hermes" \
               "$APP_DIR/scripts/watchdog.sh"; do
        case "$pat" in
            /?*) patterns+=("$pat") ;;
        esac
    done
    [ "${#patterns[@]}" -gt 0 ] || { log "WARNING: 路径变量为空，跳过进程清理"; return 0; }
    for pat in "${patterns[@]}"; do
        pkill -TERM -f "$pat" 2>/dev/null || true
    done
    sleep 1
    for pat in "${patterns[@]}"; do
        pkill -KILL -f "$pat" 2>/dev/null || true
    done
}

# 停掉整套服务（看门狗先停，否则它会把 gateway 拉回来）
stop_all() {
    stop_pid_file "$WATCHDOG_PID"
    stop_pid_file "$GATEWAY_PID"
    kill_own_processes
}

have_src() {
    [ -f "$SRC_DIR/pyproject.toml" ]
}

configure_bundled_tui
