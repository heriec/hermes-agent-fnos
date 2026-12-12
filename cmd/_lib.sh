#!/bin/bash
# cmd/* 共用前导。先加载同目录的 lib.sh（打包时复制进来的那份）：fnOS 在 payload
# 目录先跑钩子，那里没有 scripts/，不能依赖安装目录的状态。
D=$(cd "$(dirname "${BASH_SOURCE[1]:-$0}")" && pwd)
LIB=""
for c in "$D/lib.sh" \
         "$D/../scripts/lib.sh" \
         "${TRIM_APPDEST:-/nonexistent}/scripts/lib.sh" \
         "${TRIM_APPDEST:-/nonexistent}/target/scripts/lib.sh"; do
    if [ -f "$c" ]; then LIB=$c; break; fi
done
[ -n "$LIB" ] || { echo "找不到 lib.sh（已试 cmd/lib.sh 与 scripts/lib.sh）" >&2; exit 1; }

set -u
# shellcheck source=lib.sh
. "$LIB"

[ -n "${HOME_DIR:-}" ] && [ -n "${VAR_DIR:-}" ] && [ -n "${DATA_DIR:-}" ] \
    || { echo "路径变量缺失（HOME_DIR/VAR_DIR/DATA_DIR）" >&2; exit 1; }