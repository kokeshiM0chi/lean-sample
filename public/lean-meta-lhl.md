---
title: >-
  Meta の code-proof と Leanified Hoare Logic ― Lean
  で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する
tags:
  - lean
  - lean4
  - 形式検証
  - ホーア論理
  - AIエージェント
private: false
updated_at: '2026-12-15T10:53:15+09:00'
id: bd72e216f2b127e2b868
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
この記事は、連載「Lean で仕様違反を検出する」の
[第 1 回「仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例」](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)
の **税込価格の例** を使って説明します。第 1 回を読んでいなくても分かるように、必要な部分はこの記事にも載せています。
:::

:::note
**リポジトリ**

- Meta の公開物
  - [facebookresearch/leanified-hoare-logic](https://github.com/facebookresearch/leanified-hoare-logic) ― LHL 本体（Lean 4 の命令型言語・意味論・Hoare 論理）
  - [facebookresearch/code-proof](https://github.com/facebookresearch/code-proof) ― AI エージェント向けの検証スキル（breeze / flight / cert）
  - [facebookresearch/proofcert](https://github.com/facebookresearch/proofcert) ― C 言語の検証器（CompCert の C 意味論の Lean 版）
  - [code-proof の証明例（docs/proof-examples）](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples) ― Apache の CVE、Linux の CVE、FastLZ などの実例
- この記事のサンプルコード
  - [kokeshiM0chi/lean-sample/lhl-demo](https://github.com/kokeshiM0chi/lean-sample/tree/main/lhl-demo) ― 税込ループの証明と、off-by-one の反証（`lake build` で検査済み）
:::

## はじめに

2026 年 12 月 14 日、Meta Superintelligence Labs がブログ記事 [Code proof for everybody](https://research.meta.ai/blog/code-proof-for-everybody) で、
**Lean を使ってソフトウェアの正しさを確かめる道具一式** を公開しました。

タイトルの「for everybody」が示すとおり、狙いは **形式検証を専門家だけのものから、普通の開発者の道具にする** ことです。
そのために、2 つの方向で Lean の使い方を広げています。

1. **Lean で書いたコードだけでなく、C・Go・Java などの「普通のコード」を検証の対象にする**
   - 命令型のコード（変数の書き換え、`while` ループ、配列）を扱うための **Hoare 論理** を Lean に載せた（Leanified Hoare Logic、LHL）
2. **証明を書く作業を AI エージェントに任せる**
   - エージェントにコードを Lean に写させ、仕様を証明させるか、バグの反例を見つけさせる（code-proof）

この記事の流れは次のとおりです。

1. 第 1 回の税込価格の例と、そこで残っていた課題を確認する
2. Meta の公開物が **Lean をどう強化しているか** を、層ごとに整理する
3. 課題に LHL がどう取り組んでいるかを、**同じ税込価格の例** で動かして確かめる
4. code-proof で **どんな使い方ができるか** を、公開されている実例とともに目的別に紹介する
5. Meta が社内のプロジェクトにどう適用しているかを紹介し、税込価格の例に当てはめて適用の流れをイメージする

## 第 1 回でやったこと

第 1 回では、税込価格の計算（消費税 10%、1 円未満切り捨て）を例に、
**仕様を Lean の定理として書き、仕様を破る PR を `lake build`（CI）で落とす** 仕組みを作りました。

実装は Lean の関数です。

```lean:SpecDemo/Tax/Impl.lean
def taxIncluded (price : Nat) : Nat :=
  price * 110 / 100
```

仕様は「どんな関数なら合格か」を性質として書きました（抜粋）。

```lean:SpecDemo/Tax/Spec.lean
structure TaxSpec (f : Nat → Nat) : Prop where
  /-- 税込価格は 1.1 倍を超えない（切り上げ・四捨五入は禁止） -/
  upper : ∀ p, f p * 100 ≤ p * 110
  /-- 切り捨てで失うのは 1 円未満だけ -/
  lower : ∀ p, p * 110 < (f p + 1) * 100
  ...
```

証明は `omega`（整数の線形算術を自動で解くタクティク）に任せ、「四捨五入にしました」という PR はビルドが失敗して落ちる、という流れでした。

### 第 1 回のやり方で残っていた課題

この方法は強力ですが、実務に持ち込もうとすると、次の壁に当たります。

| 課題 | 内容 |
| --- | --- |
| **実装が Lean で書かれている前提** | 本番のコードは Go や TypeScript や C です。第 1 回では Lean の関数を検証しただけで、本番コードと同じであることは別に確かめる必要がありました（第 2 回では go-lean で Go を Lean に変換しました） |
| **ループや配列を素直に扱えない** | `taxIncluded` は 1 つの価格を計算する純粋な関数でした。実際のコードでは「カートの全商品に税込価格を付ける `for` ループ」のように、変数を書き換えながら配列を処理します |
| **範囲外アクセスなどの実行時エラー** | Lean の関数には「配列の範囲外を読んでクラッシュする」という概念がありません。しかし本番のバグの多くは、まさにそこで起きます |
| **証明を書く人が必要** | `omega` で自動証明できる範囲を超えると、人が証明を書く必要がありました |

Meta の公開物は、この 4 つの課題それぞれに対するアプローチを示しています。

## Meta が公開したもの

| 名前 | 役割 | リポジトリ |
| --- | --- | --- |
| **Leanified Hoare Logic（LHL）** | 命令型の小さな言語とその意味論を Lean 4 で定義し、その上で Hoare 論理を使えるようにしたもの。ループや配列、範囲外アクセスなどのエラーを扱える | [facebookresearch/leanified-hoare-logic](https://github.com/facebookresearch/leanified-hoare-logic) |
| **code-proof** | LHL などを使って、AI エージェントにバグ探しや証明をさせる Agent Skill。Claude Code、Codex、Cursor などで使える | [facebookresearch/code-proof](https://github.com/facebookresearch/code-proof) |
| **ProofCert** | C コンパイラ CompCert の C 言語の意味論を Lean に移植した検証器。C のコードに未定義動作がないことを証明する | [facebookresearch/proofcert](https://github.com/facebookresearch/proofcert) |

第 1 回の課題との対応は次のとおりです。

| 第 1 回の課題 | Meta のアプローチ |
| --- | --- |
| 実装が Lean で書かれている前提 | 本番コードを Lean の上の言語（LHL）や意味論に写す。写す作業はエージェントが行い、反例は本番コードで再実行して確かめる |
| ループや配列を素直に扱えない | LHL の言語には `WHILE` や配列がそのままある。Hoare 論理で証明する |
| 範囲外アクセスなどの実行時エラー | LHL の意味論では、範囲外アクセスやゼロ除算は **フォルト** として定義されている。正しさの定義に「フォルトを起こさない」が含まれる |
| 証明を書く人が必要 | 人（または AI）が考えるのはループ不変条件だけ。残りは検証条件の生成と自動証明に任せる。さらに全体をエージェントに任せる |

## Meta は Lean をどう強化しているのか

Lean 単体は、「数学の定理や、Lean で書いた関数の性質を証明し、その証明を機械的に検査する」道具です。
Meta の公開物は、この Lean の上に **層を積み重ねて**、「普通のコードのバグを見つける・ないことを証明する」道具に変えています。

```mermaid
flowchart BT
    L["Lean 4 のカーネル<br/>証明を検査する（ここだけは信頼する）"]
    LHL["LHL<br/>命令型言語・意味論・Hoare 論理・VCGen・自動証明タクティク"]
    SEM["言語ごとの意味論（code-proof の semantics/）<br/>C, C++, Go, Java, Python, Rust, TypeScript など 15 言語"]
    PC["ProofCert<br/>CompCert の C 意味論の Lean 版"]
    CP["code-proof スキル<br/>エージェントの手順書・レーン・反例の再実行・監査"]
    DEV["開発者・AI エージェント<br/>「この関数を検査して」と頼む"]
    L --> LHL
    L --> SEM
    L --> PC
    LHL --> CP
    SEM --> CP
    PC --> CP
    CP --> DEV
```

それぞれの層が、Lean に何を足しているかを表にします。

| 層 | Lean 単体では足りないこと | 足したもの | リポジトリ |
| --- | --- | --- | --- |
| **LHL** | 変数の書き換え・ループ・配列の範囲外アクセスを素直に表せない。ループの証明の手順が決まっていない | 命令型の言語と、フォルトを含む意味論。Hoare 論理・最弱事前条件・VCGen の 3 つの証明方法と、その **健全性の証明**。`hoare_vcg`・`hoare_arith` などのタクティク。反証の書き方 | [leanified-hoare-logic](https://github.com/facebookresearch/leanified-hoare-logic) |
| **言語ごとの意味論** | Go や Python のコードを、そのまま Lean で扱えない | 各言語を Lean に機械的に翻訳する仕組みと、その意味論。意味論は **各言語のコンパイラやインタプリタとの差分テスト** で確かめる | [code-proof/skills/code-proof/semantics](https://github.com/facebookresearch/code-proof/tree/main/skills/code-proof/semantics) |
| **ProofCert** | C の未定義動作（範囲外アクセス、ヌルポインタなど）を Lean で扱えない | 検証済みコンパイラ CompCert の C 意味論を Lean に移植。C のファイルから Lean のモデルを取り出し、未定義動作がないことを証明する | [proofcert](https://github.com/facebookresearch/proofcert) |
| **code-proof スキル** | 上の道具を使いこなすには専門知識が要る | エージェントが従う **手順書**（どのレーンを選び、何を記録し、何を確かめるか）。反例を本番コードで再実行するスクリプト。`sorry` や独自の公理がないかの検査。レポートの書式 | [code-proof](https://github.com/facebookresearch/code-proof) |

ポイントは、**どの層を足しても、最後に証明を検査するのは Lean のカーネルだけ** ということです。
タクティクやエージェントや翻訳器にバグがあっても、間違った証明が通ることはありません。
信頼しなければならないのは「意味論が本物の言語と一致しているか」という部分で、ここを差分テスト（flight）や CompCert（cert）で補強しています。

ここからは、LHL を理解するのに必要な Hoare 論理を基本から説明し、そのあと税込価格の例を LHL で書きます。

## Hoare 論理の初歩

すでに知っている方は[次の節](#税込価格の例を-lhl-で書く)まで飛ばしてください。

### Hoare 3 つ組

Hoare 論理は、1969 年に Tony Hoare が論文 [An axiomatic basis for computer programming](https://doi.org/10.1145/363235.363259) で提案した、
**命令型プログラムの正しさを証明するための規則の集まり** です。

中心になるのは、次の形の **Hoare 3 つ組（Hoare triple）** です。

```
{P} c {Q}
```

- `c` はプログラム（コード）
- `P` は **事前条件**: 実行前の状態について仮定すること
- `Q` は **事後条件**: 実行後の状態について保証すること

読み方は「`P` が成り立つ状態から `c` を実行すると、終わったときに `Q` が成り立つ」です。
関数のドキュメントに書く「引数は 0 以上であること」「戻り値は配列の最大値」を、論理式で書いたものだと思ってください。

第 1 回の税込価格を Hoare 3 つ組で書くと、例えば次のようになります。

```
{price ≥ 0}   y := price * 110 / 100   {y * 100 ≤ price * 110}
```

「`price` が 0 以上なら、計算後の `y` は 1.1 倍を超えない」という意味で、第 1 回の仕様 `upper` と同じことを言っています。
第 1 回では仕様を「関数 `f` の性質」として書きましたが、Hoare 論理では「コードを実行する前と後の状態の関係」として書きます。
**変数を書き換えるコードの仕様を書くのに向いた形** です。

ほかの例も見てみます。

```
{x = 5}       y := x + 1        {y = 6}
{x ≥ 0}       y := x + 1        {y ≥ 1}
{true}        if x < 0 then y := -x else y := x   {y ≥ 0}
```

1 つ目と 2 つ目は同じコードですが、事前条件が違うので保証できる事後条件も違います。
3 つ目は「どんな状態から始めても（`true`）、終わったとき `y` は 0 以上」、つまり絶対値の計算を表します。

### 規則を組み合わせて証明する

Hoare 論理には、プログラムの構文ごとに規則があります。主なものは次のとおりです。

| 構文 | 規則の考え方 |
| --- | --- |
| 代入 `x := e` | 実行後に `Q` が成り立つためには、実行前に「`Q` の `x` を `e` で置き換えたもの」が成り立てばよい |
| 逐次実行 `c₁ ; c₂` | `{P} c₁ {R}` と `{R} c₂ {Q}` から `{P} c₁ ; c₂ {Q}` を得る。間の `R` が橋渡しになる |
| 条件分岐 `if b then c₁ else c₂` | 「`P` かつ `b`」から `c₁` で `Q`、「`P` かつ `b` でない」から `c₂` で `Q` を示す |
| ループ `while b do c` | **ループ不変条件** `I` を決めて、次の節の 3 つを示す |

代入の規則は、最初は逆向きに見えるかもしれません。
例えば `{?} y := x + 1 {y ≥ 1}` の `?` を求めるには、`y ≥ 1` の `y` を `x + 1` で置き換えて `x + 1 ≥ 1`、つまり `x ≥ 0` が得られます。
上の 2 つ目の例はこうして導けます。

税込価格の例も同じです。`{?} y := price * 110 / 100 {y * 100 ≤ price * 110}` の `?` は、
`y` を置き換えて `(price * 110 / 100) * 100 ≤ price * 110` になります。これは切り捨て除算の性質から常に成り立つので、`omega` で証明できます。
第 1 回で `omega` が証明していたのは、ちょうどこの式でした。

このように **事後条件から逆算して、必要な事前条件を求める** のが Hoare 論理の基本的な使い方です
（この逆算で得られる最も弱い条件を **最弱事前条件**（weakest precondition）と呼びます）。

### ループ不変条件

代入や分岐は規則を機械的に当てはめれば済みますが、**ループだけは人間の発想が要ります**。
ループが何回回るかは実行するまで分からないので、「各回でどうなるか」を全部書き下すことができないからです。

そこで、**ループの各回の前後で成り立ち続ける条件** `I` を 1 つ決めます。これをループ不変条件（loop invariant）と呼びます。
`while b do c` について `{P} while b do c {Q}` を示すには、次の 3 つを示せば十分です。

1. **入るとき**: `P` ならば `I`（ループに入る前に不変条件が成り立つ）
2. **保たれる**: `{I かつ b} c {I}`（条件 `b` が真で 1 回回っても、不変条件は崩れない）
3. **抜けるとき**: 「`I` かつ `b` でない」ならば `Q`（ループを抜けたら事後条件が成り立つ）

数学的帰納法と同じ形です。1 が基底、2 が帰納段階、3 が結論にあたります。

第 1 回の `taxIncluded` を、カートの全商品に適用するループにしてみます。Go で書くと次のようになります。

```go
for i := 0; i < n; i++ {
    a[i] = a[i] * 110 / 100
}
```

不変条件は「`a[0..i)`（`i` より前）は税込済みで、`a[i..)`（`i` 以降）は元のまま」です。
`a = [100, 200, 98]`、`n = 3` で実行すると、ループ条件 `i < n` を判定する時点の状態は次のようになります。

| `i` | `a` | `a[0..i)` は税込済み？ | `a[i..)` は元のまま？ |
| --- | --- | --- | --- |
| 0 | `[100, 200, 98]` | ✅（空なので自明） | ✅ |
| 1 | `[110, 200, 98]` | ✅ `[110]` | ✅ `[200, 98]` |
| 2 | `[110, 220, 98]` | ✅ `[110, 220]` | ✅ `[98]` |
| 3 | `[110, 220, 107]` | ✅ `[110, 220, 107]` | ✅（空なので自明） |

（98 円の税込は `98 * 110 / 100 = 107` で、第 1 回の仕様の具体例 `f 98 = 107` と同じです。）

どの行でも不変条件が成り立っています（1 と 2）。
最後の行では `i < n` が偽なので `i = n`、不変条件の前半は「`a[0..n)` 全体が税込済み」になり、これがそのまま事後条件です（3）。

表は 1 つの入力についての確認にすぎませんが、1〜3 を **任意の `n` と任意の配列について** 証明すれば、すべての入力で正しいことになります。
第 1 回で書いた「テストは『この入力では正しい』と言い、証明は『どの入力でも正しい』と言う」の、ループ版です。

### 検証条件と自動証明

不変条件を決めると、1〜3 はそれぞれ「状態についての論理式」になります。これを **検証条件**（verification condition、VC）と呼びます。
検証条件を作る作業（代入の置き換え、分岐の場合分け、ループの 1〜3）は機械的にできるので、プログラムに任せられます。
このプログラムを **検証条件生成器**（VCGen）と呼びます。

生成された検証条件の多くは、整数の不等式や配列の添字の計算です。第 1 回と同じく `omega` などの自動証明で閉じられます。
まとめると、**人間（または AI）が考えるべきなのは不変条件だけ** になります。

### Hoare 論理を「Lean に載せる」とは

Hoare 論理の規則は、普通は紙の上で使います。規則自体が正しいか（健全か）は、論文の証明を信じるしかありません。

LHL は、これを Lean の中で行います。

1. LHL の言語の **構文**（`Cmd`：代入、`WHILE` など）を Lean のデータ型として定義する（**ディープ埋め込み**）
2. その言語の **意味論**（プログラムを実行すると状態がどう変わるか、`BigStep`）を Lean で定義する。範囲外アクセスやゼロ除算は「フォルト」という実行結果になる
3. Hoare 論理の規則が意味論に対して **健全**（規則で証明できたことは、実行しても本当に成り立つ）であることを、Lean で証明する

3 があるので、Hoare 論理の規則で証明した結果を、意味論上の正しさとして信頼できます。
信頼する必要があるのは、構文と意味論の定義（`LHL/Core.lean`）と Lean のカーネルだけです。
規則や自動証明のタクティクにバグがあっても、間違った定理は Lean が受け付けません。

### LHL の `Holds`

LHL では、仕様を `Spec`（事前条件と事後条件）で書き、正しさを `Holds spec program` という命題で表します。
`LHL/Core.lean` の定義では、次の 2 つを意味します。

- 事前条件を満たすどの初期状態から `main` を実行しても、**フォルトを起こさない**
- 停止した実行は、すべて **事後条件を満たす**

「停止したなら」なので、停止性（無限ループしないこと）は含みません。
一方、フォルトが意味論に入っているので、**off-by-one で配列の範囲外を読むようなバグは、事後条件を書かなくても検出できます**。
これは、第 1 回の Lean の関数では表せなかった種類のバグです。

## 税込価格の例を LHL で書く

サンプルコードは [lean-sample/lhl-demo](https://github.com/kokeshiM0chi/lean-sample/tree/main/lhl-demo) にあります。

### プロジェクトの設定

LHL を Lake の依存として取り込みます。Lean のバージョンは LHL に合わせて v4.35.0 にします。
`warningAsError = true` で `sorry` を禁止するのは第 1 回と同じです。

```toml:lakefile.toml
name = "lhl-demo"
version = "0.1.0"
defaultTargets = ["LhlDemo"]

[leanOptions]
autoImplicit = false
warningAsError = true

[[require]]
name = "LHL"
git = "https://github.com/facebookresearch/leanified-hoare-logic"
rev = "6c0c255fe849e9b4255942679578d6bd95608e1d"

[[lean_lib]]
name = "LhlDemo"
```

### 実装: LHL の言語で書く

第 1 回では実装を Lean の関数で書きましたが、LHL では **命令型の言語** で書きます。
上の Go のループをそのまま写したものです（最後に処理件数を `r` に入れています）。

```lean:LhlDemo/TaxLoop.lean
def mainBody : Cmd :=
  "i" ::= 0 ;;
  WHILE (V "i" <? G "n") (
    A "a" (V "i") ::= A "a" (V "i") * 110 / 100 ;;
    "i" ::= V "i" + 1) ;;
  "r" ::= V "i"

/-- 入力: グローバル変数 `n` と、長さ `n` のグローバル配列 `a`。 -/
def program : Program where
  ints := ["n"]
  arrays := [("a", G "n")]
  procs := [("main", proc [] ["i", "r"] mainBody)]
  main := "main"
```

記法は次のとおりです。

| 記法 | 意味 |
| --- | --- |
| `"i" ::= e` | ローカル変数 `i` への代入 |
| `V "i"` / `G "n"` | ローカル変数 `i` / グローバル変数 `n` の読み出し |
| `A "a" i` | 配列 `a` の `i` 番目の読み出し（左辺に置くと書き込み） |
| `WHILE b (c)` / `c₁ ;; c₂` | ループ / 逐次実行 |
| `<?` | 比較（`<` の LHL 版） |

`A "a" (V "i") * 110 / 100` の部分が、第 1 回の `taxIncluded` の `price * 110 / 100` にあたります。
LHL の値はすべて整数（`Int`）で、`/` は Lean の `Int` の除算と同じです。

### 仕様: 事前条件と事後条件

```lean:LhlDemo/TaxLoop.lean
def spec : Spec where
  pre := fun σ => 0 ≤ σ.gv "n" ∧ (σ.arr "a").length = (σ.gv "n").toNat
  post := fun σ e =>
    (e.state.arr "a").length = (σ.arr "a").length ∧
    (∀ k : Nat, k < (σ.arr "a").length →
      (e.state.arr "a")[k]?.getD 0 =
        (σ.arr "a")[k]?.getD 0 * 110 / 100) ∧
    e.state.lv "r" = σ.gv "n"
```

`σ` は初期状態、`e.state` は終了状態です。

- 事前条件: `n` は 0 以上で、配列 `a` の長さは `n`
- 事後条件:
  - 配列の長さは変わらない
  - どの要素も「元の価格 `* 110 / 100`」、つまり **第 1 回の `taxIncluded` を適用した値** になる
  - `r` は `n` に等しい

第 1 回の `TaxSpec`（1.1 倍を超えない、など）は「1 つの価格の計算」の仕様でした。
今回の仕様は「その計算を、配列の全要素に漏れなく、範囲外アクセスなしに適用する」ことの仕様です。
**計算そのものの正しさ（第 1 回）と、それを使うループの正しさ（今回）を分けて確かめている** と考えると分かりやすいと思います。

### 証明: ループ不変条件を 1 つ書く

証明は、LHL リポジトリにある例 [`LHL/Examples/HoareLoop.lean`](https://github.com/facebookresearch/leanified-hoare-logic/blob/main/LHL/Examples/HoareLoop.lean) を手本にしています。

:::note info
**`HoareLoop.lean` とは**

LHL には `LHL/Examples/` に 12 個の例のプログラムと、その仕様と証明が入っています。
`HoareLoop.lean` はその 1 つで、**Hoare 論理の方法でループを含むプログラムを証明する手順を示した例** です。
対象は「配列 `a[0..n)` の全要素を 2 倍にし、最後にカウンタ `i` を `r` にコピーする」プログラムです。

```lean
def mainBody : Cmd :=
  "i" ::= 0 ;;
  WHILE (V "i" <? G "n") (
    A "a" (V "i") ::= A "a" (V "i") + A "a" (V "i") ;;
    "i" ::= V "i" + 1) ;;
  "r" ::= V "i"
```

ファイル冒頭のコメントでは、「ループ 1 つにつき不変条件を 1 つ渡して `hoare_vcg [I]` を呼び、仕上げを `hoare_arith` で行う」例だと説明されています。
今回の税込ループは、この例のループ本体を `a[i] + a[i]` から `a[i] * 110 / 100` に変えただけなので、証明もほぼ同じ形になります。

LHL には証明の方法が 4 つあり、例のファイル名はそれを表しています。

| ファイル名 | 方法 |
| --- | --- |
| `Proofs.lean` | 意味論（`BigStep`）から直接証明する |
| `Hoare*.lean` | Hoare 論理の規則で証明する（今回の方法） |
| `WP*.lean` | 最弱事前条件で証明する |
| `Vcgen*.lean` | 検証条件生成器（VCGen）で証明する |
:::

```lean:LhlDemo/TaxLoop.lean
open LHL.Hoare in
theorem program_ok : ProgramProvable spec program := by
  refine programProvable_of_main ⟨_, rfl, fun σ₀ hentry hpre => ?_⟩
  obtain ⟨hn, hlen⟩ := hpre
  generalize ha : σ₀.arr "a" = a₀ at hlen
  -- ループ不変条件: `a[0..i)` は税込済み、`a[i..)` は元のまま
  hoare_vcg [fun σ => σ.gv "n" = σ₀.gv "n" ∧ 0 ≤ σ.lv "i" ∧ σ.lv "i" ≤ σ.gv "n" ∧
    (σ.arr "a").length = a₀.length ∧
    ∀ k : Nat, k < a₀.length →
      (σ.arr "a")[k]?.getD 0 =
        if (k : Int) < σ.lv "i" then a₀[k]?.getD 0 * 110 / 100
        else a₀[k]?.getD 0]
  · intro σ ⟨hn', hi0, hin, hl, hcells⟩
    hoare_simp [spec, ha] at hn' hin hl hcells ⊢
    refine ⟨fun hlt => ?_, fun hge => ?_⟩
    · -- ループ 1 回分: 読み書きが配列の範囲内であること、不変条件が保たれること
      have hk : (σ.loc "i").toNat < a₀.length := by hoare_arith
      hoare_simp [hl, hk, hi0]
      refine ⟨by hoare_arith, by hoare_arith, by hoare_arith, fun k hk' => ?_⟩
      rw [hcells k hk', hcells _ hk]
      split <;> split <;> hoare_arith
    · -- ループを抜けたとき: `i = n` なので全要素が税込済み
      refine ⟨hl, fun k hk => ?_, by hoare_arith⟩
      rw [hcells k hk]
      split <;> hoare_arith
  · -- 初期状態が不変条件を満たす
    hoare_arith [ha]

theorem program_holds : Holds spec program :=
  LHL.Hoare.holds_of_programProvable program_ok
```

上から順に読んでいきます。

1. `programProvable_of_main` で、「`main` の本体について Hoare 3 つ組を示せばよい」という形にします。
   `σ₀` が初期状態、`hpre` が事前条件の仮定です
2. `generalize ha : σ₀.arr "a" = a₀` で、初期の配列に `a₀` という名前を付けます。不変条件で「元の価格」を指すためです
3. `hoare_vcg [...]` に **不変条件** を渡します。中身は上の表で確かめた「`a[0..i)` は税込済み、`a[i..)` は元のまま」を Lean で書いたものです
   - `(σ.arr "a")[k]?.getD 0` は「`k` 番目の要素（範囲外なら 0）」
   - `if (k : Int) < σ.lv "i" then 税込 else 元のまま` が、`i` の前後で場合分けした部分
   - `0 ≤ i ∧ i ≤ n` と配列の長さは、`a[i]` の読み書きが範囲内であることを示すために入れています
4. `hoare_vcg` が、代入・逐次実行の規則を当てはめて検証条件を生成します。残るゴールは 2 つです
   - 1 つ目の `·`: **保たれる**（ループ条件が真の場合）と **抜けるとき**（偽の場合）。`refine ⟨fun hlt => ?_, fun hge => ?_⟩` で 2 つに分けています
   - 2 つ目の `·`: **入るとき**（初期状態で不変条件が成り立つ）
5. それぞれを `hoare_simp`（状態の更新を展開する）と `hoare_arith`（整数の算術を自動で証明する。第 1 回の `omega` にあたる）で閉じます。
   `split` は不変条件の `if` を場合分けするタクティクです
6. 最後の `program_holds` で、LHL が証明済みの **Hoare 論理の健全性**（`holds_of_programProvable`）を使い、
   規則で示した `ProgramProvable` を意味論上の `Holds` に変換します

`ProgramProvable` は「Hoare 論理の規則で証明できた」、`Holds` は「実際に実行しても正しい」という意味です。
健全性の定理が、その 2 つをつないでいます。

## 仕様を破る PR を反証する: off-by-one

第 1 回では「四捨五入にしました」という PR を落としました。今回は、ループ条件を `i < n` から `i <= n` に変える PR を考えます。

```go
for i := 0; i <= n; i++ {   // ← バグ
    a[i] = a[i] * 110 / 100
}
```

LHL で書くと次のとおりです。

```lean:LhlDemo/TaxLoopBug.lean
def buggyBody : Cmd :=
  "i" ::= 0 ;;
  WHILE (V "i" <=? G "n") (
    A "a" (V "i") ::= A "a" (V "i") * 110 / 100 ;;
    "i" ::= V "i" + 1) ;;
  "r" ::= V "i"

def buggyProgram : Program :=
  { program with procs := [("main", proc [] ["i", "r"] buggyBody)] }
```

このプログラムでは `program_ok` と同じ証明は通りません。
ただ、第 1 回でも触れたとおり、「証明が通らない」だけでは、証明の書き方が悪いのか本当にバグなのかが分かりません。

LHL では、**具体的な反例の実行を組み立てて `¬ Holds`（仕様を満たさない）を証明** できます。
反例は `n = 0`、`a = []`（空のカート）です。`i = 0` で `0 <= 0` が真になってループに入り、`a[0]` の読み出しが範囲外になります。

```lean:LhlDemo/TaxLoopBug.lean
/-- 反例の初期状態: すべてのグローバル変数が 0（`n = 0`）、配列はすべて空、ローカル変数は 0。 -/
def badEntry : State := ⟨⟨fun _ => 0, fun _ => []⟩, fun _ => 0⟩

theorem buggy_not_holds : ¬ Holds spec buggyProgram := by
  rintro ⟨proc, hp, H⟩
  cases hp
  -- `badEntry` は正しい初期状態（配列 `a` の長さ = n = 0）
  have hentry : IsEntryState buggyProgram badEntry := by
    refine ⟨_, _, rfl, fun ga => ?_⟩
    by_cases h : ga = "a"
    · subst h; rfl
    · simp [buggyProgram, program, findSize, Ne.symm h]
  -- 事前条件も満たす
  have hpre : spec.pre badEntry := by
    simp [spec, badEntry, State.gv, State.arr]
  -- 実際の実行: i := 0 → `0 <= 0` で 1 回目に入る → `a[0]` の読み出しが範囲外
  have hrun : BigStep buggyProgram.table buggyBody badEntry (.error .readOutOfBounds) :=
    .seq_ok (.lassign_ok rfl)
      (.seq_err
        (.while_true_err
          (by simp [evalBExpr, evalExpr, State.updLocal, upd, IntCmpOp.apply, badEntry])
          (.seq_err
            (.store_err_val (i := 0)
              (by simp [evalExpr, State.updLocal, upd])
              (by simp [evalExpr, State.updLocal, upd, badEntry])))))
  -- `Holds` ならフォルトは起きないはずなので矛盾
  obtain ⟨_, he, _⟩ := H badEntry hentry hpre _ hrun
  cases he
```

`hrun` は、意味論（`BigStep`）の規則を組み合わせて「この実行は `readOutOfBounds` で終わる」ことを示しています。

| 規則 | 意味 |
| --- | --- |
| `seq_ok` | `c₁ ;; c₂` で、`c₁` が正常に終わり、続けて `c₂` を実行した |
| `seq_err` | `c₁ ;; c₂` で、`c₁` がフォルトしたので全体もフォルトした |
| `while_true_err` | ループ条件が真で、本体がフォルトした |
| `store_err_val` | 配列への書き込みで、書き込む値の計算（ここでは `a[0]` の読み出し）がフォルトした |

`Holds` は「フォルトを起こさない」ことを含むので、この実行があること自体が矛盾になります。
こうして **「この PR にはバグがある」ことが、反例付きの Lean の定理として確定** します。

第 1 回の四捨五入の PR は「計算結果が仕様と違う」バグでした。今回の off-by-one は「実行時にクラッシュする」バグで、
第 1 回の Lean の関数ではそもそも表せませんでした。LHL によって、**検出できるバグの種類が広がった** ことになります。

### ビルドして確かめる

```sh
cd lean-sample/lhl-demo
lake build   # 初回は LHL 本体のビルドに数分かかる
```

```
✔ [13/16] Built LhlDemo.TaxLoop (3.1s)
✔ [14/16] Built LhlDemo.TaxLoopBug (383ms)
✔ [15/16] Built LhlDemo
Build completed successfully (16 jobs).
```

第 1 回と同じく、証明が `sorry` や独自の公理でごまかしていないことも `#print axioms` で確かめられます。
どちらの定理も、Lean の標準の 3 つの公理だけに依存しています。

```
'LhlDemo.TaxLoop.program_holds' depends on axioms: [propext, Classical.choice, Quot.sound]
'LhlDemo.TaxLoopBug.buggy_not_holds' depends on axioms: [propext, Classical.choice, Quot.sound]
```

## code-proof: 一連の作業を AI エージェントに任せる

ここまで、次の作業を人の手で行いました。

1. 本番のコード（Go のループ）を LHL に写す
2. 仕様（事前条件・事後条件）を書く
3. 不変条件を考えて証明するか、反例を探して反証する

この作業をエージェントにやらせるのが **code-proof** です。
Meta のブログでは、エージェントが証明を提案し、Lean がそれを検査するという分担で説明されています。
**証明の正しさは Lean が確かめるので、エージェント（LLM）が間違えても、間違った証明が通ることはありません。**
AI にコードを書かせるときの「AI の出力を信用できるか」という問題に対して、「信用しなくても Lean が検査する」という方針をとっています。

Claude Code では次のようにインストールします。

```text
/plugin marketplace add facebookresearch/code-proof
/plugin install code-proof@code-proof
```

code-proof には目的別に 3 つの「レーン」があります。

| レーン | 目的 | やること | 対象言語 | 目安の時間 |
| --- | --- | --- | --- | --- |
| **breeze** | バグを見つける | 関数を LHL のモデルに写し、仕様を証明か反証する。反例は元のコードで再実行して確かめる | 任意 | 数分 |
| **flight** | 複数の関数やプロトコルにまたがるバグを見つける | コードを Lean の意味論に機械的に翻訳する。意味論は言語のコンパイラやインタプリタとの差分テストで確かめる | C、C++、Go、Java、Python、Rust、TypeScript など 15 言語 | 数日〜数週間 |
| **cert** | バグがないことを証明する | C のコードを CompCert の C 意味論に取り込み、未定義動作がないことと事後条件を証明する | C のみ | 数日〜数週間 |

今回の税込ループの例は、breeze レーンが自動で行う作業を手でやったものにあたります。
依頼は自然文で書きます（README の例）。

```text
Use the code-proof skill in breeze lane to check parse_header
in src/parser.c against its docstring.
```

breeze の結果は `.code-proof/breeze/<関数名>/` に出力されます。元のソースコードは書き換えません。

| ファイル | 内容 |
| --- | --- |
| `REPORT.md` | 結果の報告（バグが見つかったか、何を検査し、何を検査していないか） |
| `LEDGER.md` | コードを LHL に写すときに単純化したことの記録 |
| `Verify.lean` | 証明または反証 |
| `difftest/`、`replay.*` | 反例を元のコードで再実行するスクリプト |

README には、breeze のレポートの例として次のものが載っています（リトライ回数の関数が、上限より 1 回多く試行するバグ）。

```markdown
# retry_count — breeze lane: bug confirmed

`retry_count` makes one more attempt than `max_attempts` allows:
when `failures >= max_attempts`, it returns `max_attempts + 1`.
Example: `retry_count(1, 1)` returns `2` (docstring says at most 1).
- Lean: `retry_count_not_ok` passed `breeze_check.py` (no sorry,
  standard axioms only).
- Native check: 67/67 inputs agreed with Python; `replay.py` hit `2`.
- Not covered: termination.
```

「Lean で反証できた」「元のコード（Python）で再実行して同じ結果になった」「停止性は検査していない」が 1 枚にまとまっています。
この記事の off-by-one の反証を breeze にやらせると、同じ形のレポートが返ってくるイメージです。

## どんな使い方ができるか

code-proof のリポジトリの [`docs/proof-examples/`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples) には、実際のコードに適用した例が入っています。
これをもとに、使い方を目的別に整理します。依頼文はエージェントにそのまま渡せる形にしています。

### 1. PR や関数のバグをすばやく探す（breeze、数分）

境界条件を間違えやすい関数を、ドキュメントコメントやテストの意図と照らし合わせます。

```text
Use the code-proof skill in breeze lane to check apply_tax
in src/cart.go: every price in the cart is replaced by price * 110 / 100,
and no index goes out of bounds.
```

| 向いている関数 | 例 |
| --- | --- |
| ループの境界・添字の計算 | この記事の税込ループ、ページネーション、バッファのコピー |
| 回数や上限の判定 | README の `retry_count`、レートリミット、リトライ |
| 浮動小数点の境界 | [`imath-ieee-breeze`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/imath-ieee-breeze)（IEEE 浮動小数点のオーバーフロー） |

結果が「bug confirmed」なら、反例の入力がそのままテストケースになります。
「バグが見つからなかった」場合も、`LEDGER.md` の単純化の範囲でしか言えない点に注意します。

### 2. 複数の関数にまたがる性質を確かめる（flight、数日〜数週間）

データ構造やプロトコルのように、1 つの関数では完結しない性質を確かめます。README の例はリングバッファです。

```text
Use the code-proof skill in flight lane on src/ringbuf.cpp to
look for bugs in push/pop: out-of-bounds access and FIFO order.
```

| 向いている性質 | 例 |
| --- | --- |
| データを失わない・二重に処理しない | Meta の Project Z（範囲は削除前に新しい所有者へコピーされる） |
| 状態遷移の順序 | 「在庫を引き当ててから注文を確定する」「決済が成功してから発送する」 |
| データ構造の不変条件 | キューの FIFO 順、[`persistent-array-version-depth`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/persistent-array-version-depth)（永続配列の版） |

flight は途中で人に確認を求めます（検証する性質の承認、意味論の拡張など）。
エージェントに任せきりにするのではなく、**人とエージェントで数日かけて進める作業** と考えるのがよさそうです。

### 3. セキュリティ修正が本当に直っているか確かめる（cert または breeze）

脆弱性の修正版で性質を証明し、**脆弱な版で同じ性質が破れること（反証）** も示します。
「直った」ことと「直す前は本当に壊れていた」ことの両方が定理になるので、修正の妥当性を説明しやすくなります。

| 例 | 内容 |
| --- | --- |
| [`httpd-cve-2021-41773-42013-uri`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/httpd-cve-2021-41773-42013-uri) | Apache 2.4.51 のパス正規化。修正版で証明、2.4.49・2.4.50 で反証 |
| [`httpd-cve-2022-28615-glob`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/httpd-cve-2022-28615-glob) | Apache 2.4.54 のワイルドカード照合。2.4.53 で反証 |
| [`httpd-cve-2024-39884-40725-ctrust`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/httpd-cve-2024-39884-40725-ctrust) | Apache 2.4.62 のコンテンツタイプの扱いとハンドラ選択。2.4.60・2.4.61 で反証 |
| [`cve-2016-6516-double-fetch`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/cve-2016-6516-double-fetch) ほか Linux の 3 例 | 並行処理の競合。フォルトに至るスレッドの実行順を示し、修正版の安全性を証明 |

第 1 回の IDOR（認可漏れ）の例と同じく、**「1 件の漏れが致命的」な箇所** に絞って使うのが効果的です。

### 4. C のライブラリに未定義動作がないことを証明する（cert）

C のコードを CompCert の意味論に取り込み、**どんな呼び出し方をしても**（any client）未定義動作が起きず、仕様どおりに動くことを証明します。

```text
Use the code-proof skill in cert lane on src/decode.c to
prove no undefined behaviour in CompCert Csem for all valid inputs.
```

| 例 | 内容 |
| --- | --- |
| [`fastlz`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/fastlz) | 圧縮ライブラリ FastLZ 全体。圧縮・展開が参照仕様と一致し、未定義動作がない |
| [`calldag-heapsort`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/calldag-heapsort)、[`calldag-dijkstra`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/calldag-dijkstra)、[`calldag-karatsuba`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/calldag-karatsuba) | ヒープソート、ダイクストラ法、カラツバ乗算。安全性と関数としての正しさ |

Meta 社内では、性能が重要なコードを **正しさを保ったまま最適化する** のにも使っています。
最適化前後で同じ仕様を証明しておけば、大胆な書き換えでも安心してマージできます。

### 5. エージェントが書いたコードの品質ゲートにする（breeze → flight）

コーディングエージェントにコードを書かせ、別のエージェントに breeze で検査させます。
Meta の Project J では、この使い方で最初の 1 回に数百のバグが見つかっています（次の節で紹介します）。
第 1 回の「仕様を破る PR を CI で落とす」を、**AI が書いた PR に対して、AI が証明か反証を付ける** 形に広げたものと言えます。

### 6. 検証の道具そのもののバグを探す

[`semantics-bugs`](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/semantics-bugs) には、生成した言語の意味論や翻訳器で見つかったバグが 5 件、最小の再現プログラムと回帰テスト付きで入っています。
「意味論が本物の言語と違う」ことは検証の弱点なので、それを差分テストや変異テスト（muta-assist）で探し、直した記録を公開しています。

### 公開されている実例は何をしているのか

上で挙げた実例のうち、Apache・Linux・FastLZ の 3 つを、もう少し詳しく見てみます。
基本のパターンは、この記事の `TaxLoop`（証明）と `TaxLoopBug`（反証）と同じです。
**修正版では安全だと証明し、修正前の版では同じ仕様が破れることを反例付きで示します。**
これを、実在のソフトウェアの実在の脆弱性でやっています。

#### Apache HTTP Server（CVE-2021-41773 / 42013）：パストラバーサル

**どんな脆弱性か**

URL に `.%2e`（`%2e` は `.` をエンコードしたもの）を混ぜると、`..` の除去をすり抜けます。
その結果、エイリアスで公開しているディレクトリの外のファイルを読めてしまう脆弱性です。
2.4.49 で入り、2.4.50 の修正も不完全で、2.4.51 で直りました。

**何をしているか**（cert レーン、ProofCert）

- Apache の C コードのうち、パスの正規化、`%xx` のデコード、エイリアスとの照合を、CompCert の C 意味論に取り込んでいます
- **2.4.51 での証明**：範囲内の **どの入力でも**、結果のパスは「設定したディレクトリ + `.` も `..` も含まない続き」になる
- **2.4.49 と 2.4.50 での反証**：ディレクトリの外に出る **具体的な入力** について定理を立てています（例：`v49_chain_escapes_41773`）。その入力で C コードの意味論を Lean のカーネル上で実際に動かし、外に出ることを `decide +kernel` で確かめています。
  「この版はこの URL で本当に漏れる」ことが定理になっています

保証されるのは、Apache が組み立てる **パス文字列** についてだけです。シンボリックリンクなど、ファイルシステムがパスをどう解決するかは対象外です。

#### Linux（CVE-2016-6516）：ダブルフェッチ（並行処理の競合）

**どんな脆弱性か**

ファイルの重複排除を行う ioctl で、カーネルがユーザのメモリにある件数 `dest_count` を **2 回読んで** います。
1 回目の値でメモリを確保し、2 回目の値でループの回数を決めています。
2 回の読み出しの間に、攻撃者の別スレッドが値を書き換えるとどうなるか。
1 回目が 0、2 回目が 65535 なら、24 バイトの領域の先に約 2 MiB を書き込みます（ヒープオーバーフロー）。
修正は、`same->dest_count = count;` の 1 行で、ループの回数を 1 回目の値に戻すことです。

**何をしているか**（breeze レーン、並行処理版の LHL）

カーネルと攻撃者を、**2 つのスレッドが並行に動く** 小さなプログラムとしてモデル化しています。

```text
カーネル:  c1 := dc; allocN := c1; c2 := dc; n := c2（修正版は n := c1）;
           i := 0; while i < n do (if allocN <= i then fail else buf[i] := 0); i := i + 1
攻撃者:    while true do (havoc av; if 0 <= av <= 4 then dc := av)
```

- `Buggy.lean`：攻撃者が 2 回の読み出しの間に値を書き換える **具体的な実行順** を組み立て、範囲外の書き込み（`fail`）に至ることを示しています。続けて `¬ holds` を証明しています
- `Fixed.lean`：修正版は **どんな実行順でも、攻撃者がどう書き換えても** フォルトしないことを証明しています（`dedupeFixed_safe`）

単純化も明記されています。`u16` の件数を 0〜4 に縮め、バッファは 4 要素です。ただし、判定（バグかどうか）には影響しないと説明されています。
breeze の `LEDGER.md` に残る「単純化」の実例です。
全部で約 550 行と、3 つの中ではいちばん読みやすい例です。この記事の税込ループを読んだあとなら、構造がつかめると思います。

#### FastLZ：圧縮ライブラリ全体の証明

**何をしているか**（cert レーン、ProofCert）

脆弱性の再現ではなく、**小さな C ライブラリ全体について「バグがない」ことを証明する** 例です。

- **安全性**：どんな入力でも未定義動作（範囲外アクセスなど）が起きない
- **関数としての正しさ**：圧縮と展開が、Lean で書いた参照仕様と一致する

ファイルは、圧縮（`Comp*`）、展開（`Dec*`）、参照仕様（`Ref*`）、`memcpy` などの libc の扱い（`LibcCopy`、`HelpMemcpy`）に分かれています。

#### まとめ

| 例 | レーン | 何を証明 | 何を反証 | 規模 |
| --- | --- | --- | --- | --- |
| [Apache CVE-2021-41773/42013](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/httpd-cve-2021-41773-42013-uri) | cert | 2.4.51 でパスがディレクトリの外に出ない | 2.4.49・2.4.50 で外に出る入力 | Lean 75 ファイル |
| [Linux CVE-2016-6516](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/cve-2016-6516-double-fetch) | breeze（並行処理） | 修正版はどの実行順でもフォルトしない | 修正前は攻撃者の割り込みでオーバーフロー | 約 550 行 |
| [FastLZ](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples/fastlz) | cert | ライブラリ全体で未定義動作がなく、仕様どおり圧縮・展開する | なし | 大規模 |

「修正前は壊れていた」ことと「修正後は直った」ことの両方が定理になるので、修正が本当に効いているかを、テストより強く説明できます。

## Meta 社内ではどう使われているか

ブログでは、Meta 社内のプロジェクトに適用した事例が紹介されています。
プロジェクト名は伏せられていて（Project Z、Project J）、チームの人数や期間は書かれていませんが、**どんな流れで使ったか** は読み取れます。

### Project Z: C++ のインフラサービスを flight で検証する

| 項目 | 内容 |
| --- | --- |
| 対象 | 社内のインフラチームが持つ「コアサービス」。主に C++ |
| 規模 | C++ 約 6.2 万行の一部（slice）を、Lean 約 25.2 万行に変換（約 4 倍） |
| レーン | flight（LLM が C++ の意味論をその場で生成し、コンパイラの適合性テストで確かめる） |
| 確かめた性質 | 「どの範囲（range）も、削除される前に新しい所有者へコピーされている」。破られると **データが失われる** 性質 |
| 結果 | 深刻度の高いものを含む **多数のバグ** が見つかった。この性質を証明するまでに、範囲を扱うロジックの重大なバグを含む複数の修正が必要だった |

ブログは、得られた教訓として 2 つを挙げています。

- **モジュールの境界がはっきりしているほど、証明は自動で進む**。境界がないと、証明が行き詰まりやすい
- **検証の前提（どこまでをモデル化し、何を仮定したか）を人がレビューするのに時間がかかる**。前提はプロジェクトごとに違う

さらに、次の 2 つの追加の取り組みも紹介されています。

- 生成した意味論のバグを探すために、変異テスト（muta-assist）をかける
- C++ の関数ごとに、Lean のモデルと ARM64 の機械語との対応を確かめ、「特定の関数の埋め込みは正しい」という確信を高める

### Project J: エージェントが書いたコードを breeze で繰り返し検査する

| 項目 | 内容 |
| --- | --- |
| 対象 | 確立した形式意味論がない言語で書かれたプロジェクト。コードは **エージェントが、テストの目標に向けて改善を繰り返して書いている** |
| レーン | まず breeze（flight は 1 回ごとの所要時間が長すぎて、毎回の改善に追いつかないため） |
| 結果 | 最初の 1 回で **数百のバグ** が見つかった |
| 修正 | コーディングエージェントが直し、人がレビューした。**修正が新しいバグを生むことが頻繁にあった** |
| その後 | breeze でバグが見つからなくなった段階で、flight に切り替えた |

### そのほかの社内利用

- 会社が依存している **基盤ライブラリ** について LHL で定理を証明し、深刻なバグを見つけた
- ProofCert を、**性能が重要なコードを、正しさを保ったまま最適化する** ために使っている
- ほかのチームでも、独自に意味論を生成して使い始めている（特に CPU アーキテクチャの仕様）

### 社外のコード: Apache HTTP Server

社外のコードの例として、Apache HTTP Server のパストラバーサルの脆弱性（CVE-2021-41773、CVE-2021-42013）が紹介されています。
修正版の 2.4.51 について、「リクエストのパスがエイリアスに一致したとき、結果は設定されたディレクトリの後に `.` や `..` を含まないパスが続いたものになる」ことを証明しました。
code-proof のリポジトリの `docs/proof-examples/` には、同じ仕様が **脆弱な 2.4.49 と 2.4.50 では成り立たない** ことの反証も入っています。

ブログは、これは「Apache が組み立てるパス文字列についての保証で、ファイルシステムがシンボリックリンクなどをどう解決するかについての保証ではない」と断っています。

### 税込価格の例で、社内適用の流れをイメージする

ここまでの事例を、この記事の税込価格の例に当てはめてみます。
**以下は事例をもとにした想像の例です。** EC サイトの注文サービス（Go）で、カートの税込計算、在庫の引き当て、決済をまとめて扱っているとします。

```mermaid
flowchart TD
    A["1. 重要な性質を決める（人）<br/>例: 全商品に税込計算が漏れなく適用される<br/>例: 在庫は引き当ててから注文確定する"] --> B
    B["2. breeze で関数ごとにすばやく検査（エージェント、数分）<br/>税込ループを LHL に写し、証明か反証"] --> C{"反例が出た？"}
    C -- "出た" --> D["3. 反例を本番の Go コードで再実行<br/>空のカートで a[0] が範囲外 → 本物のバグ"]
    D --> E["4. コーディングエージェントが修正<br/>人がレビュー"]
    E --> B
    C -- "出なくなった" --> F["5. flight に切り替え（数日〜数週間）<br/>Go の意味論で、複数の関数にまたがる性質を証明"]
    F --> G["6. 検証の前提を人がレビュー<br/>TRUST.md: どこまでモデル化したか"]
```

それぞれの段階を、事例と対応させると次のようになります。

| 段階 | 税込価格の例でやること | 対応する社内事例 |
| --- | --- | --- |
| 1. 性質を決める | 「全商品に税込計算が適用され、範囲外アクセスがない」「在庫を引き当ててから注文を確定する」 | Project Z の「削除前に新しい所有者へコピーする」 |
| 2. breeze で検査 | この記事で手でやった、ループを LHL に写して証明・反証する作業を、エージェントが関数ごとに行う | Project J の最初の検査 |
| 3. 反例を再実行 | `n = 0`（空のカート）で本番の Go コードを動かし、本当にパニックするか確かめる | breeze の `replay` |
| 4. 修正とレビュー | `<=` を `<` に直す。**修正が別のバグを生んでいないか、もう一度 breeze にかける** | Project J の「修正が新しいバグを生む」 |
| 5. flight に切り替え | 税込計算・在庫・決済の関数をまたいで、「決済に渡る金額は、カートの税込合計に等しい」のような性質を証明する | Project Z |
| 6. 前提のレビュー | 「Go の `/` を Lean の `Int` の `/` としてモデル化した（価格は負にならない前提）」のような前提を確認する | Project Z の「前提のレビューに時間がかかる」 |

事例から分かるのは、**一度証明して終わりではなく、開発のループの中に組み込んで使っている** ことです。
特に Project J は、エージェントがコードを書き、別のエージェントが breeze で検査し、人がレビューするという、
**AI がコードを書く開発の品質ゲートとして Lean を使っている** 例になっています。

また、Project Z の「モジュールの境界がはっきりしているほど証明が自動で進む」という教訓は、検証しやすい設計がそのまま良い設計でもある、ということを示しています。
第 1 回で、仕様・実装・証明をファイルとオーナーで分けたのも同じ考え方です。

## ソフトウェア開発のどこが強化されるのか

第 1 回では、Lean を導入する目的を「仕様違反の検出」だけでなく「**レビュー観点を減らし、人間の責務をはっきりさせる**」こととして整理しました。
Meta の取り組みは、この考え方を本番のコードに広げるものだと言えます。開発の場面ごとに見てみます。

| 場面 | これまで | LHL / code-proof で |
| --- | --- | --- |
| PR のレビュー | ループの境界条件（`<` か `<=` か）や添字の範囲を、人が目で追う | エージェントが証明するか、反例を出す。反例は本番コードで再実行して確かめられる |
| テスト | 用意した入力でしか確かめられない。空の配列のような境界の入力は漏れやすい | 「どの入力でも」を証明する。反証なら、`n = 0` のような境界の反例を自動で見つける |
| AI が書いたコード | 人がすべて読んで確かめる | 仕様を満たすことを Lean が検査する。人は仕様を確かめる |
| C などの低レベルなコード | 未定義動作はサニタイザやファジングで探す（見つからなければ分からない） | cert レーンで「未定義動作がない」ことを証明する |

Meta のブログでは、Apache HTTP Server のパストラバーサルの脆弱性（CVE-2021-41773、CVE-2021-42013）を題材に、
修正後のパス正規化が `.` や `..` を残さないことを証明した例が紹介されています。
第 1 回の IDOR の例と同じく、**「1 件の漏れが致命的」なセキュリティの領域** で効果が大きい使い方です。

### Lean・CI・人間の責務

| 誰が | 何を確かめるか |
| --- | --- |
| **Lean** | プログラムが仕様を満たすこと（`Holds`）。範囲外アクセスやゼロ除算がないこと。反例が本当に反例であること（`¬ Holds`） |
| **CI** | `sorry` や独自の `axiom` で証明をごまかしていないこと（第 1 回の公理の監査と同じ）。breeze なら反例の再実行、flight なら差分テストが通ること |
| **人間** | 仕様（事前条件・事後条件）が意図どおりか。コードを Lean に写すときの単純化（`LEDGER.md`）や検証の前提（flight の `TRUST.md`、cert の `C_MODIFICATIONS.md`）が許容できるか。保証の外側（停止性、並行性など）をどう扱うか |

今回の例で、人間が見るべきなのは次の点です。

- 事後条件の「元の価格 `* 110 / 100`」が税込計算の意図どおりか（切り捨てでよいか。これは第 1 回の `TaxSpec` で確かめた部分）
- 事前条件 `0 ≤ n ∧ 配列の長さ = n` が、呼び出し側で本当に守られているか
- Go の `/` と LHL の `/` が同じ意味か。Go の整数除算は 0 方向への切り捨て、Lean の `Int` の `/` は負の数では切り捨ての方向が違います。価格が負にならないなら問題ありませんが、返金などで負の値を扱うならモデル化を見直す必要があります

最後の点は、まさに breeze の `LEDGER.md` に残るべき「単純化」の例です。
**証明が通っても、モデルと元のコードの差は人間が確認する必要があります。**

## 何が保証されて、何が保証されないか

code-proof の README は、レポートでは **使ったレーン、定理の範囲、検査していないこと** を必ず書き、
範囲を書かずに「検証済み」と言わないよう求めています。レーンごとの保証は次のとおりです。

| レーン | 保証されること | 保証されないこと |
| --- | --- | --- |
| breeze | 反例を元のコードで再実行できたなら、本物のバグ | 証明は、LHL へのモデル化が元のコードと一致する範囲でしか成り立たない |
| flight | 同上（意味論はコンパイラとの差分テストで確かめている） | 意味論はプログラムが使う機能の分だけ生成される。テストしていない部分は保証の外 |
| cert | CompCert の C 意味論の上で、未定義動作がないことと、書いた仕様 | 符号付き整数のオーバーフロー（意味論上は折り返す）、停止性、スタックオーバーフロー、並行性、コンパイラのバイナリ |

ブログ自身も、これは研究段階の成果で、すぐに使える完成品ではないと述べています。
また、検証にかかるコストも小さくありません。ブログでは、クイックソートの証明に 100 万トークン以上を使った例が挙げられています。
まずは第 1 回と同じく、**小さく重要な関数（境界条件を間違えやすいループ、認可やパスの検査）から** 試すのが現実的です。

## まとめ

- Meta の取り組みは、**Lean による検証を「Lean で書いたコード」から「普通のコード」に広げ、証明を書く作業を AI エージェントに任せる** もの
- LHL は、命令型の小さな言語と Hoare 論理を Lean 4 に載せたもの。`Holds` は「フォルトなし、かつ停止したら事後条件が成り立つ」を意味する
- 第 1 回の税込価格の計算をループにした例では、**ループ不変条件を 1 つ考えるだけで**、残りは `hoare_vcg` と `hoare_arith` が証明した
- off-by-one のバグは、**反例（空のカート）付きの `¬ Holds` として確定** できる。第 1 回の Lean の関数では表せなかった、実行時エラーのバグも検出できるようになった
- code-proof は、この作業をエージェントにやらせる Agent Skill。エージェントが間違えても Lean が検査するので、間違った証明は通らない
- Meta 社内では、C++ のインフラサービス（約 6.2 万行）を flight で検証してデータ消失につながるバグを見つけたり、エージェントが書いたコードを breeze で繰り返し検査して数百のバグを見つけたりしている。**開発のループの中に検証を組み込んで使っている**
- 人間の責務は、第 1 回と同じく **仕様の正しさと、検証の外側（モデルと本番コードの差など）** に絞られる

## 参考

- [Code proof for everybody（Meta AI Research ブログ）](https://research.meta.ai/blog/code-proof-for-everybody)
- [facebookresearch/leanified-hoare-logic](https://github.com/facebookresearch/leanified-hoare-logic)
- [facebookresearch/code-proof](https://github.com/facebookresearch/code-proof)
- [facebookresearch/proofcert](https://github.com/facebookresearch/proofcert)
- [code-proof の証明例（docs/proof-examples）](https://github.com/facebookresearch/code-proof/tree/main/docs/proof-examples)
- [この記事のサンプルコード（lean-sample/lhl-demo）](https://github.com/kokeshiM0chi/lean-sample/tree/main/lhl-demo)
- C. A. R. Hoare, [An axiomatic basis for computer programming](https://doi.org/10.1145/363235.363259), 1969
- [Lean で仕様違反を検出する #1 仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)
