---
title: Lean と Z3 を組み合わせる ― Z3 で反例を列挙し、Lean で確かめる（オイラーの素数生成式と和の公式で試す）
tags:
  - lean4
  - Z3
  - 形式検証
  - SMT
  - Python
private: false
updated_at: '2026-12-18T19:59:06+09:00'
id: b2e9166124c9a71bd7c5
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
この記事は、連載「Lean で仕様違反を検出する」の関連記事です。
[おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307) の「和の公式の分割バグ」も題材に使います。
:::

## はじめに

Lean で「すべての n で成り立つ」を証明しようとして通らないとき、次に知りたいのは **どの n で成り立たないのか** です。
Lean の `omega` は「反例が満たすはずの条件」までは教えてくれますが、具体的な反例を **全部** 並べてはくれません。

そこで、反例を探すのが得意な SMT ソルバー **Z3** と組み合わせて、

- **Lean** が「証明が通らない」ことで、反例がありそうだと気づく
- **Z3** が具体的な反例を **列挙** する
- **Lean** が、Z3 の見つけた反例を 1 つずつ **確かめて**、定理として確定させる

という使い方ができるかを、簡単な数学を題材に試します。

結論から言うと、**できます**。ただし、うまく動かすには役割分担が大事でした。

| | 得意なこと | 苦手なこと |
| --- | --- | --- |
| **Z3** | 条件を満たす値を **探す**。見つけたら次を探す、を繰り返して列挙する | 答えの正しさは Z3 を信用するしかない。整数の掛け算を含む問題は、終わらないことがある |
| **Lean** | 与えられた値や証明が正しいかを **確かめる**。「すべての n」を証明する | 値を探すのは苦手（`omega` が条件を出す程度） |

**探すのは Z3、確かめるのは Lean** という分担にすれば、Z3 が間違えても間違った結論が残ることはありません。

サンプルコードは [lean-sample/lean-z3-demo](https://github.com/kokeshiM0chi/lean-sample/tree/main/lean-z3-demo) にあります。

## 全体の流れ

```mermaid
flowchart TD
    A["1. Lean: 「すべての n で成り立つ」を証明しようとする<br/>→ 通らない（omega が反例の条件を出すこともある）"] --> B
    B["2. Z3: 反例を探す<br/>見つけたら、その値を除いて次を探す（列挙）"] --> C
    C["3. Z3 → Lean のファイルを自動生成<br/>反例ごとの定理と、「範囲内で漏れがない」定理"] --> D
    D["4. Lean: lake build で検査<br/>Z3 の答えを信用せず、すべて確かめる"] --> E
    E["5. 反例のパターンを読み取り、<br/>「すべての n」についての定理として Lean で証明する"]
```

題材は 2 つです。

1. **オイラーの素数生成式** `n² + n + 41`: 0〜39 ではすべて素数なのに、40 で素数でなくなる有名な式
2. **和の公式の分割バグ** `n*n/2 + n/2`: おまけ4 で扱った、奇数の n で 1 ずれるバグ

## 題材 1: オイラーの素数生成式

`n² + n + 41` は、n = 0 から 39 まで、すべて素数になります。

```
n = 0: 41,  n = 1: 43,  n = 2: 47,  n = 3: 53,  …,  n = 39: 1601
```

40 個連続で素数なので、「どんな n でも素数になる」と思いたくなります。テストを 40 個書いても全部通ります。

### Lean: 仕様と、「最初の 40 個は素数」の証明

```lean:LeanZ3Demo/Euler.lean
/-- 素数（仕様）: 2 以上で、2 以上 p 未満のどの数でも割り切れない -/
def IsPrime (p : Nat) : Prop :=
  2 ≤ p ∧ ∀ d, d < p → 2 ≤ d → p % d ≠ 0

/-- オイラーの多項式 -/
def euler (n : Nat) : Nat := n * n + n + 41

/-- 主張: どんな n でも `euler n` は素数 -/
def EulerClaim : Prop := ∀ n, IsPrime (euler n)

/-- n = 0〜39 では本当にすべて素数（テストを 40 個書いて全部通ったのと同じ状況） -/
theorem first_40_prime : ∀ n, n < 40 → IsPrime (euler n) := by
  intro n hn
  apply isPrimeUpTo_sound (b := 40)  -- euler 39 = 1601 < 41²
  revert n
  decide +kernel
```

`first_40_prime` は、0〜39 のすべての n で `euler n` が素数であることを、Lean が計算して確かめた定理です。
（`isPrimeUpTo_sound` は、「割り切れるかを調べるのは √p まででよい」という素数判定の計算が正しいことの証明です。これがあるので、計算で確かめた結果を、仕様 `IsPrime` の意味での定理にできます。）

一方、`EulerClaim`（すべての n で素数）を証明しようとしても通りません。
ただし、この形（「どの約数でも割り切れない」）は `omega` には扱えないので、反例の条件も出てきません。
**Lean に分かるのは「証明できない」ことまで** です。

### Z3: 素数にならない n を列挙する

Z3 には、「素数でない」を **「2 以上の 2 つの数の積で書ける」** と言い換えて渡します。

```python:z3/euler.py
W = 16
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
```

列挙の仕組みは単純です。Z3 が 1 つ解を見つけたら、「その n 以外」という条件を足してもう一度解かせます。
解がなくなったら（`unsat`）、範囲内の反例はすべて見つけたことになります。

```console
$ python3 z3/euler.py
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
```

最初の反例は n = 40 で、`40² + 40 + 41 = 1681 = 41²` です。0.8 秒ほどで終わります。

:::note warn
**最初は Z3 が終わりませんでした。**
はじめは数を整数（`Int`）で表していましたが、10 分たっても終わりませんでした。
反例を見つけるのは速いのですが、最後の「もう反例はない」を示すところで止まってしまいます。
整数の掛け算を含む問題（非線形整数算術）は、一般には解けるとは限らない難しい問題だからです。

そこで、数を **ビットベクタ**（決まった桁数の 2 進数）で表すように変えました。
ビットベクタの問題は SAT 問題（真偽の組み合わせの問題）に変換できるので、原理的に必ず答えが出ます。
掛け算でオーバーフローしないように、16 ビットの値を 32 ビットに広げてから掛けています。
:::

### Lean: Z3 の答えを確かめる

スクリプトは、見つけた反例を Lean のファイルに書き出します。

```lean:LeanZ3Demo/EulerCounterexamples.lean（自動生成）
/-- n = 40: euler 40 = 1681 = 41 × 41 -/
theorem counterexample_40 : ¬ IsPrime (euler 40) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 41: euler 41 = 1763 = 41 × 43 -/
theorem counterexample_41 : ¬ IsPrime (euler 41) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

-- …（14 個分）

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
```

ここでのポイントは 2 つです。

**1. 反例には「証拠」を付ける。**
`counterexample_40` は、Z3 が見つけた約数 41 を証拠として使っています。
`not_prime_of_dvd 41` は「41 で割り切れるなら素数ではない」という補題で、Lean は `2 ≤ 41`、`41 < 1681`、`1681 % 41 = 0` の 3 つを計算で確かめるだけです。
**約数を見つけるのは難しいが、見つかった約数を確かめるのは簡単** という非対称を使って、探す仕事を Z3 に、確かめる仕事を Lean に割り振っています。

**2. 「漏れがない」ことも確かめる。**
`no_other_counterexample` は、Z3 が挙げなかった n（n ≤ 100）がすべて本当に素数であることを、Lean が計算して確かめる定理です。
これで「Z3 が反例を見落としていない」ことまで、Lean の定理になります。

```console
$ lake build
✔ Built LeanZ3Demo.Euler
✔ Built LeanZ3Demo.EulerCounterexamples
Build completed successfully.
```

もし Z3（やスクリプト）にバグがあって、素数を反例として挙げたり、反例を見落としたりしても、`lake build` が落ちます。
**Z3 を信用しなくてよい** のは、この最後の検査があるからです。

## 題材 2: 和の公式の分割バグ

おまけ4 で扱った例です。0 から n までの和 `sumTo n` を、ガウスの公式を分けて `n*n/2 + n/2` で計算すると、n が奇数のとき 1 小さくなります。

### Lean: omega が「反例がありうる条件」を出す

```lean
example : ∀ n, sumSplit n = sumTo n := by
  intro n
  have h := two_mul_sumTo n   -- 2 * sumTo n = n * (n + 1)（数学的帰納法で証明済み）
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

題材 1 と違い、今度は `omega` が条件を出してくれました。
ただし、エラー文に **「possible（ありうる）」** とあるとおり、この条件を満たす値が本当の反例とは限りません。
`omega` は掛け算 `n * n` を扱えないので、`d` を **`n` とは無関係な変数** として扱っているからです。

### Z3: omega の条件だけで解くと、偽物の反例が出る

まず、この条件をそのまま Z3 に渡してみます。

```python:z3/sum_split.py
a, b, c, d, e = Int("a"), Int("b"), Int("c"), Int("d"), Int("e")
s = Solver()
# omega が出した条件（where 以下の意味は使わない）
s.add(e >= 0, d >= 0)
s.add(-1 <= 2 * c - e, 2 * c - e <= 0)
s.add(-1 <= 2 * b - d, 2 * b - d <= 0)
s.add(a >= 0)
s.add(a - b - c >= 1)
```

```console
1. omega の条件だけで解いた解（n * n を独立した変数として扱う）:
   {'a': 1, 'b': 0, 'c': 0, 'd': 0, 'e': 0}
   e = n = 0 のとき、本当は d = n * n = 0、a = sumTo n = 0
   → この解は偽物（本当の関係を満たさない）
```

Z3 は `n = 0`, `sumTo n = 1` という解を返しました。しかし本当は `sumTo 0 = 0` なので、これは **偽物の反例** です。
omega の条件には「`a` は `sumTo n` である」「`d` は `n * n` である」という関係が入っていないからです。

### Z3: 本当の関係を足すと、本物の反例だけが出る

そこで、`d = n * n` と、`sumTo n = n(n+1)/2`（おまけ4 で **Lean で証明済み** のガウスの公式）を足して解かせます。

```python:z3/sum_split.py
sum_to = UDiv(wide(n) * (wide(n) + 1), two)  # Lean で証明したガウスの公式 2 * sumTo n = n * (n + 1)
sum_split = UDiv(wide(n) * wide(n), two) + UDiv(wide(n), two)

s = Solver()
s.add(ULE(n, max_n))
s.add(sum_split != sum_to)
```

```console
2. 本当の関係を足して解いた反例（n ≤ 30）: 15 個
   n = [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29]
   すべて奇数か: True
```

今度は本物の反例だけが出ました。そして、**すべて奇数** というパターンが見えます。

Lean で証明した定理（ガウスの公式）を Z3 に渡す条件として使っている点にも注目してください。
`sumTo` は再帰の定義なので、そのままでは Z3 に渡しにくいのですが、**Lean で証明済みの閉じた式に置き換える** ことで、Z3 が扱える形になりました。

### Lean: 反例を確かめ、パターンを「すべての n」で証明する

題材 1 と同じく、反例ごとの定理と「漏れがない」定理を自動生成し、Lean で確かめます。

```lean:LeanZ3Demo/SumSplitCounterexamples.lean（自動生成）
theorem counterexample_1 : sumSplit 1 ≠ sumTo 1 := by decide
theorem counterexample_3 : sumSplit 3 ≠ sumTo 3 := by decide
-- …（15 個分）

/-- Z3 の列挙に漏れがない: n ≤ 30 で、反例として挙がらなかった n では一致する -/
theorem no_other_counterexample :
    ∀ n, n ≤ 30 → n ∉ [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29] → sumSplit n = sumTo n := by
  decide +kernel
```

ここまでで言えるのは「n ≤ 30 では、奇数のときだけ間違える」です。
しかし、Z3 の列挙から **「n が奇数のときちょうどその時だけ間違える」という予想** が立ったので、
それを **すべての n について** Lean で証明できます。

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

最初の `omega` が失敗したのは、`n * n` と `n` の関係（特に偶奇）を知らなかったからでした。
`mul_self_mod_two`（`n * n` と `n` の偶奇は同じ）を補題として渡すと、`omega` はすべての n について証明できます。
**Z3 の列挙が、証明に足りなかった補題のヒントになった** わけです。

## 確かめたこと

どの定理も、Lean の標準の公理（`propext`, `Classical.choice`, `Quot.sound`）以外に依存していないことを `#print axioms` で確かめています。

| 定理 | 意味 |
| --- | --- |
| `Euler.first_40_prime` | n = 0〜39 では `n² + n + 41` は素数 |
| `Euler.euler_claim_false` | 「どんな n でも素数」は偽（反例 n = 40） |
| `Euler.no_other_counterexample` | n ≤ 100 の反例は Z3 が挙げた 14 個だけ |
| `SumSplit.sumSplit_not_correct` | 分割した公式は仕様と一致しない（反例 n = 1） |
| `SumSplit.no_other_counterexample` | n ≤ 30 の反例は Z3 が挙げた 15 個だけ |
| `SumSplit.sumSplit_ne_iff_odd` | **すべての n で**、間違えるのは奇数のときちょうどその時だけ |

## Lean と Z3 の役割分担

| 段階 | 担当 | やったこと |
| --- | --- | --- |
| 反例がありそうだと気づく | Lean | 証明が通らない。`omega` なら反例の条件（ただし「ありうる」反例）も出す |
| 反例を探す・列挙する | Z3 | 解を見つけては除外して、範囲内の反例をすべて挙げる |
| Z3 に渡す式を作る | 人 + Lean | 「素数でない = 積で書ける」と言い換える。再帰の定義は、Lean で証明した閉じた式に置き換える |
| 反例を確かめる | Lean | Z3 の挙げた証拠（約数など）を計算で確かめる |
| 漏れがないか確かめる | Lean | 範囲内の、Z3 が挙げなかった値をすべて確かめる |
| パターンを一般化する | 人 + Lean | 列挙結果から予想を立て、すべての n について証明する |

### 注意点

- **Z3 は信用しない前提で使う。** Z3 への式の書き方（エンコード）を間違えても、Lean の検査が落ちるので気づけます。逆に言えば、最後の `lake build` を省くと、Z3 とスクリプトをまるごと信用することになります
- **Z3 が列挙できるのは範囲内だけ。** 「漏れがない」定理も n ≤ 100 や n ≤ 30 についてのものです。すべての n について言うには、題材 2 のように Lean で証明する必要があります
- **Z3 で解けるように式を選ぶ。** 整数の掛け算を含む問題は、Z3 が終わらないことがあります。今回はビットベクタにして解決しましたが、オーバーフローしない桁数を選ぶのは人の責任です（スクリプトでは `assert` で確かめています）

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
python3 z3/euler.py            # 反例を列挙し、LeanZ3Demo/EulerCounterexamples.lean を生成
python3 z3/sum_split.py        # 反例を列挙し、LeanZ3Demo/SumSplitCounterexamples.lean を生成
lake build                     # Lean が Z3 の答えを確かめる

python3 z3/euler.py --max 200  # 範囲を広げて、もう一度 lake build
```

## まとめ

- Lean と Z3 は、**探すのは Z3、確かめるのは Lean** と分担すると組み合わせやすい
- Lean は証明が通らないことで反例の存在に気づき、`omega` なら反例の条件も出す。ただしそれは「ありうる」反例で、偽物が混ざる
- Z3 は、解を見つけては除外することで、範囲内の反例を **列挙** できる。整数の掛け算はビットベクタにすると扱いやすい
- Z3 の答えは、反例ごとの証拠（約数など）と「漏れがない」定理として Lean のファイルに書き出し、`lake build` で **Lean が確かめる**。Z3 を信用しなくてよい
- 列挙結果からパターンを読み取り、**すべての n についての定理** として Lean で証明できる。オイラーの式の「40 個連続で素数」のような、テストでは見抜けない落とし穴も、反例付きで確定する

## 参考

- [Z3（Z3Prover/z3）](https://github.com/Z3Prover/z3)
- [z3-solver（PyPI）](https://pypi.org/project/z3-solver/)
- [この記事のサンプルコード（lean-sample/lean-z3-demo）](https://github.com/kokeshiM0chi/lean-sample/tree/main/lean-z3-demo)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
