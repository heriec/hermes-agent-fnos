#!/bin/bash
# 卸载语义：清程序（src/python/bin），留数据（data/）
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox uninstall)
seed_app "$SB" git
mkdir -p "$SB/home/src/app" "$SB/home/data/sessions"
echo keep > "$SB/home/data/sessions/keep.txt"
cp "$REPO/cmd/uninstall_callback" "$REPO/cmd/_lib.sh" "$SB/app/"
chmod +x "$SB/app/uninstall_callback"

env TRIM_APPDEST="$SB/app" TRIM_PKGHOME="$SB/home" TRIM_PKGVAR="$SB/var" \
    bash "$SB/app/uninstall_callback" >/dev/null 2>&1

[ -e "$SB/home/src" ] && bad "程序目录 src 应被清掉" || ok "程序目录 src 已清"
[ -e "$SB/home/python" ] && bad "包内 python 应被清掉" || ok "包内 python 已清"
[ -f "$SB/home/data/sessions/keep.txt" ] && ok "用户数据保留" || bad "用户数据被误删"
[ -d "$SB/home/data" ] && ok "data/ 目录还在" || bad "data/ 被删了"

rm -rf "$SB"
done_
