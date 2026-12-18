---
title: Lean で仕様違反を検出する おまけ go-lean と Google Anneal の違い ― 「変換が正しいか」をどこまで保証するか
tags:
  - Go
  - Rust
  - lean4
  - 形式検証
  - AIエージェント
private: false
updated_at: '2026-12-18T20:34:45+09:00'
id: 97f95189112358bda070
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
- **おまけ：go-lean と Google Anneal の違い ― 「変換が正しいか」をどこまで保証するか（この記事）**
- [おまけ2：なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか](https://qiita.com/kokeshiM0chi/items/da035a2c4d20816e71bc)
- [おまけ3：プロパティベーステストと形式検証は何が違うのか](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- [関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す](https://qiita.com/kokeshiM0chi/items/b2e9166124c9a71bd7c5)
:::

## はじめに

[第2回](https://qiita.com/kokeshiM0chi/items/6ae9bc92a1a4cc7c30f5)では、[go-lean](https://github.com/kokeshiM0chi/go-lean) で Go のコードを Lean に変換し、認可の仕様を証明しました。
ただし記事の「注意点・限界」に書いたとおり、go-lean には
**「生成された Lean が、Go と同じ動きをする」という意味保存の定理がまだありません**。

同じように「プログラミング言語のコードを Lean 4 で検証する」ツールとして、
Google が公開した [Anneal](https://github.com/google/anneal) があります。
対象は Rust で、`unsafe` なコードまで含めて検証することを目指しています。

この記事では、2つのツールを **「変換が正しいことを、どこまで保証しているか」** という観点で比べ、go-lean の課題を整理します。

:::note warn
どちらも開発中のツールです。go-lean は CONTRIBUTING.md で「early prototype」、Anneal は README で「alpha quality software」と書いています。
この記事の内容は、2026年12月時点の両リポジトリの README とドキュメントに基づきます。
:::

## ざっくり比較

| | go-lean | Anneal |
| --- | --- | --- |
| 対象言語 | Go（サブセット） | Rust（`unsafe` を含む） |
| 何を読み込むか | Go のソースの AST と型情報（`go/types`） | `rustc` が出力する中間表現 **MIR** |
| Lean での表し方 | Go の関数を **Lean の関数** に変換する | MIR を **Lean のデータ** として持ち、その **意味論を Lean で定義** する |
| 仕様の書き方 | Go のコメントに `//golean:verify` で書く | Lean のモジュールに書く（Rust 構文で書く機能は開発中） |
| 対応範囲 | slice、map、ポインタ、interface、複数戻り値などは対象外 | `unsafe` やポインタも対象（ただし後述のとおり段階的） |
| 変換の正しさ | **意味保存の定理はない**（ロードマップの長期目標） | 意味論を参照モデルに対して **一部証明** し、残りを **TCB として明示** |
| 人間がレビューする範囲 | 仕様（＋変換を信頼すること） | 仕様と **TCB 監査ログ** |

## 違いの核心：「変換」か「意味論」か

### go-lean：Go の関数を Lean の関数に書き換える

go-lean は、Go の AST と型情報を読み込み、構文に沿って Lean の関数を生成します。
たとえば第2回の `ownedStep` は、次のような Lean の関数になりました（整形済み）。

```go
func ownedStep(d Document, s ownedState) ownedState {
	if d.Owner == s.Owner {
		return ownedState{Owner: s.Owner, Out: lean.Cons(d, s.Out)}
	}
	return s
}
```

```lean
def «ownedStep» (d : «Document») (s : «ownedState») : «ownedState» :=
  if decide (d.«field:Owner» = s.«field:Owner») then
    «ownedState».mk s.«field:Owner» (List.cons d s.«field:Out»)
  else s
```

生成された Lean の関数の意味は、**Lean の意味** です。
Go の `if` が Lean の `if` に、Go の構造体が Lean の構造体になるのは、go-lean の作者がそう対応づけたからです。
この対応づけが Go の本当の動きと一致していることは、**どこにも証明されていません**。

このやり方は、形式手法の用語で **shallow embedding（浅い埋め込み）** と呼ばれます。
証明が書きやすい（普通の Lean の関数として `simp` や帰納法が使える）のが長所で、
変換器そのものを信頼しなければならないのが短所です。

### Anneal：Rust の意味論を Lean で定義し、その上で証明する

Anneal は、`rustc` 自身が出力する MIR（Mid-level Intermediate Representation）を取り込み、
**MIR の構文を Lean のデータ型として持ち、MIR がどう実行されるかという意味論を Lean で定義** します。
証明は「このプログラムをこの意味論で実行すると、仕様を満たす」という形になります。
こちらは **deep embedding（深い埋め込み）** と呼ばれるやり方です。

この構成には、2つの利点があります。

1. **言語の解釈を自前でしない**：型検査、借用検査、糖衣構文の展開を済ませた、コンパイラ自身の中間表現を使います。
   README によると、コンパイルフラグやターゲットのレイアウトも記録します。
2. **「意味論が正しいか」を、別の権威と突き合わせられる**：意味論が Lean のデータとして存在するので、それ自体を証明やテストの対象にできます。

### Anneal は意味論の正しさをどう担保しているか

README には、次の3段構えが書かれています。

- **参照意味論に対する証明**：Anneal の MIR 意味論が、参照モデル `lean-miri` を健全に抽象化していることを、
  refinement（詳細化）と fault-equivalence（不具合の同値性）の定理として Lean で証明し、`main` の CI でブロッキングにしています。
  あわせて、MiniRust の仕様への対応も証明しています
- **実物との差分テストとファジング**：実際の Rust プログラムや生成したプログラムを、`rustc`（`-O0`、`-O2`）、Miri、Anneal の意味論で実行し、
  戻り値、呼び出しや分岐の痕跡、panic、未定義動作の判定などを比べています
- **変異テストと red teaming**：信頼の基盤（`trusted/`）や意味論の規則をわざと壊し、壊れたものがきちんと失敗するかを、エージェントを使って継続的に確かめています

:::note warn
**Anneal も「Rust との同値性」を完全に証明しているわけではありません。**
README の注記によると、`lean-miri` に対する全称的な証明がカバーしているのは、
今のところ **ポインタを含まないスカラー値のプロファイル（Profile v1）** です。
借用スライス、配列、生ポインタを加えた Profile v2 はまだ実験的で、証明の橋渡しは進行中です。
また、MIR の取り込み、`rustc`、Lean のカーネル、意味論モデルそのものは、**証明なしに信頼する部分（TCB）** として残ります。
:::

つまり Anneal のやり方は、「同値性を証明した」というより、
**「信頼しなければならない部分を小さくし、それを明示し、残りを参照モデルとの証明と実物とのテストで固めていく」** というものです。

## go-lean の課題

この比較から、go-lean の課題は次のように整理できます。

### 1. 変換器が、証明を素通りする信頼の基盤になっている

go-lean の変換にバグがあれば、Lean の証明は「間違ったモデル」について成功します。
たとえば、Go の整数のあふれ方、文字列のバイト列としての扱い、型 switch の網羅性などを、変換器が Go と違う意味で解釈していても、証明はそれを検出できません。

go-lean 自身も、変換器の検査層（対応範囲かどうかのチェック）の一部の性質を Lean で証明していますが、
「変換後の Lean が Go と同じ動きをする」ことは対象外です。

### 2. 信頼している部分が、受け取り手から見えにくい

Anneal は検証のたびに、何を証明し、何を仮定したかを **receipt（受領証）** と **TCB 監査ログ** として出力します。
go-lean の `verify` も、証明が `sorry` や独自の公理に頼っていないことは検査しますが、
「この証明は go-lean の変換を信頼している」という前提は、出力には現れません。

### 3. 書ける Go が限られる

slice、map、ポインタ、interface、複数戻り値、普通の `for` ループが使えないので、
第2回のように「認可のコアだけを、go-lean のサブセットで書き直す」必要があります。
Anneal が `unsafe` やポインタまで対象にしようとしているのとは対照的です。

### 課題を埋めるには

すぐにできることと、根本的な対策に分けると、次のようになります。

| 対策 | 内容 |
| --- | --- |
| 差分テスト（すぐできる） | 同じ入力を Go の実装と、go-lean が生成した Lean の関数（Lean はコンパイルして実行できる）に与えて、結果を比べる。Anneal が `rustc` と Miri に対してやっていることの簡易版 |
| 信頼の前提を明示する | 「この証明は go-lean の変換を信頼している」ことを、検証結果やレビューの観点に明記する |
| 意味保存の定理（根本的） | Go のサブセットの意味論を Lean で定義し、変換がそれを保つことを証明する。go-lean のロードマップにある長期目標 |
| コンパイラの中間表現を使う | Anneal が MIR を使うように、Go のソースではなく、型検査や糖衣構文の展開を済ませた表現から取り込む |

## 人間のレビュー範囲という観点

連載では、Lean を入れる目的の一つを「レビューの負荷を減らし、人間の責務をはっきりさせる」ことだと書いてきました。
Anneal の [脅威モデル](https://github.com/google/anneal/blob/main/THREAT_MODEL.md) は、この点をさらに突き詰めています。

- コードや仕様や証明を書くのが、**報酬ハッキングをする AI コーディングエージェント**（`sorry` を混ぜる、事後条件を `true` に弱める、検証コマンド自体を差し替える、など）である可能性を前提にしている
- そのうえで、人間（またはレビュー用のエージェント）が見るのは **「仕様」と「TCB 監査ログ」の2つだけ** でよく、
  証明や実装の本体は、どれほど大きくても複雑でも無視してよい、と明言している

go-lean と今回の連載の構成に当てはめると、人間が見る範囲はこうなります。

| | go-lean（連載の構成） | Anneal |
| --- | --- | --- |
| 仕様 | `spec/`、`authz/spec.go`（CODEOWNERS で保護） | 仕様と、その意味を決める補助定義や検証対象の指定 |
| 証明なしに信頼するもの | go-lean の変換、Lean のカーネル、Go の実行環境（**明示されていない**） | Anneal、`rustc`、Lean のカーネル、意味論モデル、未証明の仮定（**TCB 監査ログとして明示**） |
| 見なくてよいもの | 証明、仕様を満たす実装 | 証明、証明の自動化ライブラリ、仕様を満たす実装 |

「人間が見る範囲を限る」という考え方は同じですが、Anneal は **信頼している部分まで一覧として出す** ところまで踏み込んでいます。
go-lean で同じことをするなら、まず「go-lean の変換を信頼している」ことを、レビューの観点として明示するのが第一歩です。

## まとめ

- go-lean は Go の関数を **Lean の関数に変換** する（shallow embedding）。証明は書きやすいが、変換が Go と同じ意味であることは保証されない
- Anneal は `rustc` の MIR を取り込み、**MIR の意味論を Lean で定義** して、その上で証明する（deep embedding）。意味論そのものを参照モデルとの証明と実物との差分テストで固めている
- ただし Anneal も、参照モデルに対する証明は今のところポインタを含まない範囲に限られ、残りは **TCB として明示** している。「完全な同値性の証明」ではなく、「信頼の前提を小さく、見えるようにする」アプローチ
- go-lean の課題は、変換器が見えない信頼の基盤になっていること。差分テストで実物と突き合わせ、信頼の前提を明示するところから始められる

## 参考文献

- [google/anneal](https://github.com/google/anneal)：README、[THREAT_MODEL.md](https://github.com/google/anneal/blob/main/THREAT_MODEL.md)、[PRINCIPLES.md](https://github.com/google/anneal/blob/main/PRINCIPLES.md)
- [go-lean](https://github.com/kokeshiM0chi/go-lean)（[fork 元](https://github.com/frederik-jatzkowski/go-lean)）：README、[Supported Go](https://github.com/frederik-jatzkowski/go-lean/blob/main/docs/supported-go.md)、[Roadmap](https://github.com/frederik-jatzkowski/go-lean/blob/main/docs/roadmap.md)
- [Lean で仕様違反を検出する #2 Go の API を go-lean で Lean に変換し、認可の仕様違反を PR で落とす](https://qiita.com/kokeshiM0chi/items/6ae9bc92a1a4cc7c30f5)
