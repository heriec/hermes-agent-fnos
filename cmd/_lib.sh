#!/bin/bash
# cmd/* 共用前导：定位并加载 scripts/lib.sh，校验关键路径。
# 用法：在各生命周期脚本第一行逻辑处 `. "$(dirname "$0")/_lib.sh"`，
# 之后自己设 LOG_TAG。本文件不是 fnOS 生命周期入口，只被 source。
D=$(cd "$(dirname "${BASH_SOURCE[1]:-$0}")" && pwd)
LIB="$D/../scripts/lib.sh"
[ -f "$LIB" ] || LIB="${TRIM_APPDEST:-$D/../target}/scripts/lib.sh"

set -u
. "$LIB" || { echo "lib.sh 加载失败: $LIB" >&2; exit 1; }
[ -n "${HOME_DIR:-}" ] && [ -n "${VAR_DIR:-}" ] && [ -n "${DATA_DIR:-}" ] \
    || { echo "路径变量缺失（HOME_DIR/VAR_DIR/DATA_DIR）" >&2; exit 1; }