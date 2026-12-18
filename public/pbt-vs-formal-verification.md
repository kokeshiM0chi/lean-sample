---
title: Lean で仕様違反を検出する おまけ3 プロパティベーステストと形式検証は何が違うのか ― 同じ税込価格の仕様で比べる
tags:
  - Go
  - lean4
  - 形式検証
  - プロパティベーステスト
  - テスト
private: false
updated_at: '2026-12-15T17:55:35+09:00'
id: cd740986124ab15e0842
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
- **おまけ3：プロパティベーステストと形式検証は何が違うのか（この記事）**
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- [関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す](https://qiita.com/kokeshiM0chi/items/b2e9166124c9a71bd7c5)
:::

## はじめに

Go Advent Calendar 2026 の 15 日目に、ymotongpoo さんの
[AIと証明の時代にこそGoでプロパティベーステストを書こう](https://ymotongpoo.hatenablog.com/entry/2026/12/15/090000)
という記事が公開されました。
AI がコードも証明も書く時代に、**プロパティベーステスト（PBT）** を安く実用的な検査として使おう、という内容です。

この連載では、仕様を Lean の定理として書き、**すべての入力で** 仕様を満たすことを証明してきました。
一方、PBT も「すべての入力で成り立つはずの性質（プロパティ）」を書きます。
では、2 つは何が違うのでしょうか。

この記事では、連載第 1 回の **税込価格の計算** を題材に、同じ仕様を Lean の定理と Go の PBT の両方で書き、
それぞれが **何を見つけ、何を見逃すか** を実際に動かして比べます。

先に結論を書いておきます。

- PBT と形式検証は、**同じ「プロパティ（仕様）」を書く** ところまでは同じ
- 違うのは、**誰がそれを確かめるか** と **何について確かめるか**
  - PBT: ランダムな入力で **本番のコード** を実行して確かめる。見つからなかったバグがないとは言えない
  - 形式検証: **モデル** について、すべての入力で成り立つことを証明する。モデルと本番のコードの差は保証の外
- だから **競合ではなく補完関係** にある。実際、今回の例でも Lean の証明が見逃すバグを PBT が見つけた

サンプルコードは [lean-sample/pbt-demo](https://github.com/kokeshiM0chi/lean-sample/tree/main/pbt-demo) にあります。

## プロパティベーステストとは

普通のテスト（例示テスト）は、入力と期待値の組を人が選んで書きます。

```go
func TestTaxIncluded(t *testing.T) {
	if got := TaxIncluded(100); got != 110 {
		t.Errorf("TaxIncluded(100) = %d, want 110", got)
	}
}
```

PBT では、入力は書きません。代わりに **どんな入力でも成り立つはずの性質** を書き、入力はライブラリが生成します。

```go
rapid.Check(t, func(t *rapid.T) {
	p := rapid.IntRange(0, 100_000_000).Draw(t, "price") // 入力はライブラリが生成
	f := TaxIncluded(p)
	if !(f*100 <= p*110) {                                // 性質: 1.1 倍を超えない
		t.Fatalf("f(%d) = %d は 1.1 倍を超える", p, f)
	}
})
```

ライブラリはランダムな入力を（既定では 100 回）生成して性質を確かめます。
性質が破れる入力が見つかると、それを **できるだけ小さな反例に縮めて**（シュリンク）報告します。

この記事では Go の PBT ライブラリ [rapid](https://github.com/flyingmutant/rapid) を使います。
ymotongpoo さんの記事では、ご自身で作られた [pbt](https://github.com/ymotongpoo/pbt) も紹介されています。

### テストの種類の整理

ymotongpoo さんの記事に、テストの手法を「入力を誰が選ぶか」「正しさを何で判断するか」で整理した表があります。
連載のテーマに関係する 3 つを抜き出すと、次のようになります（表現は少し変えています）。

| 手法 | 入力を選ぶのは | 正しさの判断 | 成功したときに言えること |
| --- | --- | --- | --- |
| 例示テスト | テストを書く人 | 書いた期待値 | 選んだ入力では正しい |
| プロパティベーステスト | 生成器 | プロパティ | 生成した入力ではプロパティが成り立つ |
| 形式検証（Lean など） | なし（すべての入力を扱う） | 仕様を述べた定理 | **モデルの** すべての入力で仕様が成り立つ |

形式検証の行の「モデルの」が、この記事の中心になります。

## 同じ仕様を 2 つの方法で書く

第 1 回では、税込価格の仕様を Lean でこう書きました（抜粋）。

```lean:SpecDemo/Tax/Spec.lean
structure TaxSpec (f : Nat → Nat) : Prop where
  /-- 税込価格は税抜価格を下回らない -/
  not_less : ∀ p, p ≤ f p
  /-- 税込価格は 1.1 倍を超えない（切り上げ・四捨五入は禁止） -/
  upper : ∀ p, f p * 100 ≤ p * 110
  /-- 切り捨てで失うのは 1 円未満だけ -/
  lower : ∀ p, p * 110 < (f p + 1) * 100
  /-- 単調性 -/
  mono : ∀ p q, p ≤ q → f p ≤ f q
```

実装は `price * 110 / 100` で、証明は `omega` に任せました。

同じ実装と同じ性質を、Go と rapid で書きます。

```go:pbt-demo/tax.go
func TaxIncluded(price int) int {
	return price * 110 / 100
}
```

```go:pbt-demo/tax_test.go
// 第 1 回の Lean の仕様 TaxSpec と同じ性質を、プロパティとして書く。
// 価格の範囲は、実際の商品として現実的な 0 円〜1 億円に絞る。
func TestTaxIncluded_Spec(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		p := rapid.IntRange(0, 100_000_000).Draw(t, "price")
		f := TaxIncluded(p)
		if !(f*100 <= p*110) {
			t.Fatalf("upper: f(%d) = %d は 1.1 倍を超える", p, f)
		}
		if !(p*110 < (f+1)*100) {
			t.Fatalf("lower: f(%d) = %d は 1 円以上切り捨てている", p, f)
		}
	})
}
```

並べてみると、**書いている性質はまったく同じ** です。
Lean の `∀ p, f p * 100 ≤ p * 110` が、Go では `rapid.IntRange(...).Draw` と `if !(f*100 <= p*110)` になっています。

違うのは、その性質を **どう確かめるか** です。

| | Lean（形式検証） | Go の PBT |
| --- | --- | --- |
| `∀ p` の扱い | すべての `p` について **証明** する | ランダムに選んだ `p`（既定で 100 個）で **実行** する |
| 確かめる対象 | Lean で書いた `taxIncluded`（**モデル**） | Go で書いた `TaxIncluded`（**本番のコード**） |
| 数の型 | `Nat`（上限のない自然数） | `int`（64 ビット、上限がある） |
| 結果 | 証明が通れば、すべての `p` で成り立つ | 反例が見つからなければ「見つからなかった」 |

この 2 つの違い（**証明か実行か**、**モデルか本番か**）が、次の節で具体的な差になって現れます。

## PBT で 3 つのバグを探す

仕様を破る変更を 3 つ用意して、PBT で探してみます。

```sh
cd lean-sample/pbt-demo
go test ./...                       # 正しい実装: すべて成功
PBT_DEMO=1 go test -run 'TestDemo_(Rounded|OffByOne|Overflow)'   # 仕様を破る 3 つの例: すべて失敗する
```

### 1. 四捨五入にした PR（第 1 回の PR ①）

```go
func TaxIncludedRounded(price int) int {
	return (price*110 + 50) / 100
}
```

```
--- FAIL: TestDemo_Rounded (0.00s)
    [rapid] failed after 1 tests: upper: f(5) = 6 は 1.1 倍を超える
    [rapid] draw price: 5
```

5 円の商品の税込が 6 円になり、1.1 倍の 5.5 円を超えます。
rapid は最初に見つけた反例を小さく縮めて、**`price = 5`** という分かりやすい反例を返しています。

### 2. ループを `<=` にした PR（Meta の記事の off-by-one）

[Meta の code-proof の記事](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868) で LHL を使って反証した、カートの税込ループの off-by-one です。

```go
func ApplyTaxBuggy(a []int) {
	for i := 0; i <= len(a); i++ { // ← バグ
		a[i] = TaxIncluded(a[i])
	}
}
```

```
--- FAIL: TestDemo_OffByOne (0.00s)
    [rapid] panic after 0 tests: runtime error: index out of range [0] with length 0
    [rapid] draw cart: []int{}
```

反例は **空のカート `[]int{}`** です。LHL の記事で `¬ Holds` の証明に使った反例（`n = 0`, `a = []`）と同じものを、PBT が自動で見つけました。

### 3. 価格の範囲を絞らなかった場合: オーバーフロー

3 つ目は PR ではありません。**正しい実装** `price * 110 / 100` のままで、生成する価格の範囲だけを Go の `int` の全範囲（0 以上）に広げます。

```go
p := rapid.IntMin(0).Draw(t, "price")
f := TaxIncluded(p)
if !(p <= f) { // not_less: 税込価格は税抜価格を下回らない
	t.Fatalf("not_less: f(%d) = %d は税抜価格を下回る", p, f)
}
```

```
--- FAIL: TestDemo_Overflow (0.00s)
    [rapid] failed after 31 tests: not_less: f(83848836698679781) = -92233720368547757 は税抜価格を下回る
    [rapid] draw price: 83848836698679781
```

`price * 110` が `int` の上限（約 9.2 × 10¹⁸）を超えて、**税込価格がマイナス** になりました。
反例の `83848836698679781` は、`int` の最大値を 110 で割って 1 を足した値です。つまり、**オーバーフローが起きる最小の価格** まで縮めてくれています。

8 京円の商品は現実にはありませんが、「単価 × 数量」のように掛け算が重なる計算や、通貨の最小単位（銭や 0.01 ドル）で計算する場合には、現実の問題になりえます。

## 形式検証では、同じ 3 つはどうなるか

| バグ | Lean（形式検証） | Go の PBT |
| --- | --- | --- |
| 1. 四捨五入 | ✅ 見つかる。`upper` の証明が通らず、ビルドが落ちる（第 1 回） | ✅ 見つかる。反例 `price = 5` |
| 2. off-by-one | ✅ 見つかる。LHL で反例付きの `¬ Holds` を証明（Meta の記事） | ✅ 見つかる。反例 `[]` |
| 3. オーバーフロー | ❌ **見つからない**。証明は通る | ✅ 見つかる。反例 `83848836698679781` |

3 つ目が、この記事でいちばん伝えたいことです。

第 1 回の Lean の実装は `Nat`（上限のない自然数）で書かれていて、LHL の値も上限のない `Int` です。
**モデルの中にはオーバーフローが存在しない** ので、`not_less` の証明は正しく通ります。
証明は間違っていません。ただし、その証明が言っているのは「**`Nat` で書いた `taxIncluded` は**仕様を満たす」ことであって、
「**Go の `int` で書いた `TaxIncluded` は**仕様を満たす」ことではありません。

これは連載で繰り返してきた「**検証されるのは Lean で書いたモデル**」という限界の、具体的な例です。
PBT は本番のコードそのものを実行するので、モデルと本番の差（ここでは数の型の差）に引っかかります。

:::note warn
Lean でもオーバーフローを扱うことはできます。数の型を `UInt64` や `BitVec 64` にすれば、
`TaxSpec` の証明は通らなくなり、オーバーフローが見つかります（LHL にも `BV.mul 64` のような
固定幅の演算があります）。問題は Lean にできないことではなく、**モデルを作る人がその差に気づいて書いたかどうか** です。
Meta の code-proof でも、こうしたモデル化の単純化を `LEDGER.md` に記録し、人がレビューすることになっています。
:::

## 逆に、PBT が見逃すもの

では PBT だけでよいかというと、そうではありません。PBT は **ランダムに選んだ入力しか試さない** からです。

例えば、特定の入力でだけ間違える実装を考えます。

```go
func TaxIncludedSale(price int) int {
	if price == 1_234_567 { // キャンペーン価格の特別処理（のつもりで入れたバグ）
		return price
	}
	return price * 110 / 100
}
```

0〜1 億円の範囲から 100 個の価格を選んで、`1_234_567` ちょうどを引く確率は約 100 万分の 1 です。
実際に `TestDemo_RareInput` を 5 回実行しても、試す回数を 10 万回（`-rapid.checks=100000`）に増やしても、テストは通ってしまいました。

```sh
PBT_DEMO=1 go test -count=1 -run 'TestDemo_RareInput$' -rapid.checks=100000 ./...
ok  	github.com/kokeshiM0chi/lean-sample/pbt-demo	0.328s
```

入力に `1_234_567` を直接与える例示テスト（`TestDemo_RareInputExample`）なら、もちろん失敗します。
**バグはあるのに、PBT はそこに行き当たらない** わけです。
一方、Lean で同じ実装の `lower` を証明しようとすると、`price = 1234567` の場合で証明が通りません。
**すべての入力を扱うので、どれだけまれな入力でも見逃しません。**

現実のバグで同じ性質を持つのが、Meta の記事で紹介した **Linux のダブルフェッチ**（CVE-2016-6516）のような並行処理の競合です。
2 つのスレッドの実行順がちょうど悪い順番になったときにだけ起きるので、ランダムな実行では再現しにくいバグです。
code-proof の例では、修正版について **どんな実行順でも** フォルトしないことを証明しています。

## PBT と形式検証の違いのまとめ

| | プロパティベーステスト | 形式検証（Lean） |
| --- | --- | --- |
| 書くもの | プロパティ（性質） | 定理（性質）と、その証明 |
| 確かめ方 | 生成した入力で **実行** する | すべての入力について **証明** する |
| 対象 | **本番のコード** そのもの | 本番のコードを写した **モデル** |
| 成功したときに言えること | 試した入力ではプロパティが成り立った | モデルのすべての入力で仕様が成り立つ |
| 得意なもの | モデル化で落ちやすい差（オーバーフロー、ライブラリの実際の挙動） | まれな入力、並行処理の実行順、セキュリティ上の「1 件の漏れも許されない」性質 |
| 苦手なもの | まれな入力、組み合わせが爆発する状態 | モデルと本番の差 |
| コスト | 低い。普段のテストと同じように書ける | 高い。モデルと証明が要る（AI に任せる流れが進んでいる） |
| 失敗したときに得られるもの | 小さく縮めた反例 | 証明が通らないこと（反証すれば反例付きの定理） |

PBT と形式検証は、**同じ「性質を書く」という考え方を、違う確かめ方で使う** 道具です。
一方が他方の上位互換なのではなく、得意と苦手がちょうど逆になっています。

## 組み合わせて使う

得意と苦手が逆なので、組み合わせると効果が大きくなります。連載のやり方に当てはめると、次のような流れが考えられます。

```mermaid
flowchart TD
    A["1. 性質（仕様）を書く<br/>Lean の定理 = PBT のプロパティ"] --> B
    B["2. 本番のコードに PBT をかける（安い・速い）<br/>オーバーフローやライブラリの挙動の差を見つける"] --> C
    C["3. 重要な部分だけ Lean で証明する（高い・強い）<br/>まれな入力や並行処理まで含めて、すべての入力で保証する"] --> D
    D["4. Lean のモデルを、PBT の正解（オラクル）にする<br/>本番のコードとモデルが同じ答えを返すかを PBT で確かめる"]
```

4 は、第 1 回の「注意点・限界」で
「Lean のモデルを仕様書として扱い、本番実装はこのモデルを参照実装にしたプロパティベーステストで確認する」と書いた使い方です。
**証明でモデルの正しさを、PBT でモデルと本番の一致を** 確かめる分担になります。今回のオーバーフローは、まさにこの 4 で見つかる種類のバグです。

実は、Meta の code-proof もこの組み合わせを使っています。

- breeze レーンは、Lean で反証した反例を **本番のコードで再実行** し（`replay`）、多数の入力で Lean のモデルと本番のコードの答えを比べます（`difftest`）。README のレポート例には「67/67 inputs agreed with Python」とあります
- flight レーンは、Lean の意味論を、言語のコンパイラとの **差分テスト** で確かめます

つまり、**証明の弱点（モデルと本番の差）を、テストで補っている** わけです。

Lean の側にも、証明を書く前に反例を探す PBT の道具として [Plausible](https://github.com/leanprover-community/plausible) があります。
証明に何時間もかける前に、まず PBT で「そもそも成り立つのか」を確かめるのは、Lean の中でも有効なやり方です。

## レビューの責務はどう分かれるか

連載では、Lean を入れる目的を「レビュー観点を減らし、人間の責務をはっきりさせる」こととして整理してきました。PBT を加えると、分担は次のようになります。

| 誰が | 何を確かめるか |
| --- | --- |
| **Lean** | モデルが仕様を満たすこと（すべての入力で） |
| **PBT（CI で実行）** | 本番のコードがプロパティを満たすこと（生成した入力で）。本番のコードと Lean のモデルが同じ答えを返すこと |
| **人間** | 性質（仕様）が意図どおりか。生成器の範囲が適切か（今回の「0〜1 億円」のような絞り込みで、大事な入力を外していないか）。モデルが本番のどこを単純化しているか（今回の `Nat` と `int` の差） |

生成器の範囲は、見落としやすい人間の責務です。
今回、正しい実装のテスト（`TestTaxIncluded_Spec`）は価格を 0〜1 億円に絞っていたので、オーバーフローは見つかりませんでした。
**「どの範囲の入力を想定するか」は仕様の一部** で、Lean なら事前条件、PBT なら生成器として書かれます。どちらでも、人がレビューする対象です。

## まとめ

- PBT と形式検証は、どちらも「**すべての入力で成り立つはずの性質**」を書く。第 1 回の `TaxSpec` は、そのまま PBT のプロパティになる
- PBT は **本番のコード** を **生成した入力で実行** して確かめる。形式検証は **モデル** を **すべての入力について証明** する
- 税込価格の例では、四捨五入と off-by-one は両方で見つかった。**オーバーフローは PBT だけが見つけ**、Lean の証明は（`Nat` のモデルなので）通った
- 逆に、特定の入力でだけ起きるバグや並行処理の競合は、**形式検証だけが確実に見つけられる**
- 得意と苦手が逆なので、**性質を書き、PBT で本番を安く検査し、重要な部分は Lean で証明し、Lean のモデルを PBT の正解にする** という組み合わせが効く

ymotongpoo さんの記事のタイトルどおり、「証明の時代」だからこそ、証明が届かない「モデルと本番の差」を埋める PBT の価値は上がっているのだと思います。

## 参考

- ymotongpoo, [AIと証明の時代にこそGoでプロパティベーステストを書こう](https://ymotongpoo.hatenablog.com/entry/2026/12/15/090000)（Go Advent Calendar 2026 15 日目）
- [flyingmutant/rapid](https://github.com/flyingmutant/rapid) ― この記事で使った Go の PBT ライブラリ
- [ymotongpoo/pbt](https://github.com/ymotongpoo/pbt) ― ymotongpoo さんの Go の PBT ライブラリ
- [leanprover-community/plausible](https://github.com/leanprover-community/plausible) ― Lean 4 の PBT ライブラリ
- [facebookresearch/code-proof](https://github.com/facebookresearch/code-proof) ― Meta の code-proof（反例の再実行と差分テスト）
- [この記事のサンプルコード（lean-sample/pbt-demo）](https://github.com/kokeshiM0chi/lean-sample/tree/main/pbt-demo)
