---
title: Lean で仕様違反を検出する おまけ4 Rust の例示テストと Lean の証明は何が違うのか ― 数学的帰納法で「すべての n」を示す
tags:
  - Rust
  - lean4
  - 形式検証
  - テスト
  - 数学的帰納法
private: false
updated_at: '2026-12-15T19:03:01+09:00'
id: 03e369530a19f241b307
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean で仕様違反を検出する」のおまけ回です**

1. [仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)
2. [Go の API を go-lean で Lean に変換し、認可の仕様違反を PR で落とす](https://qiita.com/kokeshiM0chi/items/6ae9bc92a1a4cc7c30f5)
- [おまけ：go-lean と Google Anneal の違い ― 「変換が正しいか」をどこまで保証するか](https://qiita.com/kokeshiM0chi/items/97f95189112358bda070)
- [おまけ2：なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか](https://qiita.com/kokeshiM0chi/items/da035a2c4d20816e71bc)
- [おまけ3：プロパティベーステストと形式検証は何が違うのか](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842)
- **おまけ4：Rust の例示テストと Lean の証明は何が違うのか（この記事）**
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- [関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す](https://qiita.com/kokeshiM0chi/items/b2e9166124c9a71bd7c5)
:::

## はじめに

連載では「テストは選んだ入力でしか確かめられないが、証明はすべての入力について確かめる」と繰り返してきました。
第 1 回の税込価格の例では、証明は `omega` が一発で片付けてくれたので、
「すべての入力について確かめる」とは具体的にどういうことなのかが見えにくかったかもしれません。

この記事では、**同じ関数を Rust と Lean の両方で書き**、

- Rust では `#[test]` で **例示テスト** を書き
- Lean では **数学的帰納法** で「すべての n」について **証明** する

という 2 つを、コードを並べて比べます。
題材は、算術の定番である **0 から n までの和** です。

先に結論を書いておきます。

| | Rust の例示テスト | Rust の範囲テスト（0..=1000） | Lean の証明 |
| --- | --- | --- | --- |
| 確かめる n | 5 個 | 1001 個 | **すべての n** |
| 正しい実装 | ✅ 通る | ✅ 通る | ✅ 通る |
| 奇数の n で 1 ずれるバグ | ✅ **通ってしまう** | ❌ `n = 1` で落ちる | ❌ ビルドが落ちる |
| 通ったときに言えること | その 5 個では正しい | 0〜1000 では正しい | すべての n で正しい |

サンプルコードは次の 2 か所にあります。

- Rust: [lean-sample/rust-vs-lean](https://github.com/kokeshiM0chi/lean-sample/tree/main/rust-vs-lean)
- Lean: [lean-sample/spec-violation-demo/SpecDemo/Sum](https://github.com/kokeshiM0chi/lean-sample/tree/main/spec-violation-demo/SpecDemo/Sum)

## 題材: 0 から n までの和

```
sum(n) = 0 + 1 + 2 + ... + n
```

1 つずつ足すと n 回の計算が要りますが、ガウスの公式 `n(n+1)/2` を使えば 1 回で計算できます。
「公式で計算した結果が、1 つずつ足した結果と一致する」ことを確かめたい、という場面です。

## Rust と Lean で同じものを書く

### 仕様: 1 つずつ足す

まず、「正しい答え」を決める **仕様** を書きます。速さは気にせず、誰が読んでも正しいと分かる書き方にします。

```rust:rust-vs-lean/src/lib.rs
/// 仕様: 0 + 1 + ... + n を 1 つずつ足す（Lean の `sumTo` に対応）。
pub fn sum_to(n: u64) -> u64 {
    let mut s = 0;
    for i in 1..=n {
        s += i;
    }
    s
}
```

```lean:SpecDemo/Sum/Spec.lean
/-- `0 + 1 + 2 + ... + n`。1 つずつ足していく、いちばん素直な定義 -/
def sumTo : Nat → Nat
  | 0 => 0
  | n + 1 => sumTo n + (n + 1)

/-- 和を計算する関数 `f` が満たすべき仕様: すべての `n` で、1 つずつ足した結果と一致する -/
structure SumSpec (f : Nat → Nat) : Prop where
  correct : ∀ n, f n = sumTo n
```

Rust はループ、Lean は **再帰** で書いています。
Lean の `sumTo` は「`n = 0` なら 0、`n + 1` なら `sumTo n` に `n + 1` を足す」という定義で、
この形が後で数学的帰納法とぴったり対応します。

Lean にはもう 1 つ、`SumSpec` があります。「関数 `f` が仕様を満たす」とは「**すべての `n`** で `f n = sumTo n`」のことだ、という **命題** です。
Rust には、これに当たるものがありません。Rust で書けるのは「この n で一致するか確かめる」コードだけで、
「すべての n で一致する」という主張そのものを、型やコードとして書く方法はありません。

### 実装: 公式で一度に計算する

```rust:rust-vs-lean/src/lib.rs
/// 実装: ガウスの公式 n(n+1)/2 で一度に計算する（Lean の `sumFast` に対応）。
pub fn sum_fast(n: u64) -> u64 {
    n * (n + 1) / 2
}
```

```lean:SpecDemo/Sum/Impl.lean
/-- ガウスの公式 `n(n+1)/2` で、ループを回さずに和を計算する -/
def sumFast (n : Nat) : Nat :=
  n * (n + 1) / 2
```

実装は、Rust と Lean でほとんど同じ見た目です。違いは数の型で、Rust は `u64`（上限あり）、Lean は `Nat`（上限なし）です。この違いは最後に触れます。

## Rust で確かめる: テスト

### 1. 例示テスト

普段いちばんよく書く形のテストです。切りのいい入力を選んで、期待値と比べます。

```rust:rust-vs-lean/src/lib.rs
const CASES: [(u64, u64); 5] = [
    (0, 0),
    (10, 55),
    (100, 5050),
    (1000, 500500),
    (10000, 50005000),
];

#[test]
fn example_sum_fast() {
    for (n, want) in CASES {
        assert_eq!(sum_fast(n), want, "sum_fast({n})");
    }
}
```

### 2. 範囲テスト

もう少し頑張って、0 から 1000 までの **すべての n** で、仕様（1 つずつ足す `sum_to`）と比べます。

```rust:rust-vs-lean/src/lib.rs
#[test]
fn range_sum_fast() {
    for n in 0..=1000 {
        assert_eq!(sum_fast(n), sum_to(n), "n = {n}");
    }
}
```

```console
$ cargo test --lib
test tests::example_sum_fast ... ok
test tests::range_sum_fast ... ok
```

どちらも通ります。ただし、言えるのは「5 個の n では正しい」「0〜1000 では正しい」までです。
1001 以上の n については、このテストは何も言っていません。

## Lean で確かめる: 数学的帰納法で証明する

### 数学的帰納法とは

「すべての自然数 n について P(n) が成り立つ」ことを示すには、次の 2 つを示せば十分です。

1. **基底**: P(0) が成り立つ
2. **帰納段階**: P(k) が成り立つと仮定すると、P(k + 1) も成り立つ

1 から P(0)、2 を使って P(0) から P(1)、P(1) から P(2)、……と、**ドミノ倒し** のようにすべての n に届きます。
ポイントは、**無限個の n を、たった 2 つの証明で扱える** ことです。

### 証明

公式が正しいことを示すために、まず `2 × sumTo n = n × (n + 1)` を数学的帰納法で証明します。

```lean:SpecDemo/Sum/Proof.lean
/-- 2 × (0 + 1 + ... + n) = n × (n + 1)。数学的帰納法で証明する -/
theorem two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  induction n with
  | zero =>
    -- 基底: n = 0 のとき、2 × 0 = 0 × 1
    rfl
  | succ k ih =>
    -- 帰納法の仮定 ih : 2 * sumTo k = k * (k + 1)
    -- 示すこと        : 2 * sumTo (k + 1) = (k + 1) * (k + 1 + 1)
    rw [sumTo, Nat.mul_add, ih]
    -- 残り: k * (k + 1) + 2 * (k + 1) = (k + 1) * (k + 1 + 1)
    grind

theorem sumFast_spec : SumSpec sumFast where
  correct n := by
    have h := two_mul_sumTo n
    unfold sumFast
    omega
```

`induction n with` の 2 つの枝が、そのまま数学的帰納法の 2 つのステップです。

| Lean | 意味 |
| --- | --- |
| `\| zero => rfl` | **基底**。`n = 0` のとき、両辺とも 0 になるので、計算するだけで等しい（`rfl`） |
| `\| succ k ih =>` | **帰納段階**。`n = k + 1` の場合で、`ih` が帰納法の仮定（`n = k` のとき成り立つ） |
| `rw [sumTo]` | `2 × sumTo(k+1)` を、定義どおり `2 × (sumTo(k) + (k+1))` に書き換える |
| `rw [Nat.mul_add]` | 分配法則で `2 × sumTo(k) + 2 × (k+1)` にする |
| `rw [ih]` | 帰納法の仮定で `2 × sumTo(k)` を `k × (k+1)` に置き換える |
| `grind` | 残りの `k(k+1) + 2(k+1) = (k+1)(k+2)` を、式の展開と整理で示す |

最後の `sumFast_spec` では、帰納法で示した式を使って「`n(n+1)/2 = sumTo n`」を `omega` で示しています。
Lean の仕様 `Spec.lean` の定義が **再帰**（`sumTo (n + 1) = sumTo n + (n + 1)`）だったので、帰納段階で `rw [sumTo]` を使うだけで「1 つ前」とつながります。
**仕様を再帰で書いたことが、そのまま証明のしやすさにつながっている** わけです。

```console
$ lake build
Build completed successfully.
```

## Rust のテストと Lean の証明を、コードで対応させる

ここまでの Rust と Lean のコードを、役割ごとに並べます。

| 役割 | Rust | Lean |
| --- | --- | --- |
| 正しい答えの定義（仕様） | `fn sum_to(n: u64) -> u64`（ループ） | `def sumTo : Nat → Nat`（再帰） |
| 確かめたい実装 | `fn sum_fast(n: u64) -> u64` | `def sumFast (n : Nat) : Nat` |
| 確かめたい主張 | （書く場所がない） | `structure SumSpec`（`∀ n, f n = sumTo n`） |
| 確かめる単位 | `#[test] fn` | `theorem` |
| 1 つの確認 | `assert_eq!(sum_fast(n), sum_to(n))` | 命題 `sumFast n = sumTo n` |
| たくさんの n を扱う方法 | `for n in 0..=1000`（**有限個を実行**） | `induction n`（**基底と帰納段階で、すべての n**） |
| 確かめるタイミング | `cargo test` で **実行** する | `lake build` で **型検査** する（実行しない） |
| 失敗したら | `assert_eq!` が panic し、失敗した n が分かる | ビルドが落ち、反例の条件が分かる |

いちばん大きな違いは、「たくさんの n を扱う方法」の行です。

- Rust の `for n in 0..=1000` は、1001 回 **実際に計算して** 比べます。n を増やせば時間もかかり、無限には増やせません
- Lean の `induction n` は、**計算しません**。「n = 0 で成り立つ」と「k で成り立つなら k + 1 でも成り立つ」の 2 つを示すだけで、n が 1 兆でも 10¹⁰⁰ でも成り立つことになります

Lean の証明は「実行」ではなく「型検査」なので、`sumTo 1000000000000` を実際に計算することはありません。
**証明は、無限個のテストケースを、有限の推論で置き換える** ものだと言えます。

## PR：「オーバーフロー対策で分けて計算しました」

`n * (n + 1)` は n が大きいと途中の値が大きくなります。そこで、ある開発者が次の変更を出したとします。

```rust:rust-vs-lean/src/lib.rs
/// PR の実装: 「n*(n+1) が大きくなるのを避けるため」に分けて計算する。
pub fn sum_split(n: u64) -> u64 {
    n * n / 2 + n / 2
}
```

`n(n+1)/2 = n²/2 + n/2` なので、数式としては同じに見えます。
しかし整数の割り算は **切り捨て** なので、n が奇数のときは 2 つの項で 0.5 ずつ切り捨てられ、**答えが 1 小さく** なります。

```
n = 3:  正しい和  = 0 + 1 + 2 + 3 = 6
        PR の実装 = 3*3/2 + 3/2 = 4 + 1 = 5
```

### Rust の例示テスト: 通ってしまう

```rust:rust-vs-lean/src/lib.rs
#[test]
fn example_sum_split() {
    for (n, want) in CASES {
        assert_eq!(sum_split(n), want, "sum_split({n})");
    }
}
```

```console
$ cargo test --lib
test tests::example_sum_split ... ok
```

切りのいい数 0, 10, 100, 1000, 10000 は、たまたま **すべて偶数** です。偶数ではバグが表に出ないので、テストは通ってしまいます。
テストの入力の選び方の偏りが、そのまま見逃しになりました。

### Rust の範囲テスト: n = 1 で落ちる

```console
$ cargo test --lib -- --ignored
test tests::range_sum_split ... FAILED
thread 'tests::range_sum_split' panicked at 'assertion failed: `(left == right)`
  left: `0`,
 right: `1`: n = 1', src/lib.rs:70:13
```

0〜1000 のすべての n を試せば、`n = 1` で見つかります。
このバグに限って言えば、範囲テストで十分でした。
ただしそれは、**バグが 0〜1000 の中に現れたから** です。バグが 1001 以上でしか現れない実装だったら、範囲テストも通ってしまいます。
どこまで試せば十分かは、テストを書く時点では分かりません。

### Lean: ビルドが落ちる

Lean の実装を同じように変えると、証明が通らなくなります。

```diff_lean:SpecDemo/Sum/Impl.lean
 def sumFast (n : Nat) : Nat :=
-  n * (n + 1) / 2
+  n * n / 2 + n / 2
```

```console
$ lake build
error: SpecDemo/Sum/Proof.lean:28:4: omega could not prove the goal:
a possible counterexample may satisfy the constraints
  e ≥ 0
  d ≥ 0
  -1 ≤ 2*c - e ≤ 0
  -1 ≤ 2*b - d ≤ 0
  a ≥ 0
  a ≥ 0
  a - b - c ≥ 1
where
 a := ↑(sumTo n)
 b := ↑(n * n) / 2
 c := ↑n / 2
 d := ↑n * ↑n
 e := ↑n
error: build failed
```

`a - b - c ≥ 1` は「正しい和 `sumTo n` が、PR の実装 `n*n/2 + n/2` より 1 以上大きい」場合がありうる、という意味です。
例えば `n = 1`（`e = 1`, `d = 1`, `b = 0`, `c = 0`, `a = 1`）がこの条件を満たします。

Lean の証明は、**どの n でバグが現れるかを事前に知らなくても** 落ちます。
「すべての n で成り立つ」という主張が、1 つでも例外があれば証明できないからです。

反例が分かれば、「仕様を満たさない」ことも Lean の定理として示せます。
Rust のテストが「n = 1 で失敗した」という **実行結果** なのに対し、こちらは「この実装は仕様を満たさない」という **定理** です。

```lean
def sumSplit (n : Nat) : Nat := n * n / 2 + n / 2

/-- 例示テストと同じ偶数の入力では、仕様と一致してしまう -/
example : sumSplit 0 = sumTo 0 ∧ sumSplit 10 = sumTo 10 ∧ sumSplit 100 = sumTo 100 := by
  decide

/-- しかし n = 1 で仕様を破る -/
theorem sumSplit_not_spec : ¬ SumSpec sumSplit :=
  fun h => absurd (h.correct 1) (by decide)
```

## 逆に、Lean の証明が言っていないこと

ここまで読むと Lean の証明が万能に見えますが、そうではありません。

Rust の `sum_fast` は、`n = 4294967296`（2³²）でオーバーフローします。

```rust
fn main() {
    println!("{}", sum_fast(4_294_967_295)); // 2³² - 1
    println!("{}", sum_fast(4_294_967_296)); // 2³²
}
```

```console
# デバッグビルドで実行した結果
9223372034707292160
thread 'main' panicked at 'attempt to multiply with overflow'
```

`n * (n + 1)` が `u64` の上限（約 1.8 × 10¹⁹）を超えるためです。デバッグビルドでは panic し、リリースビルドでは値が折り返して間違った答えになります。
もちろん、例示テストも範囲テスト（0〜1000）も、このバグは見つけません。

一方、Lean の `sumFast` は `Nat`（上限のない自然数）で書かれているので、オーバーフローは起きず、証明は正しく通ります。
**Lean の証明が言っているのは「`Nat` で書いた `sumFast` は正しい」ことであって、「Rust の `u64` で書いた `sum_fast` は正しい」ことではありません。**

これは、連載で繰り返してきた「検証されるのは Lean で書いたモデル」という限界の具体例です。
[おまけ3](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842) では、こうしたモデルと本番の差を、プロパティベーステストで見つける方法を紹介しました。

ちなみに、PR の作者の「オーバーフロー対策」という動機自体は正しいものです。
`n * (n + 1) / 2` の途中の値を小さくしたいなら、`n` と `n + 1` のうち偶数のほうを先に 2 で割る、という書き方が使えます。
その書き換えが仕様を満たすかどうかも、Lean なら証明で確かめられます。

## まとめ: テストと証明の違い

| | Rust の例示テスト・範囲テスト | Lean の証明 |
| --- | --- | --- |
| 書くもの | 入力と期待値、または入力の範囲 | 「すべての n で成り立つ」という命題と、その証明 |
| 確かめ方 | **実行する**（n を 1 つずつ計算する） | **型検査する**（計算せずに推論で示す） |
| 扱える n | 有限個（書いた個数、または範囲の分だけ） | すべての n（数学的帰納法で、基底と帰納段階の 2 つを示す） |
| 見逃すもの | 試さなかった n で現れるバグ | モデル（`Nat`）と本番のコード（`u64`）の差 |
| 確かめる対象 | 本番の Rust のコード | Lean で書いたモデル |

- Rust のテストは「**この n では正しい**」を、Lean の証明は「**すべての n で正しい**」を言う
- 「すべての n」を有限の手間で示す道具が **数学的帰納法** で、Lean では `induction` がそのまま基底と帰納段階に分けてくれる
- 例示テストは入力の選び方に偏りがあると見逃す（今回は「切りのいい数」がすべて偶数だった）。範囲テストは範囲の外を見逃す。証明は **どこにバグがあるかを事前に知らなくても** 落ちる
- ただし、証明が扱うのは Lean のモデルで、本番の Rust のコードそのものではない。オーバーフローのような差は、テストの側で確かめる必要がある

連載の言葉で言えば、**仕様を守っているかの確認は Lean の責務、仕様が正しいかと、モデルと本番の差の確認は人間（とテスト）の責務** です。

## 試してみる

```sh
git clone https://github.com/kokeshiM0chi/lean-sample.git

# Rust のテスト
cd lean-sample/rust-vs-lean
cargo test --lib                 # 例示テストと範囲テスト（正しい実装）: 成功
cargo test --lib -- --ignored    # 範囲テスト（PR の実装）: n = 1 で失敗

# Lean の証明
cd ../spec-violation-demo
lake build                                       # 成功
git switch pr/sum-split-formula && lake build    # ❌ PR の実装: ビルドが落ちる
```
