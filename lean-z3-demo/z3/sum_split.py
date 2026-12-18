"""Lean の omega が出した「反例がありうる条件」を Z3 に渡し、本当の反例を列挙する。

使い方:
    python3 z3/sum_split.py            # n ≤ 30 の反例を列挙
    python3 z3/sum_split.py --max 50

1. omega の条件だけで解く: n * n を独立した変数として扱うので、「ありうる」反例（偽物を含む）が出る
2. 本当の関係（d = n * n、2 * sumTo n = n * (n + 1)）を足して解く: 本物の反例だけが出る
3. 見つけた反例を Lean のファイル（LeanZ3Demo/SumSplitCounterexamples.lean）に書き出し、Lean が検査する
"""

import argparse
from pathlib import Path

from z3 import BitVec, BitVecVal, Int, Solver, UDiv, ULE, URem, ZeroExt, sat

LEAN_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "SumSplitCounterexamples.lean"


def omega_constraints_only():
    """omega の出力をそのまま Z3 に渡す（a, b, c, d, e は独立した整数）。"""
    a, b, c, d, e = Int("a"), Int("b"), Int("c"), Int("d"), Int("e")
    s = Solver()
    # omega が出した条件（where 以下の意味は使わない）
    s.add(e >= 0, d >= 0)
    s.add(-1 <= 2 * c - e, 2 * c - e <= 0)
    s.add(-1 <= 2 * b - d, 2 * b - d <= 0)
    s.add(a >= 0)
    s.add(a - b - c >= 1)
    assert s.check() == sat
    m = s.model()
    return {v: m[x].as_long() for v, x in zip("abcde", (a, b, c, d, e))}


def enumerate_counterexamples(max_n: int) -> list[int]:
    """本当の関係を足して、sumSplit n ≠ sumTo n となる n をすべて返す。"""
    W = 32
    n = BitVec("n", W)

    def wide(x):
        return ZeroExt(W, x)  # 64 ビットに広げて掛け算する（オーバーフローしない）

    two = BitVecVal(2, 2 * W)
    sum_to = UDiv(wide(n) * (wide(n) + 1), two)  # Lean で証明したガウスの公式 2 * sumTo n = n * (n + 1)
    sum_split = UDiv(wide(n) * wide(n), two) + UDiv(wide(n), two)

    s = Solver()
    s.add(ULE(n, max_n))
    s.add(sum_split != sum_to)
    found = []
    while s.check() == sat:
        nv = s.model()[n].as_long()
        found.append(nv)
        s.add(n != nv)
    return sorted(found)


def write_lean(found: list[int], max_n: int) -> None:
    ns = ", ".join(map(str, found))
    lines = [
        "import LeanZ3Demo.SumSplit",
        "",
        "/-!",
        "# Z3 が見つけた反例（z3/sum_split.py が自動生成）",
        "",
        "Z3 の答えは信用せず、ここで Lean が 1 つずつ検査します。",
        "-/",
        "namespace LeanZ3Demo.SumSplit",
        "",
    ]
    for nv in found:
        lines += [
            f"theorem counterexample_{nv} : sumSplit {nv} ≠ sumTo {nv} := by decide",
            "",
        ]
    lines += [
        f"/-- 反例が 1 つあれば、「すべての n で一致する」は偽 -/",
        f"theorem sumSplit_not_correct : ¬ ∀ n, sumSplit n = sumTo n :=",
        f"  fun h => counterexample_{found[0]} (h {found[0]})",
        "",
        f"/-- Z3 の列挙に漏れがない: n ≤ {max_n} で、反例として挙がらなかった n では一致する -/",
        f"theorem no_other_counterexample :",
        f"    ∀ n, n ≤ {max_n} → n ∉ [{ns}] → sumSplit n = sumTo n := by",
        "  decide +kernel",
        "",
        "end LeanZ3Demo.SumSplit",
        "",
    ]
    LEAN_FILE.write_text("\n".join(lines))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--max", type=int, default=30, help="調べる n の上限")
    args = parser.parse_args()

    print("1. omega の条件だけで解いた解（n * n を独立した変数として扱う）:")
    m = omega_constraints_only()
    print(f"   {m}")
    n = m["e"]
    print(f"   e = n = {n} のとき、本当は d = n * n = {n * n}、a = sumTo n = {n * (n + 1) // 2}")
    print(f"   → この解は{'本物の反例' if (m['d'] == n * n and m['a'] == n * (n + 1) // 2) else '偽物（本当の関係を満たさない）'}")

    found = enumerate_counterexamples(args.max)
    print(f"2. 本当の関係を足して解いた反例（n ≤ {args.max}）: {len(found)} 個")
    print(f"   n = {found}")
    print(f"   すべて奇数か: {all(v % 2 == 1 for v in found)}")

    write_lean(found, args.max)
    print(f"3. Lean のファイルを書き出しました: {LEAN_FILE.relative_to(Path.cwd())}")


if __name__ == "__main__":
    main()
