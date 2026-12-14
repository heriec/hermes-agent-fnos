#!/bin/bash
# 前端重建：无条件重建（是否需要由 cmd/main 判断）；构建失败要记退避时间戳
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox rebuild)
seed_app "$SB" git
cp "$REPO/app/scripts/rebuild-dist.sh" "$SB/app/scripts/"
mkdir -p "$SB/home/data"
seed_kernel_src "$SB/home/src" >/dev/null

run_rebuild() {
    env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
        bash "$SB/app/scripts/rebuild-dist.sh" >/dev/null 2>&1
}

echo "0000000000000000000000000000000000000000" > "$SB/home/data/.dist_commit"
run_rebuild
grep -q "rebuilding dist" "$SB/var/info.log" 2>/dev/null \
    && ok "被调用就直接重建" || bad "没有开始重建"
[ -f "$SB/var/.rebuild_last_fail" ] && ok "构建失败记了退避时间戳" || bad "失败没记退避"
[ "$(cat "$SB/home/data/.dist_commit")" = "0000000000000000000000000000000000000000" ] \
    && ok "失败时没写对 marker" || bad "失败时 marker 被改"

rm -rf "$SB"
done_
