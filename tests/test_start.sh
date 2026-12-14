#!/bin/bash
# cmd/main 启动前动作：dist 与源码不同步先重建；日志超限先轮转（不常驻）
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox start)
trap 'rm -rf "$SB"' EXIT
seed_app "$SB" git
mkdir -p "$SB/app/cmd"
cp "$REPO/cmd/main" "$REPO/cmd/_lib.sh" "$SB/app/cmd/"
mkdir -p "$SB/app/scripts"
cat > "$SB/app/scripts/rebuild-dist.sh" <<EOF
#!/bin/sh
echo called >> "$SB/var/rebuild.calls"
EOF
chmod +x "$SB/app/scripts/rebuild-dist.sh"

HEAD=$(seed_kernel_src "$SB/home/src")

run_main() {  # run_main <函数调用> [额外环境...]
    local expr=$1; shift
    env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" "$@" \
        bash -c ". '$SB/app/cmd/main'; $expr" 2>&1
}

echo "== dist 与源码一致时不起重建 =="
echo "$HEAD" > "$SB/home/data/.dist_commit"
run_main ensure_dist >/dev/null
[ -s "$SB/var/rebuild.calls" ] && bad "一致时不该重建" || ok "一致时跳过"

echo "== 源码变了才重建 =="
echo "0000000000000000000000000000000000000000" > "$SB/home/data/.dist_commit"
run_main ensure_dist >/dev/null
grep -q called "$SB/var/rebuild.calls" 2>/dev/null && ok "不同步时重建了" || bad "不同步却没重建"

echo "== 上次重建失败要退避，不每次启动都重跑 =="
: > "$SB/var/rebuild.calls"
date +%s > "$SB/var/.rebuild_last_fail"
run_main ensure_dist >/dev/null
[ -s "$SB/var/rebuild.calls" ] && bad "退避期内又重建了" || ok "退避期内跳过"

echo "== 日志超限才轮转 =="
head -c 300 /dev/zero | tr '\0' 'x' > "$SB/var/gateway.log"
run_main 'rotate_log "$VAR_DIR/gateway.log"' LOG_MAX_BYTES=200 >/dev/null
[ -f "$SB/var/gateway.log.1" ] && ok "超限日志切到 .1" || bad "没切日志"
[ -s "$SB/var/gateway.log" ] && bad "轮转后应清空" || ok "轮转后清空"

head -c 100 /dev/zero | tr '\0' 'x' > "$SB/var/rebuild-dist.log"
rm -f "$SB/var/rebuild-dist.log.1"
run_main 'rotate_log "$VAR_DIR/rebuild-dist.log"' LOG_MAX_BYTES=200 >/dev/null
[ -f "$SB/var/rebuild-dist.log.1" ] && bad "未超限却切了" || ok "未超限不切"

done_
