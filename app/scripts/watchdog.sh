#!/bin/bash
# 看门狗：网关保活 + 源码变了重建前端 + 日志轮转。由 cmd/main 以 setsid 启动。
# 网页界面由网关自己托管（Webapp），这里不拉任何额外进程。
set -u

. "$(dirname "$0")/lib.sh"
LOG_TAG=watchdog

export HOME="$DATA_DIR"
export HERMES_HOME="$DATA_DIR"
export PATH="$GIT_BIN_PREFIX$HOME_DIR/bin:/usr/local/bin:/usr/bin:/bin"

INTERVAL=${HERMES_WATCHDOG_INTERVAL:-30}
LOG_MAX_BYTES=${HERMES_WATCHDOG_LOG_MAX:-20000000}   # 20MB 轮转
REBUILD_RETRY=${HERMES_REBUILD_RETRY:-600}           # 重建失败后 10 分钟内不再重试

rotate_log() {
    local f=$1 sz
    [ -f "$f" ] || return 0
    sz=$(stat -c %s "$f" 2>/dev/null || echo 0)
    [ "$sz" -ge "$LOG_MAX_BYTES" ] || return 0
    mv -f "$f" "$f.1" 2>/dev/null || return 0
    : > "$f" 2>/dev/null || true
}

warn_once() {   # warn_once <key> <message>：同一件事一小时只记一次
    local key="$VAR_DIR/.warn_$1"
    if [ ! -f "$key" ] || [ $(( $(date +%s) - $(stat -c %Y "$key" 2>/dev/null || echo 0) )) -gt 3600 ]; then
        log "$2"
        : > "$key"
    fi
}

# 以自身 PID 覆盖 pid 文件（setsid 下 $! 可能不是脚本自身）
echo $$ > "$WATCHDOG_PID"

# 已被主脚本停掉（pid 文件被删）就退出
while [ -f "$WATCHDOG_PID" ] && [ "$(read_pid "$WATCHDOG_PID")" = "$$" ]; do
    rotate_log "$VAR_DIR/gateway.log"
    rotate_log "$VAR_DIR/rebuild-dist.log"
    rotate_log "$LOG_FILE"

    if [ ! -x "${PY_BIN:-}" ] || [ ! -x "$HERMES_BIN" ]; then
        warn_once no_python "WARNING: 解释器或入口缺失（PY_BIN=${PY_BIN:-none}），暂停保活"
        sleep "$INTERVAL"; continue
    fi
    if ! have_src; then
        warn_once no_src "WARNING: 源码目录缺失（$SRC_DIR），暂停保活"
        sleep "$INTERVAL"; continue
    fi

    # 源码与 dist 不同步（hermes update 之后）→ 后台重建，旧 dist 继续服务
    # 每 10 轮才查一次 git：源码变更不紧急，没必要每 30 秒 spawn 两个 git 进程
    round=$(( ${round:-0} + 1 ))
    if [ $(( round % 10 )) -eq 1 ]; then
        cur_head=$(git -c "safe.directory=$SRC_DIR" -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || true)
    else
        cur_head=${cur_head:-}
    fi
    if [ -n "$cur_head" ] && [ "$cur_head" != "$(cat "$DIST_MARK" 2>/dev/null)" ] \
       && [ -x "$APP_DIR/scripts/rebuild-dist.sh" ]; then
        last_fail=$(cat "$VAR_DIR/.rebuild_last_fail" 2>/dev/null || echo 0)
        if [ $(( $(date +%s) - last_fail )) -lt "$REBUILD_RETRY" ]; then
            warn_once rebuild_backoff "上次前端重建失败，${REBUILD_RETRY}s 内不再重试（见 $VAR_DIR/rebuild-dist.log）"
        elif flock -n "$VAR_DIR/rebuild-dist.lock" -c true 2>/dev/null; then
            log "dist stale for ${cur_head:0:10}, rebuilding in background"
            setsid nohup "$APP_DIR/scripts/rebuild-dist.sh" >> "$VAR_DIR/rebuild-dist.out" 2>&1 &
        fi
    fi

    # 网关不在就拉起来（它同时提供网页与消息渠道）
    if ! pid_alive "$GATEWAY_PID" || ! own_pid "$(read_pid "$GATEWAY_PID" 2>/dev/null)"; then
        gw_ts=$(cat "$VAR_DIR/.last_gw_restart" 2>/dev/null || echo 0)
        if [ $(( $(date +%s) - gw_ts )) -lt 60 ]; then
            sleep "$INTERVAL"; continue
        fi
        echo "$(date +%s)" > "$VAR_DIR/.last_gw_restart"
        log "gateway down, restarting"
        setsid nohup "$HERMES_BIN" gateway run --replace >> "$VAR_DIR/gateway.log" 2>&1 &
        echo $! > "$GATEWAY_PID"
    fi

    # 网页端口探活：用户把 webapp 关掉时不报错，只在应当有网页时才记
    if [ "$(webapp_cfg_value enabled 2>/dev/null)" != "false" ]; then
        if ! curl -sf -o /dev/null --max-time 3 "http://127.0.0.1:${WEB_PORT}/"; then
            now_ts=$(date +%s); last_ts=$(cat "$VAR_DIR/.last_web_warn" 2>/dev/null || echo 0)
            if [ $((now_ts - last_ts)) -ge 300 ]; then
                echo "$now_ts" > "$VAR_DIR/.last_web_warn"
                log "webapp not answering on :${WEB_PORT} (gateway pid=$(read_pid "$GATEWAY_PID" 2>/dev/null))"
            fi
        fi
    fi

    sleep "$INTERVAL"
done
log "watchdog exiting"