#!/bin/bash
# 看门狗：网关不在时拉起；解释器缺失时只警告不空转
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox watchdog)
seed_app "$SB" git
cp "$REPO/app/scripts/watchdog.sh" "$SB/app/scripts/"
mkdir -p "$SB/home/bin" "$SB/home/src"
echo 9219 > "$SB/app/config/web_port" 2>/dev/null || true
# 假网关入口：记一笔然后睡住
cat > "$SB/home/bin/hermes" <<EOF
#!/bin/sh
echo "called: \$*" >> "$SB/var/hermes.calls"
exec sleep 30
EOF
chmod +x "$SB/home/bin/hermes"

# 正常情况：网关没跑 → 被拉起
mkdir -p "$SB/home/src"
touch "$SB/home/src/pyproject.toml"
git_init_commit "$SB/home/src" kernel >/dev/null 2>&1
git -C "$SB/home/src" rev-parse HEAD > "$SB/home/data/.dist_commit"
env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
    HERMES_WATCHDOG_INTERVAL=1 HERMES_WEB_PORT=19219 \
    timeout 4 bash "$SB/app/scripts/watchdog.sh" >/dev/null 2>&1
grep -q "gateway run --replace" "$SB/var/hermes.calls" 2>/dev/null \
    && ok "网关被拉起" || bad "网关没被拉起"
grep -q "gateway down, restarting" "$SB/var/info.log" 2>/dev/null \
    && ok "记了重启日志" || bad "没记重启日志"
[ -s "$SB/var/gateway.pid" ] && ok "写了 gateway.pid" || bad "没写 gateway.pid"

# 解释器缺失：应写一次警告，而不是静默空转
rm -f "$SB/home/data/tools/python-3.14.9-test/bin/python3"
: > "$SB/var/info.log"
env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
    HERMES_WATCHDOG_INTERVAL=1 HERMES_WEB_PORT=19219 \
    timeout 4 bash "$SB/app/scripts/watchdog.sh" >/dev/null 2>&1
grep -q "解释器或入口缺失" "$SB/var/info.log" 2>/dev/null \
    && ok "解释器缺失有警告" || bad "解释器缺失仍静默"

rm -rf "$SB"
done_