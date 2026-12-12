#!/bin/bash
# 上次 hermes update 留下的“欠一次网关重启”记账：只有记录的 sha 与当前源码一致才销。
. "$(dirname "$0")/helpers.sh"

SB=$(new_sandbox debt)
SRC="$SB/src"
mkdir -p "$SRC/hermes_cli"
HEAD=$(seed_kernel_src "$SRC")

# hermes_cli 的桩：只实现本脚本用到的三个函数
cat > "$SRC/hermes_cli/__init__.py" <<'PY'
PY
cat > "$SRC/hermes_cli/update_host_obligation.py" <<'PY'
import json, os

def _p():
    return os.environ["STUB_OBLIGATION"]

def host_obligation_present():
    return os.path.exists(_p())

def read_host_obligation():
    try:
        with open(_p(), encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None

def clear_host_obligation():
    try:
        os.unlink(_p())
    except OSError:
        pass
PY

REC="$SB/obligation.json"
HELPER="$REPO/app/scripts/discharge-update-debt.py"
run_debt() {
    STUB_OBLIGATION="$REC" PYTHONPATH="$SRC" python3 "$HELPER" "$SRC" 2>&1
}

# 1) 记录要求的代码 == 当前源码 → 销账
printf '{"expected_sha":"%s"}\n' "$HEAD" > "$REC"
OUT=$(run_debt)
if [ -f "$REC" ]; then bad "一致时：记录应被删除"; else ok "一致时：记录已删除"; fi
assert_has "一致时：日志说明" "$OUT" "欠账已销"

# 2) 记录要求的代码与当前源码不同 → 保留
printf '{"expected_sha":"%s"}\n' "0000000000000000000000000000000000000000" > "$REC"
OUT=$(run_debt)
[ -f "$REC" ] && ok "不一致时：记录保留" || bad "不一致时：不该删"
assert_has "不一致时：日志说明" "$OUT" "欠账保留"

# 3) 没有记录 → 静默通过
rm -f "$REC"
OUT=$(run_debt)
assert_eq "无记录时：无输出" "$OUT" ""

rm -rf "$SB"
done_