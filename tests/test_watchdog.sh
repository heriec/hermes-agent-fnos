#!/bin/bash
# 看门狗：网关不在时拉起；解释器缺失时只警告不空转
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox watchdog)
seed_app "$SB" git
cp "$REPO/app/scripts/watchdog.sh" "$SB/app/scripts/"
mkdir -p "$SB/home/bin"
# 假网关入口：记一笔然后睡住
cat > "$SB/home/bin/hermes" <<EOF
#!/bin/sh
echo "called: \$*" >> "$SB/var/hermes.calls"
exec sleep 30
EOF
chmod +x "$SB/home/bin/hermes"
seed_kernel_src "$SB/home/src" >/dev/null
git -C "$SB/home/src" rev-parse HEAD > "$SB/home/data/.dist_commit"

# 正常情况：网关没跑 → 被拉起（轮询等待，不靠固定 sleep 窗口）
env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
    HERMES_WATCHDOG_INTERVAL=1 HERMES_WEB_PORT=19219 \
    bash "$SB/app/scripts/watchdog.sh" >/dev/null 2>&1 &
WD=$!
wait_for_file "$SB/var/hermes.calls" 12 && ok "网关被拉起" || bad "网关没被拉起"
grep -q "gateway down, restarting" "$SB/var/info.log" 2>/dev/null \
    && ok "记了重启日志" || bad "没记重启日志"
[ -s "$SB/var/gateway.pid" ] && ok "写了 gateway.pid" || bad "没写 gateway.pid"
kill "$WD" 2>/dev/null
pkill -f "$SB/home/bin/hermes" 2>/dev/null || true

# 解释器缺失：应写一次警告，而不是静默空转
rm -f "$SB/home/data/tools/python-3.14.9-test/bin/python3"
: > "$SB/var/info.log"
env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
    HERMES_WATCHDOG_INTERVAL=1 HERMES_WEB_PORT=19219 \
    bash "$SB/app/scripts/watchdog.sh" >/dev/null 2>&1 &
WD=$!
for _ in $(seq 1 20); do
    grep -q "解释器或入口缺失" "$SB/var/info.log" 2>/dev/null && break
    sleep 0.5
done
grep -q "解释器或入口缺失" "$SB/var/info.log" 2>/dev/null \
    && ok "解释器缺失有警告" || bad "解释器缺失仍静默"
kill "$WD" 2>/dev/null

rm -rf "$SB"
done_