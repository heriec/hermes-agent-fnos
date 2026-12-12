#!/bin/bash
# cmd/* 共用前导：定位并加载 lib.sh，校验关键路径。
# 用法：在各生命周期脚本第一行逻辑处 `. "$(dirname "$0")/_lib.sh"`，
# 之后自己设 LOG_TAG。本文件不是 fnOS 生命周期入口，只被 source。
#
# 为什么先找 "$D/lib.sh"：fnOS 升级时先跑解包目录里的钩子
# （/vol1/appcenter-downloads/.manual-install-*/payload/cmd/），那一刻应用自己的
# scripts/ 可能已被移走或还没铺开。所以打包时把 scripts/lib.sh 复制一份成
# cmd/lib.sh，钩子永远能就地拿到，不依赖安装目录的当前状态。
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