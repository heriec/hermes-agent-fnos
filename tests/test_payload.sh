#!/bin/bash
# 钩子在 fnOS 的 payload 目录里执行：那时应用自己的 scripts/ 可能已经不在了。
# 复现：只把 cmd/ + cmd/lib.sh 放到一个没有上级 scripts/ 的目录里跑。
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox payload)
mkdir -p "$SB/payload/cmd" "$SB/app" "$SB/home/data" "$SB/var"
cp "$REPO"/cmd/* "$SB/payload/cmd/"
cp "$REPO/app/scripts/lib.sh" "$SB/payload/cmd/lib.sh"   # build.sh 干的就是这件事
chmod +x "$SB/payload/cmd/"*

run_hook() {  # run_hook <钩子名> → 输出合并
    env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
        bash "$SB/payload/cmd/$1" 2>&1
}

# 1) 升级前钩子：安装目录里没有 scripts/ 也必须跑通
OUT=$(run_hook upgrade_init); RC=$?
assert_eq "payload: upgrade_init 退出码" "$RC" "0"
assert_has "payload: upgrade_init 记了日志" "$(cat "$SB/var/info.log" 2>/dev/null)" "[upgrade_init] upgrade_init done"

# 2) 卸载前钩子同样
: > "$SB/var/info.log"
OUT=$(run_hook uninstall_init); RC=$?
assert_eq "payload: uninstall_init 退出码" "$RC" "0"
assert_has "payload: uninstall_init 记了日志" "$(cat "$SB/var/info.log" 2>/dev/null)" "[uninstall_init] uninstall_init done"

# 3) 安装前钩子：不该报 lib.sh 找不到
: > "$SB/var/info.log"
OUT=$(run_hook install_init); RC=$?
assert_eq "payload: install_init 退出码" "$RC" "0"
case "$OUT" in
    *"找不到 lib.sh"*) bad "payload: 仍报 lib.sh 缺失" "$OUT" ;;
    *) ok "payload: 不依赖安装目录的 scripts/" ;;
esac

# 4) 连 cmd/lib.sh 都没有时，错误信息要能指出问题（不是静默失败）
rm -f "$SB/payload/cmd/lib.sh"
OUT=$(run_hook upgrade_init); RC=$?
assert_eq "无 lib.sh: 退出码非 0" "$([ "$RC" -ne 0 ] && echo no || echo yes)" "no"
assert_has "无 lib.sh: 报错文案" "$OUT" "找不到 lib.sh"

rm -rf "$SB"
done_