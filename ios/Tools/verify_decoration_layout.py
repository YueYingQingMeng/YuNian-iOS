#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""
verify_decoration_layout.py — 装饰层不得使用会参与父容器尺寸的固定大尺寸。

## 为什么需要（一次真实事故）
第 224 轮，画布的光源写了 `.frame(width: 520, height: 520)` 且放在与内容
**并列的 ZStack** 里。`ZStack` 的尺寸取最大子视图的 ideal size ——
于是整页被撑到 520pt 宽，而屏幕只有 402pt：

    标题缺第一个字 / 右列时间被切 / 头像缺角
    而**导航栏里的系统搜索框正常**（它不在这个容器里）

用户看到的正是"系统控件正常、内容被裁"这个组合。
排查花了很久，因为编译、日志都正常，只有真机截图能看出来。

## 判据
这条规则能自动化的部分是：**`Theme/` 与 `Views/` 下出现 ≥ 400 的固定 frame**。
- 屏幕最宽 440pt（iPhone 16 Pro Max），400 以上必然溢出
- 装饰层（辉光、颗粒、插画）最容易犯
- 内容层的 `.frame(maxWidth:)` 不受影响（只看固定值）

## 边界（避免误报）
- 只看 `width:` / `height:` 的**固定数值**，不看 `maxWidth:` / `minWidth:`
- 例外白名单：确实需要超出屏幕的（如全屏背景图）在 ALLOWLIST 里登记
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SCAN_DIRS = [
    REPO_ROOT / "ios/YuNian/Theme",
    REPO_ROOT / "ios/YuNian/Views",
]

# 屏幕最宽 440pt（iPhone 16 Pro Max 纵向）。
# 超过这个值的固定 frame 必然溢出。
MAX_SAFE_DIMENSION = 400

# 允许的例外：(相对路径, 行号附近的特征串) —— 目前为空。
ALLOWLIST: set[str] = set()

# `.frame(width: 520, height: 520)` / `.frame(width: 520)`
FRAME_RE = re.compile(
    r"\.frame\(\s*(?:width:\s*(?P<w>[\d.]+)|height:\s*(?P<h>[\d.]+))"
)


def main() -> int:
    problems: list[str] = []
    checked = 0

    for base in SCAN_DIRS:
        if not base.exists():
            continue
        for path in sorted(base.rglob("*.swift")):
            rel = str(path.relative_to(REPO_ROOT))
            try:
                lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
            except OSError:
                continue

            for lineno, line in enumerate(lines, 1):
                # 跳过注释行
                stripped = line.strip()
                if stripped.startswith("//") or stripped.startswith("///"):
                    continue

                for m in FRAME_RE.finditer(line):
                    value = m.group("w") or m.group("h")
                    if value is None:
                        continue
                    try:
                        dim = float(value)
                    except ValueError:
                        continue
                    checked += 1
                    if dim > MAX_SAFE_DIMENSION:
                        key = f"{rel}:{lineno}"
                        if key in ALLOWLIST:
                            continue
                        problems.append(
                            f"  {rel}:{lineno}  .frame 固定尺寸 {dim:.0f}pt "
                            f"（> {MAX_SAFE_DIMENSION}，必然溢出屏幕）"
                        )

    if problems:
        print(f"[FAIL] 发现 {len(problems)} 处可能撑破布局的固定尺寸：")
        print()
        for p in problems:
            print(p)
        print()
        print("说明：")
        print("  · 装饰层（辉光/颗粒/插画）请用 `.overlay` / `.background`，")
        print("    不要放进与内容并列的 ZStack —— ZStack 会按最大子视图定尺寸。")
        print("  · 确实需要超出屏幕的，在 ALLOWLIST 里登记并写明理由。")
        print()
        print("历史事故：DESIGN.md §3.2（整页被撑到 520pt，两侧各裁 59pt）")
        return 1

    print(f"[PASS] 装饰层尺寸检查：扫描 {checked} 处固定 frame，无超限")
    return 0


if __name__ == "__main__":
    sys.exit(main())
