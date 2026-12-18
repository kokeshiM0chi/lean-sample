---
title: 'Lean で仕様違反を検出する #1 仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例'
tags:
  - lean
  - lean4
  - 形式検証
  - 定理証明
  - Security
private: false
updated_at: '2026-12-15T10:58:30+09:00'
id: 31b6ab313e5b738b24d1
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean で仕様違反を検出する」**

1. **仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例（この記事）**
2. [Go の API を go-lean で Lean に変換し、認可の仕様違反を PR で落とす](https://qiita.com/kokeshiM0chi/items/6ae9bc92a1a4cc7c30f5)
- [おまけ：go-lean と Google Anneal の違い ― 「変換が正しいか」をどこまで保証するか](https://qiita.com/kokeshiM0chi/items/97f95189112358bda070)
- [おまけ2：なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか](https://qiita.com/kokeshiM0chi/items/da035a2c4d20816e71bc)
- [おまけ3：プロパティベーステストと形式検証は何が違うのか](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- [関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す](https://qiita.com/kokeshiM0chi/items/b2e9166124c9a71bd7c5)
:::

## はじめに

「この関数は 1 円未満を切り捨てる」「ユーザ A はユーザ B のデータを見られない」。
こうした**仕様**は普段、ドキュメントやレビューのコメントにしか書かれていません。
テストは書きますが、確かめられるのは用意した入力だけです。

この記事では、仕様を **Lean 4 の定理** として書いておき、
PR が実装を変えたときに **仕様を破る変更だけを `lake build`（CI）で落とす** 仕組みを、
次の 2 つの例で紹介します。

1. **算術演算**: 税込価格の計算（消費税 10%、1 円未満切り捨て）
2. **API の認可**: ユーザ A がユーザ B のドキュメントを読めない・書き換えられない

ポイントは、**仕様は「すべての入力」「すべてのリクエスト」について述べられ、Lean がそれを証明で確かめる**ことです。
テストケースを書き忘れた入力や、後から追加されたエンドポイントも検査から漏れません。

リポジトリ: https://github.com/kokeshiM0chi/lean-sample （`spec-violation-demo/` ディレクトリ）

## 環境

- Lean 4（`leanprover/lean4:v4.36.0`）
- Mathlib は使いません。標準のタクティク `omega` / `decide` / `simp` だけで証明します

## 構成：仕様・実装・証明を分ける

```
spec-violation-demo/
├── lakefile.toml          # warningAsError = true（sorry を禁止）
├── SpecDemo/
│   ├── Tax/
│   │   ├── Spec.lean      # 仕様（実装を import しない）
│   │   ├── Impl.lean      # 実装（PR で変更される）
│   │   └── Proof.lean     # 実装が仕様を満たす証明
│   ├── Auth/
│   │   ├── Model.lean     # データ型（User, Document, Request ...）
│   │   ├── Spec.lean
│   │   ├── Impl.lean
│   │   └── Proof.lean
│   └── Audit.lean         # 証明がズルをしていないかの検査
└── ...
.github/
├── workflows/lean.yml     # PR ごとに lake build
└── CODEOWNERS             # Spec.lean の変更はオーナーのレビュー必須
```

役割は次のとおりです。

| ファイル | 誰が書くか | PR で変わるか |
| --- | --- | --- |
| `Spec.lean` | 仕様のオーナー | 原則変えない（CODEOWNERS で保護） |
| `Impl.lean` | 開発者 | 変わる |
| `Proof.lean` | 開発者（多くは自動） | 実装が仕様を満たす限り、ほぼ変えなくてよい |

`Spec.lean` は `Impl.lean` を import していません。
仕様は「どんな関数なら合格か」だけを述べ、実装方法には触れません。

## 例 1: 税込価格の計算

### 仕様

```lean:SpecDemo/Tax/Spec.lean
namespace SpecDemo.Tax

/-- 税込価格計算関数 `f : 税抜価格 → 税込価格` が満たすべき仕様 -/
structure TaxSpec (f : Nat → Nat) : Prop where
  /-- 税込価格は税抜価格を下回らない -/
  not_less : ∀ p, p ≤ f p
  /-- 税込価格は 1.1 倍を超えない（切り上げ・四捨五入は禁止） -/
  upper : ∀ p, f p * 100 ≤ p * 110
  /-- 切り捨てで失うのは 1 円未満だけ -/
  lower : ∀ p, p * 110 < (f p + 1) * 100
  /-- 単調性: 高い商品の税込価格が、安い商品の税込価格より安くなることはない -/
  mono : ∀ p q, p ≤ q → f p ≤ f q
  /-- 具体例（ドキュメント兼回帰テスト） -/
  samples : f 0 = 0 ∧ f 100 = 110 ∧ f 98 = 107 ∧ f 5 = 5

end SpecDemo.Tax
```

`upper` と `lower` を合わせると「`f p` は `p × 1.1` の切り捨て」という意味になります。
`∀ p` と書いているので、**すべての価格** について成り立つ必要があります。

### 実装

```lean:SpecDemo/Tax/Impl.lean
namespace SpecDemo.Tax

/-- 消費税 10% の税込価格（1 円未満切り捨て） -/
def taxIncluded (price : Nat) : Nat :=
  price * 110 / 100

end SpecDemo.Tax
```

### 証明

```lean:SpecDemo/Tax/Proof.lean
import SpecDemo.Tax.Spec
import SpecDemo.Tax.Impl

namespace SpecDemo.Tax

theorem taxIncluded_spec : TaxSpec taxIncluded where
  not_less p := by unfold taxIncluded; omega
  upper p := by unfold taxIncluded; omega
  lower p := by unfold taxIncluded; omega
  mono p q h := by unfold taxIncluded; omega
  samples := by decide

end SpecDemo.Tax
```

`omega` は、整数・自然数の線形算術（定数倍や定数による割り算を含む）を自動で解く決定手続きです。
証明を人が細かく書かずに済むので、**実装が変わっても、仕様を満たしていればこの証明はそのまま通ります**。

```console
$ lake build
Build completed successfully (20 jobs).
```

### PR ①：「四捨五入にしました」→ ❌ 仕様違反

ある開発者が「切り捨てより四捨五入のほうが親切だ」と考えて、次の PR を出したとします（ブランチ `pr/tax-rounding`）。

```diff_lean:SpecDemo/Tax/Impl.lean
 def taxIncluded (price : Nat) : Nat :=
-  price * 110 / 100
+  (price * 110 + 50) / 100
```

小さな変更なので、レビューで見落とされるかもしれません。でも CI が落ちます。

```console
$ lake build
error: SpecDemo/Tax/Proof.lean:15:36: omega could not prove the goal:
a possible counterexample may satisfy the constraints
  b ≥ 0
  a ≥ 0
  1 ≤ 10*a - 11*b ≤ 5
where
 a := ↑(p * 110 + 50) / 100
 b := ↑p
error: SpecDemo/Tax/Proof.lean:18:16: Tactic `decide` proved that the proposition
  taxIncluded 0 = 0 ∧ taxIncluded 100 = 110 ∧ taxIncluded 98 = 107 ∧ taxIncluded 5 = 5
is false
error: build failed
```

- 15 行目は `upper`（1.1 倍を超えない）の証明です。`omega` が **反例の条件** を出しています。
  たとえば `b = p = 5`, `a = 6` は `10*6 - 11*5 = 5` で条件を満たします。
  つまり「税抜 5 円 → 税込 6 円（5.5 円より高い）」という仕様違反です。
- 18 行目は具体例です。98 円の税込価格は 107.8 円なので、四捨五入では 108 円になってしまいます。

### PR ②：「書き換えました」→ ✅ 仕様を満たす

別の開発者が「掛け算を減らしたい」と考えて、次の PR を出したとします（ブランチ `pr/tax-refactor`）。

```diff_lean:SpecDemo/Tax/Impl.lean
 def taxIncluded (price : Nat) : Nat :=
-  price * 110 / 100
+  price + price / 10
```

見た目はまったく違いますが、`⌊1.1p⌋ = p + ⌊p/10⌋` なので数学的には同じ関数です。
証明は 1 文字も変えずに通ります。

```console
$ lake build
Build completed successfully (20 jobs).
```

**仕様を守るリファクタリングは通し、仕様を破る変更だけを落とす。** これがテストとの違いです。

## 例 2: API の認可（ユーザ A はユーザ B のリソースにアクセスできない）

次は、もっと実務的なセキュリティの例です。
ドキュメント管理 API を考えます。各ドキュメントには所有者（`owner`）がいます。

:::note info
この例は **認証済みのユーザが前提** で、検証しているのは **認可（リソース境界）** です。
「誰がリクエストしたか」を確かめる認証（ログインやトークンの検証）は済んでいるものとし、
「そのユーザが、そのドキュメントに触ってよいか」という所有者の境界だけを仕様にしています。
:::

### モデル

```lean:SpecDemo/Auth/Model.lean
structure UserId where
  val : Nat
  deriving DecidableEq, Repr

structure DocId where
  val : Nat
  deriving DecidableEq, Repr

structure User where
  id : UserId
  name : String

structure Document where
  id : DocId
  owner : UserId
  title : String
  body : String

/-- データベース（簡単のためドキュメントのリスト） -/
abbrev DB := List Document

inductive ApiError
  | notFound
  | forbidden

/-- API へのリクエスト（エンドポイント） -/
inductive Request
  | getDoc (id : DocId)                       -- GET /docs/:id
  | listMyDocs                                -- GET /me/docs
  | updateDoc (id : DocId) (body : String)    -- PUT /docs/:id

inductive Response
  | doc (d : Document)
  | docs (ds : List Document)
  | ok
  | error (e : ApiError)
```

`UserId` と `DocId` を別々の型にしているので、
「ドキュメント ID とユーザ ID を取り違えて比較する」バグは**型エラー**になります。

### 仕様

API 全体を、1 つの関数 `handle : DB → User → Request → Response × DB` として扱います。
戻り値は、レスポンスと更新後の DB の組です。

```lean:SpecDemo/Auth/Spec.lean
/-- レスポンスでユーザに見えるドキュメント -/
def Response.exposed : Response → List Document
  | .doc d => [d]
  | .docs ds => ds
  | .ok => []
  | .error _ => []

abbrev Handler := DB → User → Request → Response × DB

/-- 機密性: レスポンスに含まれるドキュメントはすべて、リクエストしたユーザのもの -/
def Confidentiality (handle : Handler) : Prop :=
  ∀ db u req, ∀ d ∈ (handle db u req).1.exposed, d.owner = u.id

/-- 完全性: 他人のドキュメントは、変更も削除もされずに DB に残る -/
def Integrity (handle : Handler) : Prop :=
  ∀ db u req, ∀ d ∈ db, d.owner ≠ u.id → d ∈ (handle db u req).2

structure AuthzSpec (handle : Handler) : Prop where
  confidentiality : Confidentiality handle
  integrity : Integrity handle
```

ここが一番大事なところです。

- `∀ db u req`：**どの DB 状態・どのユーザ・どのリクエストでも** 成り立つ、という仕様です。
  あとからエンドポイントが追加されても、自動的に検査の対象になります。
- `Response.exposed` ではワイルドカード `_ => []` を**あえて使っていません**。
  `_ => []` と書くと、新しく追加された種類のレスポンス経由の漏洩を見逃す「仕様の穴」になります。
  全部を列挙しておけば、`Response` に種類が増えたときにコンパイルエラーになり、仕様の見直しを強制できます。

### 実装

```lean:SpecDemo/Auth/Impl.lean
def findDoc (db : DB) (id : DocId) : Option Document :=
  db.find? (·.id == id)

def handle (db : DB) (u : User) : Request → Response × DB
  | .getDoc id =>
    match findDoc db id with
    | none => (.error .notFound, db)
    | some d =>
      if d.owner = u.id then (.doc d, db)
      else (.error .forbidden, db)
  | .listMyDocs =>
    (.docs (db.filter (·.owner == u.id)), db)
  | .updateDoc id body =>
    match findDoc db id with
    | none => (.error .notFound, db)
    | some d =>
      if d.owner = u.id then
        -- ID が同じでも、自分のドキュメントだけを書き換える
        (.ok, db.map fun x => if x.id = id ∧ x.owner = u.id then { x with body := body } else x)
      else (.error .forbidden, db)
```

:::note info
`updateDoc` の書き換え条件 `x.id = id ∧ x.owner = u.id` の `x.owner = u.id` は、
一見すると冗長に見えます（直前で `d.owner = u.id` を確認しているので）。
しかし、これを外して `x.id = id` だけにすると、**同じ ID のドキュメントが DB に複数あった場合**に
他人のドキュメントまで書き換えてしまいます。Lean はこの見落としも完全性の証明の失敗として検出します。
「ID は一意なはず」という前提に頼るなら、その前提も仕様に書く必要があります。
:::

### 証明

```lean:SpecDemo/Auth/Proof.lean
theorem handle_spec : AuthzSpec handle where
  confidentiality := by
    intro db u req d hd
    cases req <;> simp only [handle] at hd <;> (try split at hd) <;> (try split at hd) <;>
      simp_all [Response.exposed]
  integrity := by
    intro db u req d hd hne
    cases req <;> simp only [handle] <;> (try split) <;> (try split) <;>
      simp_all
    all_goals exact ⟨d, hd, by simp [hne]⟩
```

`cases req` でリクエストの種類ごとに場合分けし、`match` / `if` を `split` で分解したあと、`simp_all` で片付けています。
エンドポイントごとに証明を手で書いているわけではないので、エンドポイントが増えても同じ証明がそのまま適用されます。
そして、**認可チェックが抜けたエンドポイントでだけ失敗します**。

### PR ③：「ユーザ別一覧 API を追加」→ ❌ 機密性違反（IDOR）

チーム機能のために、ユーザ ID を指定してそのユーザのドキュメント一覧を返す API を追加する PR です（ブランチ `pr/auth-idor-list-user-docs`）。

```diff_lean:SpecDemo/Auth/Model.lean
   | updateDoc (id : DocId) (body : String)
+  /-- GET /users/:userId/docs （チーム機能のために追加） -/
+  | listUserDocs (owner : UserId)
   deriving Repr
```

```diff_lean:SpecDemo/Auth/Impl.lean
       else (.error .forbidden, db)
+  | .listUserDocs owner =>
+    (.docs (db.filter (·.owner == owner)), db)
```

リクエストした人が `owner` 本人かを確認していません。
`GET /users/2/docs` をユーザ 1 が叩くと、ユーザ 2 のドキュメントが全部見えてしまいます。
典型的な **IDOR（Insecure Direct Object Reference）** です。

```console
$ lake build
error: SpecDemo/Auth/Proof.lean:12:21: unsolved goals
case listUserDocs
db : DB
u : User
d : Document
owner✝ : UserId
hd : d ∈ db ∧ d.owner = owner✝
⊢ owner✝ = u.id
error: build failed
```

エラーの読み方：

- `case listUserDocs`：**どのエンドポイントで** 証明できなかったか
- `hd : d ∈ db ∧ d.owner = owner✝`：返されたドキュメント `d` について分かっていること（URL で指定された `owner` のもの）
- `⊢ owner✝ = u.id`：示すべきこと（指定された `owner` がリクエストしたユーザ本人であること）

「URL で指定された owner がログインユーザ本人だとは、どこでも確認していない」と Lean が指摘しています。
修正するには、たとえば `if owner = u.id then ... else (.error .forbidden, db)` を入れます。

### PR ④：「タイトル変更 API を追加」→ ❌ 完全性違反

もう 1 つ、書き込み系の例です（ブランチ `pr/auth-rename-no-owner-check`）。

```diff_lean:SpecDemo/Auth/Impl.lean
+  | .renameDoc id title =>
+    match findDoc db id with
+    | none => (.error .notFound, db)
+    | some _ =>
+      (.ok, db.map fun x => if x.id = id then { x with title := title } else x)
```

存在確認はしていますが、所有者確認がありません。

```console
$ lake build
error: SpecDemo/Auth/Proof.lean:20:28: unsolved goals
db : DB
u : User
d : Document
hd : d ∈ db
id✝ : DocId
title✝ : String
hne : ¬d.owner = u.id
heq✝ : findDoc db id✝ = some d✝
⊢ d.id = id✝ → { id := id✝, owner := d.owner, title := title✝, body := d.body } = d
error: build failed
```

`hne : ¬d.owner = u.id`（`d` は他人のドキュメント）なのに、
`d.id = id` なら `d` のタイトルが書き換わってしまう、というゴールが残っています。
「他人のドキュメントが書き換わる」ことを Lean が見つけています。

## 証明の「ズル」を防ぐ

証明が通らないとき、PR の作者が証明をごまかす方法がいくつかあります。それぞれ塞いでおきます。

### `sorry` で証明をサボる → `warningAsError`

Lean の `sorry` は「あとで証明する」という仮置きで、通常は**警告**にしかなりません。
`lakefile.toml` で警告をエラーにしておきます。

```toml:lakefile.toml
[leanOptions]
autoImplicit = false
warningAsError = true
```

```console
error: SpecDemo/Tax/Proof.lean:13:8: declaration uses `sorry`
```

### 独自の `axiom` や `native_decide` → 公理の監査

`axiom` で好きな命題を「公理」として追加したり、`native_decide`（コンパイラの実行結果を信頼する）を使ったりすると、
`sorry` なしで証明を通せてしまいます。
そこで、仕様の定理が Lean 標準の 3 公理以外に依存していないことをビルド時に確認します。

```lean:SpecDemo/Audit.lean
import Lean
import SpecDemo.Tax.Proof
import SpecDemo.Auth.Proof

open Lean Elab Command

elab "#assert_trusted " id:ident : command => do
  let n ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let axs ← liftCoreM <| collectAxioms n
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  let bad := axs.filter (!allowed.contains ·)
  unless bad.isEmpty do
    throwError "{n} は許可されていない公理に依存しています: {bad}"

#assert_trusted SpecDemo.Tax.taxIncluded_spec
#assert_trusted SpecDemo.Auth.handle_spec
```

```console
error: SpecDemo/Audit.lean:23:0: SpecDemo.Tax.taxIncluded_spec は許可されていない公理に依存しています: [SpecDemo.Tax.taxIncluded_spec._native.native_decide.ax_1_5]
```

### 仕様そのものを書き換える → CODEOWNERS

いちばん簡単な「ズル」は、仕様を弱めることです。
仕様のファイルと検査の仕組みを CODEOWNERS で保護し、変更にはオーナーのレビューを必須にします
（あわせて、ブランチ保護で「Require review from Code Owners」を有効にします）。

```text:.github/CODEOWNERS
/spec-violation-demo/SpecDemo/**/Spec.lean  @kokeshiM0chi
/spec-violation-demo/SpecDemo/Audit.lean    @kokeshiM0chi
/spec-violation-demo/lakefile.toml          @kokeshiM0chi
/.github/                                   @kokeshiM0chi
```

仕様が守られているかを Lean に任せると、レビュアーの見るべきところがはっきりします。次の「[レビューで人間が見ること](#レビューで人間が見ること)」で整理します。

## CI

```yaml:.github/workflows/lean.yml
name: Lean spec check

on:
  pull_request:
  push:
    branches: [main]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: leanprover/lean-action@v1
        with:
          lake-package-directory: spec-violation-demo
          test: false
          lint: false
```

これを必須チェックにしておけば、仕様違反の PR はマージできなくなります。

## レビューで人間が見ること

Lean を入れるのは、仕様違反を見つけるためだけではありません。
**レビューの観点を減らし、人間が責任を持つ範囲をはっきりさせる** ことも目的です。

### Lean に任せられること

仕様は `∀ db u req`（すべての DB、ユーザ、リクエスト）について書いているので、次のことは Lean が保証します。

- 既存の API が、変更後も仕様（今回なら機密性と完全性）を満たしていること
- **新しく追加した API も、同じ仕様を満たしていること**

PR ③ がまさにこの例です。新しいエンドポイントの認可漏れに、レビュアーが気づかなくても、証明が落ちて教えてくれました。
レビュアーが「この新しい API は、他人のドキュメントを返していないか」を一行ずつ追う必要はありません。

**証明のコード自体も、ほとんど読まなくてよい** です。
どう証明したかに関係なく Lean が通れば正しく、`sorry` や独自の公理は CI が弾くからです。

### 人間が見ること

| 見ること | 例 |
| --- | --- |
| ① 新しい API が、意図どおりの機能か | 一覧の並び順、ステータスコード、ビジネスロジック。仕様に書いていないので、テストとレビューで確認する |
| ② 仕様を変える必要がないか | 「共有機能」のように「他人の文書を見せたい」機能を足すなら、今の仕様では証明が通らない。仕様を広げる必要があり、その判断は人間がする |
| ③ 仕様の差分（あれば） | `Spec.lean` の変更。仕様を弱めれば何でも通ってしまうので、CODEOWNERS で必ず仕様のオーナーが見る |
| ④ 検証の外側 | この記事では、Lean のモデルと本番のコードが一致しているか（下の「注意点・限界」を参照） |

### PR の種類ごとの負担

| PR | 人間のレビュー |
| --- | --- |
| 仕様を変えない PR | 機能が意図どおりか（①）と、検証の外側（④）だけを見ればよい。仕様を守っているかは確認しなくてよい |
| 仕様を変える PR | それに加えて、仕様の差分（数十行）を集中して読む（②③） |

つまり、**仕様を守っているかの確認は Lean の責務、仕様が正しいかの判断と、仕様の外側の確認は人間の責務** です。

## 試してみる

```sh
git clone https://github.com/kokeshiM0chi/lean-sample.git
cd lean-sample/spec-violation-demo
lake build                                  # main: 成功

git switch pr/tax-rounding  && lake build   # ❌ 四捨五入
git switch pr/tax-refactor  && lake build   # ✅ 同値なリファクタリング
git switch pr/auth-idor-list-user-docs   && lake build  # ❌ IDOR
git switch pr/auth-rename-no-owner-check && lake build  # ❌ 他人のデータを書き換え
```

## 注意点・限界

- **検証されるのは「Lean で書いたモデル」です。** 本番の API が TypeScript や Go で書かれているなら、
  このモデルと本番コードが一致していることは別途保証が必要です。
  実際には、①認可ロジックの核心部分を Lean で書いてコード生成する、
  ②Lean のモデルを仕様書として扱い、本番実装はこのモデルを参照実装にしたプロパティベーステストで確認する、といった使い方が現実的です。
- **仕様が間違っていれば、間違ったものを証明してしまいます。** 仕様のレビューは人間の仕事として残ります。
  ただし、レビューの対象は膨大な実装コードから、短い仕様に絞られます。
- `omega` や `simp` で自動証明できる範囲を超えると、証明を人が書く必要があります。
  まずは今回のように「自動で証明できる程度の、小さく重要な不変条件」から始めるのがおすすめです。

## まとめ

- 仕様を Lean の定理として書き、実装とは別のファイル・別のオーナーで管理する
- 証明は `omega` / `simp` / `decide` に任せる。仕様を守るリファクタリングはそのまま通り、仕様を破る変更だけが落ちる
- 仕様を「すべてのリクエスト」について書くと、**後から追加されたエンドポイントの認可漏れ（IDOR など）も検出できる**
- `warningAsError`、公理の監査、CODEOWNERS で、証明の「ズル」を防ぐ
- 仕様を守っているかの確認は Lean に任せ、**人間は仕様の正しさと、仕様の外側だけをレビューする**。レビューの観点が減り、人間の責務がはっきりする

テストが「この入力では正しい」と言うのに対して、証明は「どの入力でも正しい」と言います。
その差が、セキュリティのように「1 件の漏れが致命的」な領域では効いてきます。
