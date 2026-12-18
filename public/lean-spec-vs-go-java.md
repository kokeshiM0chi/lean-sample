---
title: Lean で仕様違反を検出する おまけ2 なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか
tags:
  - Go
  - Java
  - Rust
  - lean4
  - 形式検証
private: false
updated_at: '2026-12-15T10:58:30+09:00'
id: da035a2c4d20816e71bc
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
- **おまけ2：なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか（この記事）**
- [おまけ3：プロパティベーステストと形式検証は何が違うのか](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- [関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す](https://qiita.com/kokeshiM0chi/items/b2e9166124c9a71bd7c5)
:::

## はじめに

連載では「仕様を Lean で書き、実装がそれを満たすことを証明する」と繰り返してきました。
すると、次のような疑問が出てきます。

- 仕様を **コード** で書くなら、Go や Java で書いてもいいのでは？
- Go のテストや Java のアサーションも「仕様をコードで書いたもの」では？
- Rust は型が強く、`null` もなく、コンパイラが厳しい。Rust なら仕様書になるのでは？
- Lean も関数を書いて実行できるプログラミング言語なのに、何が違うのか？

この記事では、連載第1回の **税込価格の計算** と **API の認可** を例に、
「Lean が仕様書代わりになる」とはどういうことか、Go・Java・Rust のようなサーバサイドの言語と何が違うのかを整理します。

## 結論

| | Go / Java | Rust | Lean |
| --- | --- | --- | --- |
| 書いたコードが表すもの | **手順**（どう計算するか） | **手順** | 手順に加えて **命題**（何が成り立つべきか） |
| 「すべての入力について」 | 書けない。テストで **いくつかの入力** を試す | 書けない（同左） | `∀ p, ...` と書ける |
| 「どうやるか」を書かずに「何を満たすか」 | 書けない。検査用の関数は、結局 **もう一つの実装** になる | 書けない（同左） | 書ける（「並んでいて、並べ替えになっている」など） |
| 言葉の意味 | 整数のオーバーフロー、`nil`/`null`、例外、無限ループ、副作用が混ざる | `null` はなく、失敗は `Option`/`Result` で型に出る。ただしオーバーフロー、`panic`、無限ループ、副作用は残る | `Nat` は数学の自然数、関数は必ず停止し、副作用は型に現れる |
| 守られているかを確かめるもの | コンパイラは **型** だけ。中身はテストとレビュー | コンパイラは **型と所有権**（メモリ安全）まで。業務の性質はテストとレビュー | **Lean のカーネル** が、証明をすべての入力について検査する |

仕様書に求められるのは、**「実装と独立に」「すべての場合について」「曖昧さなく」書けて、「守られているかを機械が確かめられる」** ことです。
Go・Java・Rust は「動くものを作る」ための言語なので、この 4 つを満たすようには作られていません。
Rust は型で表せることが多く、Lean に一番近いのですが、それでも 4 つのうち満たせるのは「曖昧さを減らす」の一部です。
Lean は、プログラミング言語であると同時に **命題と証明を書くための言語** でもあるので、この 4 つを満たせます。

以下、順に見ていきます。

## 違い1：「すべての入力について」を書けるか

第1回の税込価格の仕様の一部を、Go で書くことを考えます。
「税込価格は税抜価格を下回らない」という条件です。

素直に書くと、テストになります。

```go
func TestNotLess(t *testing.T) {
	for _, p := range []int{0, 1, 98, 100, 12345} {
		if TaxIncluded(p) < p {
			t.Errorf("TaxIncluded(%d) = %d < %d", p, TaxIncluded(p), p)
		}
	}
}
```

これは「この 5 つの値では成り立つ」ことしか確かめていません。
では「すべての `p` について」を Go の関数で書けるでしょうか。

```go
// 「f はすべての p について p <= f(p) を満たす」を返したい
func NotLess(f func(int) int) bool {
	for p := 0; ; p++ { // 終わらない
		if f(p) < p {
			return false
		}
	}
}
```

Go の関数は **最後まで計算して `bool` を返すもの** なので、無限にある入力すべてを調べる関数は終わりません。
Java でも Rust でも同じです。型がどれだけ強くても、関数の戻り値の `bool` は「計算した結果」でしかありません。
プロパティベーステスト（Go の `testing/quick`、Java の jqwik、Rust の proptest など）で入力をランダムに増やせますが、それでも **有限個のサンプル** です。

Lean では、同じ条件をそのまま書けます。

```lean
def taxIncluded (price : Nat) : Nat := price * 110 / 100

-- 仕様: すべての p について p ≤ f p
def NotLess (f : Nat → Nat) : Prop := ∀ p, p ≤ f p

-- 証明: taxIncluded はこの仕様を満たす
theorem notLess_tax : NotLess taxIncluded := by
  intro p; unfold taxIncluded; omega
```

ポイントは、`NotLess` の型が `Bool` ではなく **`Prop`（命題）** であることです。
命題は「計算して真偽を出すもの」ではなく、「成り立つかどうかを述べるもの」です。
実際、`NotLess` を計算しようとすると、Lean は「すべての `p` を調べる方法がない」と拒否します。

```lean
#eval NotLess taxIncluded
-- error: failed to synthesize
--   Decidable (NotLess taxIncluded)
```

計算できない代わりに、`theorem` で **証明** を与えます。
証明が通れば、それは 5 個や 1 万個の入力ではなく、**すべての自然数 `p`** について成り立つことを意味します。

:::note info
**Go・Java・Rust の型と、Lean の型の違い**

Go・Java・Rust の型（`int`、`String`、`Document`、`Option<Document>`）は、**データの形** を表します。
Rust の型はとくに表現力が高く、「値がないかもしれない」「失敗するかもしれない」「この参照は書き換えられない」まで表せますが、
それでも「値がどんな形をしているか」の範囲です。
Lean では、それに加えて **「`∀ p, p ≤ f p`」のような主張そのもの** を型として書けます。
その型を持つ値が「証明」で、型検査が通ることが「証明が正しい」ことになります。
仕様を型として書けるので、仕様を守っているかの確認が、コンパイル（`lake build`）に組み込まれます。
:::

## 違い2：「どうやるか」を書かずに「何を満たすか」を書けるか

仕様書は「何を満たすべきか」を書くもので、「どう実装するか」は書きません。
ソートの仕様を例にします。

Go でソートの検査を書くと、よくあるのは次の形です。

```go
func TestSort(t *testing.T) {
	in := []int{3, 1, 2}
	want := append([]int(nil), in...)
	sort.Ints(want)              // 「正解」を別の実装で作る
	if got := MySort(in); !slices.Equal(got, want) {
		t.Errorf("got %v, want %v", got, want)
	}
}
```

「正解」は `sort.Ints` という **別の実装** で作っています。
検査用のコードを自前で書けば、それも **もう一つの実装** です。
仕様を実行できるコードで書く限り、「どう計算するか」を書かずには済みません。
そして、実装と同じ考え方で書いた検査用のコードは、**同じバグを持ちやすく** なります。

Lean では、手順を一切書かずに仕様を書けます。

```lean
-- ソートの仕様: 結果は昇順に並んでいて、かつ入力の並べ替えになっている
def SortSpec (sort : List Nat → List Nat) : Prop :=
  ∀ xs, (sort xs).Pairwise (· ≤ ·) ∧ (sort xs).Perm xs
```

ここには、クイックソートもマージソートも出てきません。
「昇順に並んでいる」「要素が増えも減りもしていない」という **性質** だけです。
どのアルゴリズムで実装しても、この仕様に対して証明できれば合格です。

第1回の認可の仕様も同じ形をしていました。

```lean
/-- 機密性: レスポンスに含まれるドキュメントはすべて、リクエストしたユーザのもの -/
def Confidentiality (handle : Handler) : Prop :=
  ∀ db u req, ∀ d ∈ (handle db u req).1.exposed, d.owner = u.id
```

この仕様は、ハンドラの中で **どう** 所有者を確かめるか（ミドルウェアか、SQL の `WHERE` か、`if` か）には触れません。
「**どの DB、どのユーザ、どのリクエストでも**、返ってくるのは自分のドキュメントだけ」という結果だけを述べます。
`∀ req` なので、後から PR で追加されたエンドポイントも、仕様を変えずに自動的に検査の対象になります。

Go・Java・Rust で同じことをしようとすると、各ハンドラに所有者チェックを書き、
エンドポイントごとにテストを書くことになります。
新しいエンドポイントのテストを書き忘れれば、そのエンドポイントは検査されません。

## 違い3：書いた言葉の意味がぶれないか

仕様書の言葉は、読む人によって意味が変わってはいけません。
ところが、Go・Java・Rust のコードには、**機械の都合** が意味に入り込みます。

### 整数のオーバーフロー

税込価格を Java の `int` で書きます。

```java
static int taxIncluded(int price) { return price * 110 / 100; }
```

```
taxIncluded(19522578) → 21474835
taxIncluded(19522579) → -21474836   // 約 1,952 万円の商品の税込価格が負になる
```

`price * 110` が `int` の上限（約 21 億）を超えて、負の値になります。
Go でも、`int32` なら同じ結果になります（Go の `int` は 64 ビットなので桁は大きくなりますが、上限があることは同じです）。

Rust の `i32` で書くと、**ビルドの設定によって結果が変わります**。

```rust
fn tax_included(price: i32) -> i32 { price * 110 / 100 }
```

```
デバッグビルド  : thread 'main' panicked at 'attempt to multiply with overflow'
リリースビルド  : -21474836
```

Rust はデバッグビルドではオーバーフローを検出して `panic` しますが、リリースビルド（`cargo build --release`）の既定ではこの検査が無効になり、Java と同じく負の値になります。
`checked_mul` を使えば、あふれたときに `None` を返すようにでき、失敗を型（`Option<i32>`）で表せます。

```rust
fn tax_checked(price: i32) -> Option<i32> { price.checked_mul(110).map(|x| x / 100) }
// tax_checked(19522579) → None
```

ここが Rust の良いところで、「あふれるかもしれない」ことを **型で明示する手段** があります。
ただし、`None` になることが分かるだけで、「税込価格は 1.1 倍を超えない」という性質がすべての入力で成り立つことは、やはり書けません。

これを Java の仕様として「`taxIncluded(p) >= p`」と書いても、その `>=` や `*` は **同じ `int` の意味** です（Rust の `i32` でも同じです）。
仕様のほうも同じオーバーフローを抱えるので、仕様書として「1.1 倍」の意味を正しく伝えられません。

Lean の `Nat` は数学の自然数なので、上限がありません。

```lean
#eval taxIncluded 19522579  -- 21474836
```

逆に、実装が 32 ビット整数で動くことを仕様に含めたいなら、Lean では `UInt32` を使ったり、
「`p` が上限以下なら」という条件を仕様に書いたりして、**その前提を明示する** ことになります。
「暗黙のうちに機械の都合が混ざる」ことがないのが、仕様書として大事な点です。

### 無限ループ

Go・Java・Rust の関数は、終わらないことがあります（Rust にも `loop {}` があります）。
仕様を検査する関数が終わらなければ、その仕様は「成り立つ」とも「成り立たない」とも言えません。

Lean の関数は、原則として **必ず停止することが検査されます**。

```lean
def loop (n : Nat) : Nat := loop (n + 1)
-- error: fail to show termination for
--   loop
```

（停止しない可能性のある関数を書くための `partial def` もありますが、そうした関数の中身は証明では使えないように区別されます。）

### nil、例外、副作用

Go の関数は `nil` を返したり `panic` したりでき、Java の関数は `null` を返したり例外を投げたりできます。
また、グローバル変数を書き換えたり、DB や外部 API にアクセスしたりもできます。
しかも、それは **関数のシグネチャを見ても分かりません**。

Rust はこの点でかなり進んでいます。

- `null` がなく、値がないかもしれないなら `Option<T>`
- 失敗するかもしれないなら `Result<T, E>`
- 書き換えるなら `&mut`、共有するだけなら `&` と、**変更の有無が型に出る**

ただし、Rust でも次のことは型に現れません。

- `panic!`（`unwrap()` や配列の範囲外アクセスなど）は、`Result` を返さない関数からも起こる
- ファイル、ネットワーク、標準出力への入出力は、どの関数からでもできる（`fn f(x: i32) -> i32` の中で DB にアクセスしてもよい）
- `unsafe` ブロックの中では、コンパイラの保証の一部が外れる

Lean では、これらが型に現れます。

- 値がないかもしれないなら `Option Document`（第1回の `findDoc`）
- 失敗するかもしれないなら `Except ApiError Document` などの型
- 外の世界とやり取りするなら `IO`

第1回の API の実装は `handle : DB → User → Request → Response × DB` という型でした。
この型から、**DB を受け取って、レスポンスと新しい DB を返す以外のことはしない** と分かります。
だから「他人のドキュメントは DB に残る」という仕様を、この型の上で述べられます。

### 場合分けの漏れ

第1回では、レスポンスに含まれるドキュメントを取り出す関数を、ワイルドカード `_` を使わずに書きました。
`Response` に新しい種類が増えたら、場合分けの漏れとしてコンパイルエラーになり、仕様の見直しを強制するためです。

```lean
def Response.exposed : Response → List Document
  | .doc d => [d]
  | .docs ds => ds
  | .ok => []
  | .error _ => []
```

これは、Rust が Lean と同じようにできることです。Rust の `match` も、漏れがあればコンパイルエラーになります。

```
error[E0004]: non-exhaustive patterns: `&Response::Error` not covered
```

Java も 21 以降は `sealed` なインターフェースと `switch` のパターンマッチで同じ検査ができます。
Go には列挙型や直和型がないので、言語としてはこの検査ができません（linter で補います）。

このように、**型で表せることの多さ** は Go < Java < Rust < Lean の順に増えていきます。
ただし、Rust までは「データの形」を表すところで止まり、「すべての入力についてこの性質が成り立つ」は表せません。
その一段を越えられるかどうかが、仕様書になるかどうかの分かれ目です。

## 違い4：守られているかを誰が確かめるか

Go や Java のコンパイラが確かめるのは、**型が合っているか** までです。
Rust のコンパイラ（借用チェッカー）はさらに、**safe なコードではメモリ安全とデータ競合がないこと** まで確かめます。
これは強い保証ですが、「メモリを壊さない」ことであって、「税込価格が 1.1 倍を超えない」「他人のドキュメントを返さない」という **業務の性質** ではありません。
業務の性質が守られているかは、どの言語でもテストとレビューに任されます。

Lean では、仕様を満たさない実装は **証明が通らずビルドが失敗します**。
たとえば、切り捨てのはずが切り上げになっている実装は、次のように落ちます。

```lean
def bad (price : Nat) : Nat := (price * 110 + 99) / 100  -- 切り上げ

theorem bad_upper : ∀ p, bad p * 100 ≤ p * 110 := by
  intro p; unfold bad; omega
-- error: omega could not prove the goal:
-- a possible counterexample may satisfy the constraints ...
```

確かめているのは Lean の **カーネル** と呼ばれる小さな検査器で、検査は **すべての入力について** 行われます。
テストのように「たまたま試さなかった入力」は残りません。

連載で、仕様のファイル（`Spec.lean`）を CODEOWNERS で守り、実装の PR は `lake build` で検査する構成にしたのは、この性質を使うためでした。
仕様が「読むだけの文書」ではなく、**ビルドのたびに機械が照合する文書** になります。

## Go・Java・Rust にも仕様を書く方法はある

公平のために、Go・Java・Rust で仕様を扱う方法も挙げておきます。

| 方法 | できること | 限界 |
| --- | --- | --- |
| ユニットテスト | 具体例の確認 | 試した入力についてだけ |
| プロパティベーステスト（`testing/quick`、jqwik、proptest） | 性質を書き、ランダムな入力で試す | 有限個のサンプル。反例が見つからなくても成り立つとは言えない |
| アサーション、Bean Validation、`debug_assert!` | 実行時に条件を確認 | 実行した経路についてだけ。本番で初めて気づくこともある |
| Kani（Rust） | 性質を書き、モデル検査で網羅的に調べる | ループの回数や入力の大きさに上限（bound）を置いた範囲で網羅する |
| JML + OpenJML / KeY（Java）、Gobra（Go）、Verus / Prusti / Creusot（Rust） | 注釈やマクロで事前条件・事後条件を書き、静的に検証する | 元の言語とは **別の仕様記述の仕組み**（`requires` / `ensures`、仕様専用の関数など）を、コードに重ねて書く |
| Aeneas、Anneal（Rust） | Rust のプログラムを **Lean に持ち込んで**、Lean で仕様と証明を書く | 仕様と証明は Lean で書く。変換や意味論を信頼する部分が残る（[おまけ1](https://qiita.com/kokeshiM0chi/items/97f95189112358bda070)） |

後ろの 3 行は、形式検証のツールです。これらを使えば、Java・Go・Rust のコードを証明の対象にもできます。
ただし、どれも **元の言語の構文だけでは仕様を書けないので、仕様のための仕組みを別に足している** か、**仕様を Lean のような証明系の言語で書いている** 点に注意してください。
とくに Rust は、検証ツールが一番充実している言語ですが、その一部（Aeneas、Anneal）は Lean に変換して検証します。
これが、「Go・Java・Rust のコードは仕様記述に向かない」ことの裏付けにもなっています。

Lean は、実装、仕様、証明を **同じ言語で** 書け、それを同じ検査器が確かめます。
これが、Lean を「仕様書代わり」に使える理由です。

## 役割分担：Lean で仕様を、Go・Java・Rust で実行を

これは「サーバを Lean で書こう」という話ではありません。
サーバサイドの実装は、ライブラリ、運用、性能、採用の面で、Go・Java・Rust のほうが向いています。
連載の構成では、それぞれが得意なことを担当しています。

| 担当 | 役割 |
| --- | --- |
| Lean | 仕様を命題として書く。実装（または実装から変換したモデル）が、すべての入力で仕様を満たすかを判定する |
| Go / Java / Rust | 本番で動くコード。ライブラリや運用の資産を使う。Rust なら、`null`・メモリ安全・場合分けの漏れまでコンパイラが確かめる |
| CI | 証明が `sorry` や独自の公理に頼っていないか、Lean のモデルと本番の実装がずれていないかを確かめる |
| 人間 | 仕様そのものが正しいか、仕様を変えるべきか、仕様の外にある機能や検証の外側（変換器、実行環境）を確認する |

## 注意点・限界

- **仕様が間違っていれば、証明は間違った仕様について成功します**。Lean が保証するのは「実装が書いた仕様を満たす」ことで、「仕様が業務的に正しい」ことではありません。仕様のレビューは人間の責務として残ります
- **Lean のモデルと、本番の Go / Java / Rust のコードは別物です**。Lean で `Nat` を使って証明しても、本番が `int32` や `i32` で動けば、上のオーバーフローは本番で起こります。モデルと実装の差は、[おまけ1](https://qiita.com/kokeshiM0chi/items/97f95189112358bda070)で扱った「変換や対応づけを信頼している」部分です
- **仕様を Lean で書くには学習が必要です**。ただし、仕様を **読む** だけなら、`∀`（すべての）、`∃`（ある）、`→`（ならば）、`∧`（かつ）が分かれば、多くの場合は読めます

## まとめ

- 仕様書に必要なのは、**実装と独立に、すべての場合について、曖昧さなく書けて、守られているかを機械が確かめられる** こと
- Go・Java・Rust のコードは **手順** を表すので、「すべての入力について」を書けず、仕様を書こうとすると **もう一つの実装** になる。オーバーフロー、`nil`、例外、`panic`、無限ループ、副作用も意味に混ざる
- Rust は `Option`/`Result`、所有権、網羅的な `match` で、Go や Java より多くのことを型で表せ、Lean に一番近い。それでも型が表すのは **データの形とメモリ安全** までで、業務の性質は表せない
- Lean では、仕様を **命題（`Prop`）** として書け、`∀` を使ってすべての入力について述べられる。`Nat` は数学の自然数で、関数は停止し、副作用は型に現れる
- 仕様を満たさない実装は、Lean のカーネルがすべての入力について検査し、**ビルドが失敗する**。仕様が「ビルドのたびに機械が照合する文書」になる
- Go・Java・Rust にも形式検証のツールはあるが、仕様のための **別の仕組み** を足すか、Lean に持ち込んで検証している。Lean は実装、仕様、証明を同じ言語で書ける
- だから役割分担は、**仕様と判定は Lean、本番の実行は Go・Java・Rust、仕様の正しさは人間**

## 参考文献

- [Theorem Proving in Lean 4](https://lean-lang.org/theorem_proving_in_lean4/)（命題と型、証明について）
- [Functional Programming in Lean](https://lean-lang.org/functional_programming_in_lean/)（プログラミング言語としての Lean）
- [Gobra](https://www.pm.inf.ethz.ch/research/gobra.html)（Go の検証ツール）、[OpenJML](https://www.openjml.org/)、[KeY](https://www.key-project.org/)（Java の検証ツール）
- [Kani](https://github.com/model-checking/kani)、[Verus](https://github.com/verus-lang/verus)、[Prusti](https://github.com/viperproject/prusti-dev)、[Creusot](https://github.com/creusot-rs/creusot)、[Aeneas](https://github.com/AeneasVerif/aeneas)、[Anneal](https://github.com/google/anneal)（Rust の検証ツール）
- [The Rust Programming Language: Integer Overflow](https://doc.rust-lang.org/book/ch03-02-data-types.html#integer-overflow)（デバッグとリリースでのオーバーフローの扱い）
- [Lean で仕様違反を検出する #1 仕様を破る PR を Lean 4 で落とす](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)
