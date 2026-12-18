---
title: Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す
tags:
  - lean4
  - Z3
  - 形式検証
  - SMT
  - Python
private: false
updated_at: '2026-12-18T21:04:35+09:00'
id: b2e9166124c9a71bd7c5
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean で仕様違反を検出する」の関連記事です**

1. [仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)
2. [Go の API を go-lean で Lean に変換し、認可の仕様違反を PR で落とす](https://qiita.com/kokeshiM0chi/items/6ae9bc92a1a4cc7c30f5)
- [おまけ：go-lean と Google Anneal の違い ― 「変換が正しいか」をどこまで保証するか](https://qiita.com/kokeshiM0chi/items/97f95189112358bda070)
- [おまけ2：なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか](https://qiita.com/kokeshiM0chi/items/da035a2c4d20816e71bc)
- [おまけ3：プロパティベーステストと形式検証は何が違うのか](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- **関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す（この記事）**

おまけ4 の「和の公式の分割バグ」も題材に使います。
:::

## はじめに

「成り立つ」と思って書いた主張が、実は成り立たないとき、知りたいことは 2 つあります。

1. **反例はあるのか**（本当に成り立たないのか、証明の書き方が悪いだけなのか）
2. **反例は具体的にどれか**（どの n で、いくつあって、どんなパターンか）

この記事で伝えたいのは、この 2 つを **Lean と Z3 で分担できる** ということです。

| | できること | できないこと |
| --- | --- | --- |
| **Lean** | 主張が偽であること、つまり反例が **ある** ことを検知して、ビルドを止める | 反例が **どれか** を並べて見せる |
| **Z3** | 反例を **具体的に探し**、範囲内のものをすべて列挙する | 見つけた答えが正しいことを保証する（Z3 を信用するしかない） |

この記事では、次の流れを実際に動かします。

```mermaid
flowchart LR
    A["Lean<br/>主張を書いて lake build<br/>→ 「偽」と判定されてエラー"] --> B["Z3<br/>反例を具体的に探して列挙"]
    B --> C["Lean<br/>主張の範囲を書き直す<br/>→ lake build が通る"]
    C --> D["Lean<br/>Z3 が見つけた反例を確かめる"]
```

題材は 2 つです。

1. **オイラーの素数生成式** `n² + n + 41`: 0〜39 ではすべて素数なのに、40 で素数でなくなる有名な式
2. **和の公式の分割バグ** `n*n/2 + n/2`: おまけ4 で扱った、奇数の n で 1 ずれるバグ

Z3 を初めて使う人向けに、次の節で Z3 の基本も説明します。
サンプルコードは [lean-sample/lean-z3-demo](https://github.com/kokeshiM0chi/lean-sample/tree/main/lean-z3-demo) にあります。

## Z3 とは

Z3 は、Microsoft Research が開発している **SMT ソルバー** です。
SMT ソルバーは、「x + y = 10 かつ x > y」のような **条件（制約）** を渡すと、

- 条件をすべて満たす値が **ある**（`sat`）か、**ない**（`unsat`）かを答え
- ある場合は、満たす値の例（**モデル**）を 1 つ返す

道具です。Python からは `pip install z3-solver` で入る `z3` モジュールで使えます。

```python
from z3 import Int, Solver

x, y = Int("x"), Int("y")
s = Solver()
s.add(x + y == 10, x > y, y > 0)   # 条件を足す
print(s.check())                    # 解があるか
print(s.model())                    # 解の例

s.add(y > 5)                        # 条件を足す
print(s.check())
```

```console
sat
[y = 1, x = 9]
unsat
```

最初の 3 つの条件には解があるので `sat` で、例として `x = 9, y = 1` が返ります。
`y > 5` を足すと、`x > y` と `x + y = 10` を同時に満たせなくなるので `unsat` になります。

この記事で使うのは、次の 4 つだけです。

| 書き方 | 意味 |
| --- | --- |
| `Int("x")`、`BitVec("n", 16)` | 変数を作る（整数、16 ビットの数） |
| `s.add(条件)` | 条件を足す |
| `s.check()` | 解があるかを調べる。`sat`（ある）か `unsat`（ない） |
| `s.model()` | `sat` のとき、解の例を取り出す |

**反例を探す** ときは、「主張が成り立たない」ことを条件として渡します。`sat` なら、返ってきたモデルが反例です。
**反例を全部並べる（列挙する）** ときは、見つけた反例を「それ以外」という条件で除いて、もう一度 `check()` します。`unsat` になったら、範囲内の反例はすべて見つけたことになります。

## 題材 1: オイラーの素数生成式

`n² + n + 41` を n = 0 から順に計算すると、素数が続きます。

```
n = 0: 41,  n = 1: 43,  n = 2: 47,  n = 3: 53,  …,  n = 39: 1601
```

40 個連続で素数なので、「この式はいつも素数になる」と思いたくなります。テストを 40 個書いても全部通ります。

### 1. Lean: 仕様を書く

```lean:LeanZ3Demo/Euler.lean
/-- 素数（仕様）: 2 以上で、2 以上 p 未満のどの数でも割り切れない -/
def IsPrime (p : Nat) : Prop :=
  2 ≤ p ∧ ∀ d, d < p → 2 ≤ d → p % d ≠ 0

/-- オイラーの多項式 -/
def euler (n : Nat) : Nat := n * n + n + 41
```

このファイルには、素数判定を速く計算する関数 `isPrimeUpTo` と、その計算が正しいことの証明 `isPrimeUpTo_sound` も入れてあります。
「割り切れるかを調べるのは √p まででよい」という計算で、`isPrimeUpTo p b = true` なら `IsPrime p` だと証明してあります（`b` は √ の上限）。
これがあるので、計算で確かめた結果を、仕様 `IsPrime` の意味での定理にできます。

### 2. Lean: 主張を書いてビルドする → エラー

「この式はいつも素数になる」を、n ≤ 100 の範囲の主張として書きます。

```lean:LeanZ3Demo/EulerClaim.lean（最初に書いた主張）
/-- 主張: 範囲内のどの n でも、n² + n + 41 は素数 -/
theorem euler_prime_in_range : ∀ n, n ≤ 100 → IsPrime (euler n) := by
  intro n hn
  apply isPrimeUpTo_sound (b := 101)
  revert n
  decide +kernel
```

`b := 101` は、割り切れるかを調べる √ の上限です（範囲内の最大値 `euler 100 = 10141` は `102² = 10404` より小さいので、101 まで調べれば足ります）。
`decide +kernel` は、n = 0 から 100 までのすべてで素数判定の計算を実行し、主張が正しいかを判定します。

```console
$ lake build
✖ Building LeanZ3Demo.EulerClaim
error: LeanZ3Demo/EulerClaim.lean:17:2: Tactic `decide` proved that the proposition
  ∀ (n : Nat), n ≤ 100 → isPrimeUpTo (euler n) 101 = true
is false
error: build failed
```

ビルドが落ちました。エラーは「証明できなかった」ではなく、**「この命題は偽だと証明した（proved that the proposition is false）」** です。
つまり Lean は、**n ≤ 100 のどこかに、素数判定が通らない n がある** ことを検知して、ビルドを止めています。

ただし、このエラーは **どの n なのかを教えてくれません**。
`decide` は範囲全体を計算して「偽」と判定するだけで、どこで、いくつ見つかったかは出てきません。
**Lean は存在を検知できるが、具体的には教えてくれない** のです。ここから先を Z3 に任せます。

:::note info
**範囲を区切って書く理由**
主張を `∀ n, IsPrime (euler n)`（すべての自然数）のまま書くと、`decide` は無限個の n を計算できないので使えません。
証明を書いても通らないだけで、Lean に分かるのは「証明できない」までです。本当に偽なのか、証明の書き方が悪いのかは区別できません。
`n ≤ 100` のように範囲を区切ると、Lean が範囲内をすべて計算できるので、「偽」とはっきり判定できます。
:::

### 3. Z3: 反例を具体的に探す

Z3 には、「素数でない」を **「2 以上の 2 つの数の積で書ける」** と言い換えて渡します。
`n² + n + 41 = a × b`（2 ≤ a ≤ b）を満たす n、a、b を探させるわけです。

```python:z3/euler.py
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
```

列挙の仕組みは単純です。Z3 が 1 つ解を見つけたら、「その n 以外」という条件を足してもう一度解かせます。
解がなくなったら（`unsat`）、範囲内の反例はすべて見つけたことになります。

```console
$ python3 z3/euler.py --fix-claim
n ≤ 100 で n² + n + 41 が素数にならない n: 14 個
  n =  40:  1681 = 41 × 41
  n =  41:  1763 = 41 × 43
  n =  44:  2021 = 43 × 47
  n =  49:  2491 = 47 × 53
  n =  56:  3233 = 53 × 61
  n =  65:  4331 = 61 × 71
  n =  76:  5893 = 71 × 83
  n =  81:  6683 = 41 × 163
  n =  82:  6847 = 41 × 167
  n =  84:  7181 = 43 × 167
  n =  87:  7697 = 43 × 179
  n =  89:  8051 = 83 × 97
  n =  91:  8413 = 47 × 179
  n =  96:  9353 = 47 × 199
Lean のファイルを書き出しました: LeanZ3Demo/EulerCounterexamples.lean
主張の範囲を書き直しました: ∀ n, n ≤ 100 → IsPrime (euler n)  →  ∀ n, n < 40 → IsPrime (euler n)
```

Lean が「どこかにある」とだけ言っていた反例が、**具体的に 14 個** 出てきました。
最小の反例は n = 40 で、`40² + 40 + 41 = 1681 = 41²` です。Z3 は反例だけでなく、**素数でない証拠（約数）** も一緒に返しています。
0.8 秒ほどで終わります。

出力の最後の 2 行は、Z3 の結果を Lean に戻す処理です。

- **「Lean のファイルを書き出しました」**: スクリプトの `write_lean` 関数が、Z3 の見つけた反例（n と約数）を **Lean の定理の文字列** にして、`LeanZ3Demo/EulerCounterexamples.lean` に保存したことを表します。Lean のファイルはただのテキストなので、Python で文字列を組み立てて保存できます。中身は 5 で Lean が確かめます
- **「主張の範囲を書き直しました」**: `--fix-claim` を付けたときの処理です。4 で説明します

<details><summary>スクリプトが Lean のファイルを書き出すコード（write_lean の全文）</summary>

`main` が Z3 で反例を列挙し（`enumerate_counterexamples`）、その結果を `write_lean` に渡します。
`write_lean` は、Z3 の見つけた値を f 文字列に埋め込んで、Lean のコードを 1 行ずつ `lines` に積み、最後にファイルへ保存します。

```python:z3/euler.py
import argparse
import math
import re
from pathlib import Path

from z3 import BitVec, BitVecVal, Solver, ULE, ZeroExt, sat

LEAN_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "EulerCounterexamples.lean"
CLAIM_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "EulerClaim.lean"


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
```

作っている定理は 3 種類です。

1. **反例ごとの定理**（`for` の中）: Z3 が見つけた `(n, 約数)` の組ごとに 1 つ
2. **`euler_claim_false`**: 最初の反例を使って、「どんな n でも素数」は偽
3. **`no_other_counterexample`**: Z3 が挙げなかった n はすべて素数（列挙に漏れがない）

例えば Z3 が `(n, 約数) = (40, 41)` を見つけると、1 は次のように展開されます。

| Z3 の結果 | f 文字列 | できる Lean のコード |
| --- | --- | --- |
| `n = 40` | `theorem {name} : ¬ IsPrime (euler {nv}) :=` | `theorem counterexample_40 : ¬ IsPrime (euler 40) :=` |
| 約数 `41` | `  not_prime_of_dvd {av} (by decide) …` | `  not_prime_of_dvd 41 (by decide) …` |
| 反例の n の一覧 | `n ∉ [{ns}]` | `n ∉ [40, 41, 44, 49, …, 96]` |

</details>

<details><summary>書き出された LeanZ3Demo/EulerCounterexamples.lean（全文）</summary>

```lean:LeanZ3Demo/EulerCounterexamples.lean
import LeanZ3Demo.Euler

/-!
# Z3 が見つけた反例（z3/euler.py が自動生成）

n ≤ 100 で、`euler n` が素数にならない n を Z3 が列挙した結果です。
Z3 の答えは信用せず、ここで Lean が 1 つずつ検査します。
-/
namespace LeanZ3Demo.Euler

/-- n = 40: euler 40 = 1681 = 41 × 41 -/
theorem counterexample_40 : ¬ IsPrime (euler 40) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 41: euler 41 = 1763 = 41 × 43 -/
theorem counterexample_41 : ¬ IsPrime (euler 41) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 44: euler 44 = 2021 = 43 × 47 -/
theorem counterexample_44 : ¬ IsPrime (euler 44) :=
  not_prime_of_dvd 43 (by decide) (by decide) (by decide)

/-- n = 49: euler 49 = 2491 = 47 × 53 -/
theorem counterexample_49 : ¬ IsPrime (euler 49) :=
  not_prime_of_dvd 47 (by decide) (by decide) (by decide)

/-- n = 56: euler 56 = 3233 = 53 × 61 -/
theorem counterexample_56 : ¬ IsPrime (euler 56) :=
  not_prime_of_dvd 53 (by decide) (by decide) (by decide)

/-- n = 65: euler 65 = 4331 = 61 × 71 -/
theorem counterexample_65 : ¬ IsPrime (euler 65) :=
  not_prime_of_dvd 61 (by decide) (by decide) (by decide)

/-- n = 76: euler 76 = 5893 = 71 × 83 -/
theorem counterexample_76 : ¬ IsPrime (euler 76) :=
  not_prime_of_dvd 71 (by decide) (by decide) (by decide)

/-- n = 81: euler 81 = 6683 = 41 × 163 -/
theorem counterexample_81 : ¬ IsPrime (euler 81) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 82: euler 82 = 6847 = 41 × 167 -/
theorem counterexample_82 : ¬ IsPrime (euler 82) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 84: euler 84 = 7181 = 43 × 167 -/
theorem counterexample_84 : ¬ IsPrime (euler 84) :=
  not_prime_of_dvd 43 (by decide) (by decide) (by decide)

/-- n = 87: euler 87 = 7697 = 43 × 179 -/
theorem counterexample_87 : ¬ IsPrime (euler 87) :=
  not_prime_of_dvd 43 (by decide) (by decide) (by decide)

/-- n = 89: euler 89 = 8051 = 83 × 97 -/
theorem counterexample_89 : ¬ IsPrime (euler 89) :=
  not_prime_of_dvd 83 (by decide) (by decide) (by decide)

/-- n = 91: euler 91 = 8413 = 47 × 179 -/
theorem counterexample_91 : ¬ IsPrime (euler 91) :=
  not_prime_of_dvd 47 (by decide) (by decide) (by decide)

/-- n = 96: euler 96 = 9353 = 47 × 199 -/
theorem counterexample_96 : ¬ IsPrime (euler 96) :=
  not_prime_of_dvd 47 (by decide) (by decide) (by decide)

/-- 反例が 1 つあれば、「どんな n でも素数」という主張は偽 -/
theorem euler_claim_false : ¬ EulerClaim :=
  fun h => counterexample_40 (h 40)

/-- Z3 の列挙に漏れがない: n ≤ 100 で、反例として挙がらなかった n はすべて素数 -/
theorem no_other_counterexample :
    ∀ n, n ≤ 100 → n ∉ [40, 41, 44, 49, 56, 65, 76, 81, 82, 84, 87, 89, 91, 96] → IsPrime (euler n) := by
  intro n hn hnot
  apply isPrimeUpTo_sound (b := 101)  -- euler n < (102)²
  revert n
  decide +kernel

end LeanZ3Demo.Euler
```

</details>

:::note warn
**数をビットベクタで表している理由**
最初は数を整数（`Int`）で表しましたが、Z3 が 10 分たっても終わりませんでした。
反例を見つけるのは速いのですが、最後の「もう反例はない」を示すところで止まってしまいます。
整数の掛け算を含む問題（非線形整数算術）は、一般には解けるとは限らない難しい問題だからです。
ビットベクタ（決まった桁数の 2 進数）の問題は SAT 問題に変換できるので、原理的に必ず答えが出ます。
掛け算でオーバーフローしないように、16 ビットの値を 32 ビットに広げてから掛けています。
:::

### 4. Lean: 主張の範囲を書き直す → ビルドが通る

最小の反例が n = 40 と分かったので、主張の範囲を **その手前（n < 40）** に書き直します。
`--fix-claim` を付けて実行すると、スクリプトが `EulerClaim.lean` を次のように書き直します。

```diff:LeanZ3Demo/EulerClaim.lean
 /-- 主張: 範囲内のどの n でも、n² + n + 41 は素数 -/
-theorem euler_prime_in_range : ∀ n, n ≤ 100 → IsPrime (euler n) := by
+theorem euler_prime_in_range : ∀ n, n < 40 → IsPrime (euler n) := by
   intro n hn
-  apply isPrimeUpTo_sound (b := 101)
+  apply isPrimeUpTo_sound (b := 40)
   revert n
   decide +kernel
```

```console
$ lake build
✔ Built LeanZ3Demo.EulerClaim
Build completed successfully.
```

ビルドが通りました。**「n < 40 なら n² + n + 41 は素数」** が Lean の定理になりました。
エラーで止まっていた主張が、Z3 の見つけた反例によって、**正しく成り立つ範囲** に直されたわけです。

<details><summary>範囲を書き直す処理（確認用）</summary>

スクリプトの `fix_claim` 関数が、`EulerClaim.lean` の主張の範囲と √ の上限 `b` を、正規表現で置き換えています。
手で書き直しても同じです。

```python:z3/euler.py
import argparse
import math
import re
from pathlib import Path

from z3 import BitVec, BitVecVal, Solver, ULE, ZeroExt, sat

LEAN_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "EulerCounterexamples.lean"
CLAIM_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "EulerClaim.lean"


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
```

書き直した範囲が正しいかは、スクリプトではなく、次の `lake build` で Lean が判定します。
もし Z3 が最小の反例を見落としていて、範囲が広すぎれば、ビルドはまた「偽」で落ちます。

</details>

### 5. Lean: Z3 が見つけた反例を確かめる

4 で範囲を書き直せたのは、Z3 が「最小の反例は 40」と答えたからです。しかし、Z3 の答えは、そのままでは Z3 を信用するしかありません。
そこで、Z3 が見つけた反例そのものも Lean の定理にして、Lean に確かめさせます。
3 でスクリプトが書き出した `EulerCounterexamples.lean` の要点は次のとおりです（全文は 3 の折りたたみにあります）。

```lean:LeanZ3Demo/EulerCounterexamples.lean（スクリプトが生成）
/-- n = 40: euler 40 = 1681 = 41 × 41 -/
theorem counterexample_40 : ¬ IsPrime (euler 40) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

-- …（14 個分）

/-- 反例が 1 つあれば、「どんな n でも素数」という主張は偽 -/
theorem euler_claim_false : ¬ EulerClaim :=
  fun h => counterexample_40 (h 40)

/-- Z3 の列挙に漏れがない: n ≤ 100 で、反例として挙がらなかった n はすべて素数 -/
theorem no_other_counterexample :
    ∀ n, n ≤ 100 → n ∉ [40, 41, 44, 49, 56, 65, 76, 81, 82, 84, 87, 89, 91, 96] → IsPrime (euler n) := by
  intro n hn hnot
  apply isPrimeUpTo_sound (b := 101)
  revert n
  decide +kernel
```

- `counterexample_40` は、Z3 が見つけた約数 41 を **証拠** に使って、「n = 40 は本当に素数でない」を示します。`not_prime_of_dvd 41` は「41 で割り切れるなら素数ではない」という補題で、Lean は `2 ≤ 41`、`41 < 1681`、`1681 % 41 = 0` を計算で確かめるだけです。**約数を見つけるのは難しいが、確かめるのは簡単** なので、探すのを Z3 に、確かめるのを Lean に任せています
- `euler_claim_false` は、「どんな n でも素数」（`EulerClaim`、すべての自然数についての主張）が偽であることを、反例 n = 40 で示します。2 のエラーは「範囲内のどこかで計算が通らない」でしたが、これで **「n = 40 で本当に素数でない」と確定** します
- `no_other_counterexample` は、Z3 が挙げなかった n がすべて本当に素数であること、つまり **Z3 の列挙に漏れがない** ことを確かめます

ビルドが通っているので、Z3 の答えも Lean の定理として確定しています。

| 段階 | 分かったこと |
| --- | --- |
| 2. Lean（ビルドエラー） | n ≤ 100 のどこかに反例が **ある**。どれかは分からない |
| 3. Z3 | 反例は **n = 40, 41, 44, …, 96 の 14 個**。最小は 40 で、それぞれの約数はこれ |
| 4. Lean（`euler_prime_in_range`） | 範囲を n < 40 に直した主張は **正しい** |
| 5. Lean（`counterexample_40` など、`no_other_counterexample`） | Z3 の挙げた 14 個は本当に反例で、n ≤ 100 に **ほかにはない** |

## 題材 2: 和の公式の分割バグ

おまけ4 で扱った例です。0 から n までの和 `sumTo n` を、ガウスの公式を分けて `n*n/2 + n/2` で計算すると、n が奇数のとき 1 小さくなります。

題材 1 と同じ流れですが、こちらは **すべての n についての主張** をそのまま書きます。
`decide` で範囲を計算する代わりに `omega` で証明しようとすると、`omega` がエラーの中に **反例の条件** まで出してくれます。
その条件を Z3 に渡すと何が起きるか、そして Z3 の見つけた反例からどこまで言えるかを見ます。

### 1. Lean: 仕様を書く

```lean:LeanZ3Demo/SumSplit.lean
/-- `0 + 1 + ... + n`（仕様） -/
def sumTo : Nat → Nat
  | 0 => 0
  | n + 1 => sumTo n + (n + 1)

/-- PR の実装: 公式 n(n+1)/2 を分けて計算した -/
def sumSplit (n : Nat) : Nat := n * n / 2 + n / 2

/-- ガウスの公式（おまけ4 で数学的帰納法で証明したもの） -/
theorem two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  induction n with
  | zero => rfl
  | succ k ih =>
    rw [sumTo, Nat.mul_add, ih]
    grind
```

### 2. Lean: 主張を書いてビルドする → エラー

「すべての n で `sumSplit n = sumTo n`」を書いて、`omega` で証明しようとします。

```lean
theorem sumSplit_correct : ∀ n, sumSplit n = sumTo n := by
  intro n
  have h := two_mul_sumTo n
  unfold sumSplit
  omega
```

```console
error: omega could not prove the goal:
a possible counterexample may satisfy the constraints
  e ≥ 0
  d ≥ 0
  -1 ≤ 2*c - e ≤ 0
  -1 ≤ 2*b - d ≤ 0
  a ≥ 0
  a ≥ 0
  a - b - c ≥ 1
where
 a := ↑(SumSplit.sumTo n)
 b := ↑(n * n) / 2
 c := ↑n / 2
 d := ↑n * ↑n
 e := ↑n
```

`a - b - c ≥ 1` は「正しい和 `sumTo n` が、`n*n/2 + n/2` より 1 以上大きい」場合がありうる、という意味です。
ただし、エラー文に **「possible（ありうる）」** とあるとおり、これは反例の **可能性** です。
`omega` は掛け算 `n * n` を扱えないので、`d` を `n` とは無関係な変数として扱っています。この条件を満たす値が、本当の反例とは限りません。

### 3. Z3: 反例を具体的に探す

まず、`omega` の条件を **そのまま** Z3 に渡してみます。

```python:z3/sum_split.py
import argparse
from pathlib import Path

from z3 import BitVec, BitVecVal, Int, Solver, UDiv, ULE, ZeroExt, sat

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
```

Z3 は `{a: 1, b: 0, c: 0, d: 0, e: 0}`、つまり `n = 0` で `sumTo n = 1` という解を返します。
しかし本当は `sumTo 0 = 0` なので、これは **偽物の反例** です。
omega の条件には「`a` は `sumTo n` である」「`d` は `n * n` である」という関係が入っていないからです。

そこで、本当の関係を足して解かせます。
`sumTo` は再帰の定義なのでそのままでは Z3 に渡しにくいのですが、**Lean で証明済みのガウスの公式** `2 × sumTo n = n(n+1)` を使えば、閉じた式で書けます。

```python:z3/sum_split.py
import argparse
from pathlib import Path

from z3 import BitVec, BitVecVal, Int, Solver, UDiv, ULE, ZeroExt, sat

LEAN_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "SumSplitCounterexamples.lean"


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
```

```console
$ python3 z3/sum_split.py
1. omega の条件だけで解いた解（n * n を独立した変数として扱う）:
   {'a': 1, 'b': 0, 'c': 0, 'd': 0, 'e': 0}
   e = n = 0 のとき、本当は d = n * n = 0、a = sumTo n = 0
   → この解は偽物（本当の関係を満たさない）
2. 本当の関係を足して解いた反例（n ≤ 30）: 15 個
   n = [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29]
   すべて奇数か: True
3. Lean のファイルを書き出しました: LeanZ3Demo/SumSplitCounterexamples.lean
```

本当の関係を足すと、本物の反例だけが **具体的に 15 個** 出ました。そして、**すべて奇数** というパターンが見えます。

出力の最後の「Lean のファイルを書き出しました」は、題材 1 と同じく、スクリプトの `write_lean` 関数が、Z3 の見つけた反例を Lean の定理の文字列にして `LeanZ3Demo/SumSplitCounterexamples.lean` に保存したことを表します。中身は 5 で Lean が確かめます。

<details><summary>スクリプトが Lean のファイルを書き出すコード（write_lean の全文）</summary>

`main` が Z3 で反例を列挙し（`enumerate_counterexamples`）、その結果を `write_lean` に渡します。
題材 1 と同じく、Z3 が見つけた n を f 文字列に埋め込んで、定理を 1 つずつ作ります。こちらは約数のような証拠は要らないので、反例ごとの定理は 1 行です。

```python:z3/sum_split.py
import argparse
from pathlib import Path

from z3 import BitVec, BitVecVal, Int, Solver, UDiv, ULE, ZeroExt, sat

LEAN_FILE = Path(__file__).resolve().parent.parent / "LeanZ3Demo" / "SumSplitCounterexamples.lean"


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
```

</details>

<details><summary>書き出された LeanZ3Demo/SumSplitCounterexamples.lean（全文）</summary>

```lean:LeanZ3Demo/SumSplitCounterexamples.lean
import LeanZ3Demo.SumSplit

/-!
# Z3 が見つけた反例（z3/sum_split.py が自動生成）

Z3 の答えは信用せず、ここで Lean が 1 つずつ検査します。
-/
namespace LeanZ3Demo.SumSplit

theorem counterexample_1 : sumSplit 1 ≠ sumTo 1 := by decide

theorem counterexample_3 : sumSplit 3 ≠ sumTo 3 := by decide

theorem counterexample_5 : sumSplit 5 ≠ sumTo 5 := by decide

theorem counterexample_7 : sumSplit 7 ≠ sumTo 7 := by decide

theorem counterexample_9 : sumSplit 9 ≠ sumTo 9 := by decide

theorem counterexample_11 : sumSplit 11 ≠ sumTo 11 := by decide

theorem counterexample_13 : sumSplit 13 ≠ sumTo 13 := by decide

theorem counterexample_15 : sumSplit 15 ≠ sumTo 15 := by decide

theorem counterexample_17 : sumSplit 17 ≠ sumTo 17 := by decide

theorem counterexample_19 : sumSplit 19 ≠ sumTo 19 := by decide

theorem counterexample_21 : sumSplit 21 ≠ sumTo 21 := by decide

theorem counterexample_23 : sumSplit 23 ≠ sumTo 23 := by decide

theorem counterexample_25 : sumSplit 25 ≠ sumTo 25 := by decide

theorem counterexample_27 : sumSplit 27 ≠ sumTo 27 := by decide

theorem counterexample_29 : sumSplit 29 ≠ sumTo 29 := by decide

/-- 反例が 1 つあれば、「すべての n で一致する」は偽 -/
theorem sumSplit_not_correct : ¬ ∀ n, sumSplit n = sumTo n :=
  fun h => counterexample_1 (h 1)

/-- Z3 の列挙に漏れがない: n ≤ 30 で、反例として挙がらなかった n では一致する -/
theorem no_other_counterexample :
    ∀ n, n ≤ 30 → n ∉ [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29] → sumSplit n = sumTo n := by
  decide +kernel

end LeanZ3Demo.SumSplit
```

</details>

### 4. Lean: 主張を書き直す → ビルドが通る

題材 1 では、主張の **範囲** を狭めて直しました。
この題材では、Z3 が見せたパターンから、主張そのものを **「間違えるのは、n が奇数のときちょうどその時だけ」** と書き直します。
すべての n についての主張のままです。

```lean:LeanZ3Demo/SumSplit.lean
/-- n × n と n の偶奇は同じ -/
theorem mul_self_mod_two (n : Nat) : n * n % 2 = n % 2 := by
  rcases Nat.mod_two_eq_zero_or_one n with h | h <;> simp [Nat.mul_mod, h]

/-- 分割した公式が仕様と一致しないのは、n が奇数のときちょうどその時だけ -/
theorem sumSplit_ne_iff_odd (n : Nat) : sumSplit n ≠ sumTo n ↔ n % 2 = 1 := by
  have h := two_mul_sumTo n
  have hsq : n * (n + 1) = n * n + n := Nat.mul_succ n n
  have hpar := mul_self_mod_two n
  unfold sumSplit
  omega
```

```console
$ lake build
✔ Built LeanZ3Demo.SumSplit
Build completed successfully.
```

2 の `omega` が失敗したのは、`n * n` と `n` の関係（特に偶奇）を知らなかったからでした。
`mul_self_mod_two`（`n * n` と `n` の偶奇は同じ）を補題として渡すと、`omega` はすべての n について証明できます。
**Z3 が具体的に見せてくれた反例が、主張の直し方と、証明に足りなかった補題のヒントになった** わけです。

### 5. Lean: Z3 が見つけた反例を確かめる

3 でスクリプトが書き出した `SumSplitCounterexamples.lean` を、Lean が確かめます（全文は 3 の折りたたみにあります）。
こちらは約数のような証拠は要らず、両辺を計算して比べる `decide` で確かめられます。

```lean:LeanZ3Demo/SumSplitCounterexamples.lean（スクリプトが生成）
theorem counterexample_1 : sumSplit 1 ≠ sumTo 1 := by decide
theorem counterexample_3 : sumSplit 3 ≠ sumTo 3 := by decide
-- …（15 個分）

theorem sumSplit_not_correct : ¬ ∀ n, sumSplit n = sumTo n :=
  fun h => counterexample_1 (h 1)

theorem no_other_counterexample :
    ∀ n, n ≤ 30 → n ∉ [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29] → sumSplit n = sumTo n := by
  decide +kernel
```

`sumSplit_not_correct` は、2 で証明できなかった主張「すべての n で一致する」が、本当に **偽** であることを反例 n = 1 で示します。
2 のエラーは「反例がありうる」止まりでしたが、これで反例があることが確定します。

| 段階 | 分かったこと |
| --- | --- |
| 2. Lean（`omega` のエラー） | 主張は証明できない。反例はこの条件を満たす **かもしれない** |
| 3. Z3 | omega の条件だけでは偽物も出る。本当の関係を足すと、反例は **1, 3, 5, …, 29 の 15 個** |
| 4. Lean（`sumSplit_ne_iff_odd`） | 直した主張「**すべての n で**、間違えるのは奇数のときちょうどその時だけ」は正しい |
| 5. Lean（`sumSplit_not_correct` など、`no_other_counterexample`） | 元の主張は本当に偽で、Z3 の挙げた 15 個は本当に反例。n ≤ 30 にほかにはない |

## 確かめたこと

どの定理も、Lean の標準の公理（`propext`, `Classical.choice`, `Quot.sound`）以外に依存していないことを `#print axioms` で確かめています。

| 定理 | 意味 |
| --- | --- |
| `Euler.euler_prime_in_range` | n < 40 では `n² + n + 41` は素数（範囲を書き直した主張） |
| `Euler.euler_claim_false` | 「どんな n でも素数」は偽（反例 n = 40） |
| `Euler.no_other_counterexample` | n ≤ 100 の反例は Z3 が挙げた 14 個だけ |
| `SumSplit.sumSplit_ne_iff_odd` | **すべての n で**、間違えるのは奇数のときちょうどその時だけ（書き直した主張） |
| `SumSplit.sumSplit_not_correct` | 「すべての n で一致する」は偽（反例 n = 1） |
| `SumSplit.no_other_counterexample` | n ≤ 30 の反例は Z3 が挙げた 15 個だけ |

## Lean と Z3 の役割分担

| | Lean | Z3 |
| --- | --- | --- |
| 反例があるか | **検知できる**。範囲を区切れば `decide` が「偽」と判定してビルドを止める。`omega` は反例の条件を出す | 探して見つかれば、あると分かる |
| 反例はどれか | 教えてくれない（`decide` は「偽」としか言わない。`omega` の条件は偽物を含む） | **具体的に探せる**。除外しながら繰り返して、範囲内をすべて列挙する |
| 主張をどう直すか | 直した主張が正しいかを判定する（ビルドが通るか） | 最小の反例やパターンという **直す手がかり** を出す |
| 答えは正しいか | **確かめられる**。Z3 の挙げた証拠と「漏れがない」ことを検査する | 保証しない（Z3 を信用するしかない） |

### 注意点

- **主張は、Lean が判定できる形で書く。** 「すべての自然数」のままでは、`decide` で「偽」と判定できません。題材 1 のように範囲を区切るか、題材 2 のように `omega` が扱える形にします
- **Z3 は信用しない前提で使う。** Z3 への式の書き方（エンコード）や、Lean のファイルを書き換えるスクリプトを間違えても、最後の Lean の検査が落ちるので気づけます。逆に言えば、最後の `lake build` を省くと、Z3 とスクリプトをまるごと信用することになります
- **Z3 で解けるように式を選ぶ。** 整数の掛け算を含む問題は、Z3 が終わらないことがあります。今回はビットベクタにして解決しましたが、オーバーフローしない桁数を選ぶのは人の責任です（スクリプトでは `assert` で確かめています）
- **主張をどう直すかは、人が決める。** 題材 1 では「範囲を狭める」、題材 2 では「奇数のときだけ間違える、と言い直す」を選びました。Z3 は手がかりを出し、Lean は直した主張が正しいかを判定しますが、どの主張が欲しいのかを決めるのは人です

:::note info
Lean 自身にも、外部のソルバーを使うタクティクがあります。
例えば `bv_decide` は、ビットベクタの問題を SAT ソルバーで解き、ソルバーが出した証明（証明書）を Lean が検査します。
「外部のソルバーに探させ、Lean が確かめる」という考え方は、この記事と同じです。
:::

## 試してみる

```sh
git clone https://github.com/kokeshiM0chi/lean-sample.git
cd lean-sample/lean-z3-demo
pip install z3-solver          # Z3 の Python バインディング
lake build                     # 書き直し済みの状態なので、ビルドは通る
```

題材 1 の流れを最初から試すには、`LeanZ3Demo/EulerClaim.lean` の主張を最初の形に戻します。

1. `n < 40` を `n ≤ 100` に、`(b := 40)` を `(b := 101)` に書き換える
2. `lake build` → 「偽」と判定されてエラー
3. `python3 z3/euler.py --fix-claim` → Z3 が反例を列挙し、主張の範囲を `n < 40` に書き直す
4. `lake build` → 通る

`python3 z3/euler.py --max 200` のように範囲を変えて書き出し直し、もう一度 `lake build` することもできます。
Z3 や Python がない環境でも、書き出し済みのファイルをコミットしてあるので、`lake build` だけで検査を再現できます。

## まとめ

- **Lean は反例の「存在」を検知できる。** 範囲を区切って書いた主張が偽なら、`decide` が「偽」と判定してビルドを止める。ただし、どの n が反例かは教えてくれない
- **Z3 は反例を「具体的に」探せる。** 解を見つけては除外することで、範囲内の反例を列挙し、約数のような証拠も返す
- Z3 の見つけた最小の反例やパターンを手がかりに、**主張を書き直すと、ビルドが通る**。オイラーの式なら「n < 40 なら素数」、和の公式なら「奇数のときだけ間違える」
- Z3 の答えは、最後にもう一度 **Lean が確かめる** ので、Z3 を信用しなくてよい

## 参考

- [Z3（Z3Prover/z3）](https://github.com/Z3Prover/z3)
- [z3-solver（PyPI）](https://pypi.org/project/z3-solver/)
- [この記事のサンプルコード（lean-sample/lean-z3-demo）](https://github.com/kokeshiM0chi/lean-sample/tree/main/lean-z3-demo)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
