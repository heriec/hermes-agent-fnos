#!/usr/bin/env python3
"""销掉上一次 `hermes update` 留下的“欠一次网关重启”记账。

fnOS 安装包整份铺源码，再由 cmd/main 亲自拉起网关，不走 Hermes 自己的 restart
记账路径，于是 data 里的 host-update-restart-*.json 会一直挂着，每个 CLI 命令
都提示“网关可能在跑旧代码”。这里只在“记录要求的 sha == 当前源码 HEAD”时销账；
不一致就原样保留，让人先查清楚欠的是哪次更新。

用法：discharge-update-debt.py <源码目录>
"""
import subprocess
import sys

from hermes_cli.update_host_obligation import (
    clear_host_obligation,
    host_obligation_present,
    read_host_obligation,
)


def main(src: str) -> int:
    if not host_obligation_present():
        return 0
    record = read_host_obligation() or {}
    want = (record.get("expected_sha") or "").strip()
    try:
        cur = subprocess.run(
            ["git", "-C", src, "rev-parse", "HEAD"],
            capture_output=True, text=True, timeout=10, check=False,
        ).stdout.strip()
    except Exception:
        cur = ""
    if want and want == cur:
        clear_host_obligation()
        print(f"update 欠账已销：记录的代码 {want[:12]} == 当前源码")
    else:
        print(f"update 欠账保留：记录要求 {want[:12] or '未知'}，当前源码 {cur[:12] or '未知'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else ""))