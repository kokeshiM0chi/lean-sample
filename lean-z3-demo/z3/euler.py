"""Z3 で、n² + n + 41 が素数にならない n を列挙し、Lean で検査するファイルを生成する。

使い方:
    python3 z3/euler.py            # n ≤ 100 の反例を列挙
    python3 z3/euler.py --max 200  # 範囲を変える

Z3 の答えは信用しない。見つけた反例とその約数を Lean のファイル
（LeanZ3Demo/EulerCounterexamples.lean）に書き出し、`lake build` で Lean が検査する。
"""

import argparse
import math
import re
from pathlib import Path

from z3 import BitVec, BitVecVal, Solver, ULE, ZeroExt, sat

LEAN_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "EulerCounterexamples.lean"
CLAIM_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "EulerClaim.lean"


def enumerate_counterexamples(max_n: int) -> list[tuple[int, int]]:
    """n² + n + 41 = a × b（2 ≤ a ≤ b）となる n を、n の小さい順にすべて返す。"""
    # 整数（Int）の掛け算を含む制約は、「もう反例がない」ことを Z3 が示すのが難しい。
    # そこで 16 ビットのビットベクタで表し、32 ビットに広げてから掛け算する（オーバーフローしない）。
    # ビットベクタの問題は SAT 問題に変換されるので、Z3 は必ず答えを出せる。
    W = 16
    assert max_n * max_n + max_n + 41 < 2**W, "max_n が大きすぎる"
    assert max_n >= 13, "max_n は 13 以上にする（euler n < (max_n + 2)² のため）"
    n, a, b = BitVec("n", W), BitVec("a", W), BitVec("b", W)

    def wide(x):
        return ZeroExt(W, x)  # 32 ビットに広げる

    s = Solver()
    s.add(ULE(n, max_n))
    s.add(ULE(2, a), ULE(a, b))
    # 素数でない = 2 以上の 2 つの数の積で書ける
    s.add(wide(a) * wide(b) == wide(n) * wide(n) + wide(n) + BitVecVal(41, 2 * W))

    found = []
    while s.check() == sat:
        m = s.model()
        nv, av = m[n].as_long(), m[a].as_long()
        found.append((nv, av))
        s.add(n != nv)  # 見つけた n を除いて、次の反例を探す
    return sorted(found)


def write_lean(found: list[tuple[int, int]], max_n: int) -> None:
    names = [f"counterexample_{nv}" for nv, _ in found]
    ns = ", ".join(str(nv) for nv, _ in found)
    lines = [
        "import LeanZ3Demo.Euler",
        "",
        "/-!",
        "# Z3 が見つけた反例（z3/euler.py が自動生成）",
        "",
        f"n ≤ {max_n} で、`euler n` が素数にならない n を Z3 が列挙した結果です。",
        "Z3 の答えは信用せず、ここで Lean が 1 つずつ検査します。",
        "-/",
        "namespace LeanZ3Demo.Euler",
        "",
    ]
    for (nv, av), name in zip(found, names):
        p = nv * nv + nv + 41
        lines += [
            f"/-- n = {nv}: euler {nv} = {p} = {av} × {p // av} -/",
            f"theorem {name} : ¬ IsPrime (euler {nv}) :=",
            f"  not_prime_of_dvd {av} (by decide) (by decide) (by decide)",
            "",
        ]
    lines += [
        "/-- 反例が 1 つあれば、「どんな n でも素数」という主張は偽 -/",
        f"theorem euler_claim_false : ¬ EulerClaim :=",
        f"  fun h => {names[0]} (h {found[0][0]})",
        "",
        f"/-- Z3 の列挙に漏れがない: n ≤ {max_n} で、反例として挙がらなかった n はすべて素数 -/",
        f"theorem no_other_counterexample :",
        f"    ∀ n, n ≤ {max_n} → n ∉ [{ns}] → IsPrime (euler n) := by",
        "  intro n hn hnot",
        f"  apply isPrimeUpTo_sound (b := {max_n + 1})  -- euler n < ({max_n + 2})²",
        "  revert n",
        "  decide +kernel",
        "",
        "end LeanZ3Demo.Euler",
        "",
    ]
    LEAN_FILE.write_text("\n".join(lines))


def fix_claim(first: int) -> None:
    """EulerClaim.lean の主張の範囲を、最小の反例 first の手前（n < first）に書き直す。"""
    assert first > 0
    last = (first - 1) ** 2 + (first - 1) + 41  # 範囲内でいちばん大きい値
    b = math.isqrt(last)                          # 割り切れるかを √last まで調べればよい
    text = CLAIM_FILE.read_text()
    claim = r"∀ n, n (?:≤|<) \d+ → IsPrime \(euler n\)"
    bound = r"isPrimeUpTo_sound \(b := \d+\)"
    for pat in (claim, bound):
        assert len(re.findall(pat, text)) == 1, pat
    old = re.search(claim, text).group(0)
    new = f"∀ n, n < {first} → IsPrime (euler n)"
    text = re.sub(claim, new, text)
    text = re.sub(bound, f"isPrimeUpTo_sound (b := {b})", text)
    CLAIM_FILE.write_text(text)
    print(f"主張の範囲を書き直しました: {old}  →  {new}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--max", type=int, default=100, help="調べる n の上限")
    parser.add_argument("--fix-claim", action="store_true",
                        help="EulerClaim.lean の主張の範囲を、最小の反例の手前に書き直す")
    args = parser.parse_args()

    found = enumerate_counterexamples(args.max)
    print(f"n ≤ {args.max} で n² + n + 41 が素数にならない n: {len(found)} 個")
    for nv, av in found:
        p = nv * nv + nv + 41
        print(f"  n = {nv:3d}: {p:5d} = {av} × {p // av}")
    write_lean(found, args.max)
    print(f"Lean のファイルを書き出しました: {LEAN_FILE.relative_to(Path.cwd())}")
    if args.fix_claim and found:
        fix_claim(found[0][0])


if __name__ == "__main__":
    main()
