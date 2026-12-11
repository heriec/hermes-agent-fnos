#!/bin/bash
# 看门狗：服务保活 + 源码变了重建 dist。由 cmd/main 以 setsid 启动。

. "$(dirname "$0")/lib.sh"
LOG_TAG=watchdog

export HOME="$DATA_DIR"
export HERMES_HOME="$DATA_DIR"
export PATH="${GIT_BIN_PREFIX}$HOME_DIR/bin:/usr/local/bin:/usr/bin:/bin"

HOST=${HERMES_WEB_HOST:-0.0.0.0}
INTERVAL=${HERMES_WATCHDOG_INTERVAL:-30}

# 以自身 PID 覆盖 pid 文件（setsid 下 $! 可能不是脚本自身）
echo $$ > "$WATCHDOG_PID"

# 已被主脚本停掉（pid 文件被删）就退出
while [ -f "$WATCHDOG_PID" ] && [ "$(read_pid "$WATCHDOG_PID")" = "$$" ]; do
    if [ -x "$HERMES_BIN" ] && [ -x "$PY_BIN" ] && have_src; then
        # dist 与源码不同步（hermes update 之后）→ 后台重建，旧 dist 继续服务
        cur_head=$(git -c "safe.directory=$SRC_DIR" -C "$SRC_DIR" rev-parse HEAD 2>/dev/null)
        if [ -n "$cur_head" ] && [ "$cur_head" != "$(cat "$DIST_MARK" 2>/dev/null)" ] \
           && [ -x "$APP_DIR/scripts/rebuild-dist.sh" ]; then
            # 拿得到锁才重建（拿不到说明已有重建在跑）
            if flock -n "$VAR_DIR/rebuild-dist.lock" -c true 2>/dev/null; then
                log "dist stale for ${cur_head:0:10}, rebuilding in background"
                setsid nohup "$APP_DIR/scripts/rebuild-dist.sh" >> "$VAR_DIR/rebuild-dist.out" 2>&1 &
            fi
        fi
        if ! pid_alive "$GATEWAY_PID" || ! own_pid "$(read_pid "$GATEWAY_PID")"; then
            gw_ts=$(cat "$VAR_DIR/.last_gw_restart" 2>/dev/null || echo 0)
            if [ $(( $(date +%s) - gw_ts )) -lt 60 ]; then
                sleep "$INTERVAL"; continue
            fi
            echo "$(date +%s)" > "$VAR_DIR/.last_gw_restart"
            log "gateway down, restarting"
            setsid nohup "$HERMES_BIN" gateway run --replace >> "$VAR_DIR/gateway.log" 2>&1 &
            echo $! > "$GATEWAY_PID"
        fi
        # 网页控制台由 gateway 自带（Webapp），不再单独托管 dashboard 进程。
        # 端口不应答只记日志：进程本身活着就别重复拉起，拉起由上面的 gateway 存活分支负责。
        if ! curl -sf -o /dev/null --max-time 3 "http://127.0.0.1:${WEB_PORT}/"; then
            now_ts=$(date +%s); last_ts=$(cat "$VAR_DIR/.last_web_warn" 2>/dev/null || echo 0)
            if [ $((now_ts - last_ts)) -ge 300 ]; then
                echo "$now_ts" > "$VAR_DIR/.last_web_warn"
                log "webapp not answering on :${WEB_PORT} (gateway pid=$(read_pid "$GATEWAY_PID"))"
            fi
        fi
    fi
    sleep "$INTERVAL"
done
log "watchdog exiting"