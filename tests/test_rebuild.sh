#!/bin/bash
# 前端重建：源码没变就跳过；构建失败要记退避时间戳
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox rebuild)
seed_app "$SB" git
cp "$REPO/app/scripts/rebuild-dist.sh" "$SB/app/scripts/"
mkdir -p "$SB/home/src" "$SB/home/data"
touch "$SB/home/src/pyproject.toml"
git_init_commit "$SB/home/src" kernel >/dev/null 2>&1
HEAD=$(git -C "$SB/home/src" rev-parse HEAD)

run_rebuild() {
    env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
        bash "$SB/app/scripts/rebuild-dist.sh" >/dev/null 2>&1
}

echo "$HEAD" > "$SB/home/data/.dist_commit"
run_rebuild
rc=$?
[ "$rc" = "0" ] && ok "已是最新时直接退出" || bad "已是最新却退出 $rc"
grep -q "source moved" "$SB/var/info.log" 2>/dev/null \
    && bad "不该触发重建" || ok "没有触发重建"

echo "0000000000000000000000000000000000000000" > "$SB/home/data/.dist_commit"
run_rebuild
[ -f "$SB/var/.rebuild_last_fail" ] && ok "构建失败记了退避时间戳" || bad "失败没记退避"
[ -f "$SB/home/data/.dist_commit" ] && [ "$(cat "$SB/home/data/.dist_commit")" = "0000000000000000000000000000000000000000" ] \
    && ok "失败时没写对 marker" || bad "失败时 marker 被改"

rm -rf "$SB"
done_