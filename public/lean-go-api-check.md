---
title: 'Lean で仕様違反を検出する #2 Go の API を go-lean で Lean に変換し、認可の仕様違反を PR で落とす'
tags:
  - Go
  - lean
  - lean4
  - 形式検証
  - Security
private: false
updated_at: '2026-12-18T20:34:45+09:00'
id: 6ae9bc92a1a4cc7c30f5
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean で仕様違反を検出する」**

1. [仕様を破る PR を Lean 4 で落とす ― 税込価格の計算と API 認可（IDOR）の例](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)
2. **Go の API を go-lean で Lean に変換し、認可の仕様違反を PR で落とす（この記事）**
- [おまけ：go-lean と Google Anneal の違い ― 「変換が正しいか」をどこまで保証するか](https://qiita.com/kokeshiM0chi/items/97f95189112358bda070)
- [おまけ2：なぜ Lean は仕様書代わりになり、Go・Java・Rust のコードはならないのか](https://qiita.com/kokeshiM0chi/items/da035a2c4d20816e71bc)
- [おまけ3：プロパティベーステストと形式検証は何が違うのか](https://qiita.com/kokeshiM0chi/items/cd740986124ab15e0842)
- [おまけ4：Rust の例示テストと Lean の証明は何が違うのか](https://qiita.com/kokeshiM0chi/items/03e369530a19f241b307)
- [関連：Meta の code-proof と Leanified Hoare Logic ― Lean で「普通のコード」の正しさを確かめ、ソフトウェア開発を強化する](https://qiita.com/kokeshiM0chi/items/bd72e216f2b127e2b868)
- [関連：Lean は反例の「存在」を検知し、Z3 が「具体的に」探す ― オイラーの素数生成式と和の公式で試す](https://qiita.com/kokeshiM0chi/items/b2e9166124c9a71bd7c5)
:::

## はじめに

[第1回](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)では、
「ユーザ A はユーザ B のドキュメントを読めない・書き換えられない」という認可の仕様を Lean の定理として書き、
仕様を破る PR を `lake build` で落としました。

ただし第1回で検証したのは **Lean で書いた API のモデル** で、本番のコードではありませんでした。
記事の最後にも「モデルと本番コードが一致していることは別途保証が必要」と書きました。

第2回では、この差を詰めます。

- **Go で実際に動く API** を書く。ログインしたユーザごとに、自分のドキュメントにしか触れないリソース境界を持たせる
- その認可のコアを、**[go-lean](https://github.com/kokeshiM0chi/go-lean) で Go から Lean に自動変換** する
- 第1回の仕様を **そのまま再利用** して、変換された Go のコードが仕様を満たすことを証明する
- 仕様を破る PR を CI で落とす。**Go のテストは通るのに、証明で落ちる** 例も見せます

リポジトリ: https://github.com/kokeshiM0chi/lean-go-api-check

:::note warn
第1回と同じく、この例は **認証済みのユーザが前提** で、Lean で検証しているのは **認可（リソース境界）** です。
ログイン（認証）は HTTP 層で普通に実装していて、Lean の検証の対象外です。
:::

## Go のコードを Lean で検査する3つの方法

前回の記事のあと、Go の API を Lean で検査する方法を整理しました。

| 方法 | 内容 | 弱いところ |
| --- | --- | --- |
| ① 手で Lean に書き写す | Go の実装を人（や LLM）が Lean に翻訳して証明する | 翻訳が Go と同じ動きか分からない。書き写すときに意図を汲んでバグを消してしまうことがある |
| ② 本番の出力を Lean の判定役で検査する | Lean で証明済みの判定関数を作り、本番 API のレスポンスをテストで検査する（[エムスリーさんの記事](https://www.m3tech.blog/entry/lean-api-verification) の方式） | 保証できるのはテストした入力の範囲まで |
| ③ **ツールで Lean に変換して証明する** | Go のコードを機械的に Lean に変換し、すべての入力について証明する | 変換ツールが Go の意味を保っていることを信頼する必要がある |

今回は ③ を、go-lean を使って試します。

## go-lean とは

go-lean は、Go の関数を Lean のモデルに変換し、Go のコメントに書いた「法則」（law）を Lean で証明するためのツールです。
README のキャッチコピーは **"Write the logic in Go. Prove its properties in Lean."** です。

- Go の AST と型検査の結果（`go/types`）を読み込み、構文に沿って Lean のコードを生成します
- 変換できるのは **Go のサブセット** だけです。今のところ slice、map、ポインタ、interface、複数戻り値、普通の `for` ループは使えません。その代わりに、`lean.List`、`lean.Option`、`lean.FoldList` などの型と関数が用意されています
- Go のコメントに `//golean:verify 名前 : 命題` と書くと、それが Lean の命題になり、証明のひな形が生成されます

そのため、**認可の判断をする部分だけ** を go-lean のサブセットで書き、HTTP やログインは普通の Go で書く、という分け方をします。
go-lean のドキュメントでも、このように「モデルにする部分を別パッケージに分け、境界で値を渡す」書き方が勧められています。

## 構成

```
lean-go-api-check/
├── authz/                  # 認可のコア（go-lean のサブセットの Go）
│   ├── model.go            # 型（User, Document, Request, Response ...）
│   ├── handler.go          # Handle: API の本体
│   ├── spec.go             # 仕様の法則（//golean:verify）
│   ├── authz.lean          # go-lean が生成した Lean モデル
│   ├── authz_proofs.lean   # 証明（手書き）
│   └── authz_verify.lean   # go-lean が生成する検査（sorry や独自の公理がないか）
├── spec/AuthzGeneric.lean  # 認可の仕様の一般形（第1回の仕様とつなぐ）
├── internal/store/         # インメモリ DB。読み書きは必ず authz.Handle を通る
├── server/                 # HTTP の API（ログイン、HTTP と authz の型の変換）
└── third_party/lean-sample # 第1回のリポジトリ（git サブモジュール）
```

## 認可のコアを go-lean のサブセットで書く

### 型

```go:authz/model.go
//golean:generate:enum Request { GetDoc default, ListMyDocs, UpdateDoc }
//golean:generate:enum Response { Failure default, DocFound, DocList, Updated }
//golean:verify:import AuthzGeneric
package authz

type UserID int64
type DocID int64

// User は認証済みのログインユーザ。
type User struct {
	ID   UserID
	Name string
}

type Document struct {
	ID    DocID
	Owner UserID
	Title string
	Body  string
}

// GetDoc は GET /docs/:id
type GetDoc struct{ ID DocID }

// ListMyDocs は GET /me/docs
type ListMyDocs struct{}

// UpdateDoc は PUT /docs/:id
type UpdateDoc struct {
	ID   DocID
	Body string
}

type Failure struct{ Code ErrorCode }
type DocFound struct{ Doc Document }
type DocList struct{ Docs lean.List[Document] }
type Updated struct{}

// Result はレスポンスと、更新後の DB。
type Result struct {
	Response Response
	DB       lean.List[Document]
}
```

`//golean:generate:enum` を書くと、go-lean が `Request` と `Response` を **列挙型（Lean の帰納型）** として生成します。
Go では、`req.Case()` に対する型 switch で場合分けします。

### API の本体

slice の代わりに `lean.List`、`for` ループの代わりに `lean.FoldList` を使います。
ループの各ステップは名前付きの関数にし、ループで持ち回る値は構造体（state）に入れます。

```go:authz/handler.go
// ---- listDocsOf: 指定した所有者のドキュメントを集める ----

type ownedState struct {
	Owner UserID
	Out   lean.List[Document]
}

func ownedStep(d Document, s ownedState) ownedState {
	if d.Owner == s.Owner {
		return ownedState{Owner: s.Owner, Out: lean.Cons(d, s.Out)}
	}
	return s
}

func listDocsOf(db lean.List[Document], owner UserID) lean.List[Document] {
	return reverse(lean.FoldList(db, ownedState{Owner: owner, Out: lean.Nil[Document]()}, ownedStep).Out)
}

// ---- updateBody: 指定 ID の、指定した所有者のドキュメントだけ本文を書き換える ----

func updateStep(d Document, s updateState) updateState {
	// ID が同じでも、自分のドキュメントだけを書き換える
	if d.ID == s.ID && d.Owner == s.Owner {
		next := Document{ID: d.ID, Owner: d.Owner, Title: d.Title, Body: s.Body}
		return updateState{ID: s.ID, Owner: s.Owner, Body: s.Body, Out: lean.Cons(next, s.Out)}
	}
	return updateState{ID: s.ID, Owner: s.Owner, Body: s.Body, Out: lean.Cons(d, s.Out)}
}

// Handle は認証済みのユーザ u からのリクエストを処理し、レスポンスと更新後の DB を返す。
func Handle(db lean.List[Document], u User, req Request) Result {
	switch r := req.Case().(type) {
	case GetDoc:
		found := findDoc(db, r.ID)
		if !found.IsSome() {
			return failure(NotFound, db)
		}
		d := found.UnwrapOr(Document{ID: 0, Owner: 0, Title: "", Body: ""})
		if d.Owner != u.ID {
			return failure(Forbidden, db)
		}
		return Result{Response: NewResponseDocFound(DocFound{Doc: d}), DB: db}
	case ListMyDocs:
		return Result{Response: NewResponseDocList(DocList{Docs: listDocsOf(db, u.ID)}), DB: db}
	case UpdateDoc:
		found := findDoc(db, r.ID)
		if !found.IsSome() {
			return failure(NotFound, db)
		}
		d := found.UnwrapOr(Document{ID: 0, Owner: 0, Title: "", Body: ""})
		if d.Owner != u.ID {
			return failure(Forbidden, db)
		}
		return Result{Response: NewResponseUpdated(Updated{}), DB: updateBody(db, u.ID, r.ID, r.Body)}
	}
	return failure(NotFound, db)
}
```

普通の Go と比べると少し窮屈です。それでも、`switch`、`if`、早期 `return` はそのまま書けるので、読めないコードにはなりません。

### go-lean で Lean に変換する

```sh
go tool go-lean generate ./authz    # enum の Go コード（lean.gen.go）を生成
go tool go-lean transpile ./authz   # Lean のモデル（authz.lean）を生成
```

生成された Lean の一部です（名前空間を省略し、読みやすく整形しています）。

```lean:authz/authz.lean（抜粋）
structure «Document» where
  «field:ID» : Int64
  «field:Owner» : Int64
  «field:Title» : List UInt8
  «field:Body» : List UInt8

inductive «Request» where
  | «GetDoc» (payload : «GetDoc»)
  | «ListMyDocs» (payload : «ListMyDocs»)
  | «UpdateDoc» (payload : «UpdateDoc»)

def «ownedStep» (d : «Document») (s : «ownedState») : «ownedState» :=
  if decide (d.«field:Owner» = s.«field:Owner») then
    «ownedState».mk s.«field:Owner» (List.cons d s.«field:Out»)
  else s

def «listDocsOf» (db : List «Document») (owner : Int64) : List «Document» :=
  «reverse» (fold.list «ownedStep» db («ownedState».mk owner [])).«field:Out»
```

- Go の `int64` は Lean の `Int64`（64 ビットの機械整数）、`string` はバイト列（`List UInt8`）になります
- `lean.FoldList` は `List.foldl`、型 switch は `match` になります

## 第1回の仕様を再利用する

第1回の仕様は、第1回の Lean の型（`SpecDemo.Auth.Document` など）に固定して書いていました。
go-lean が生成した型は別物なので、そのままでは使えません。

そこで、型を引数にとる **一般形** の仕様を書き、
**第1回の仕様が、一般形を第1回の型に当てはめたものと定義上同じ** であることを `rfl` で示しました。
第1回のリポジトリは git サブモジュールとして取り込んでいます。

```lean:spec/AuthzGeneric.lean
import SpecDemo.Auth.Spec   -- 第1回の仕様（サブモジュール）

namespace AuthzGeneric

variable {Doc User Req Resp Uid : Type}

/-- 機密性: レスポンスに含まれるドキュメントはすべて、リクエストしたユーザのもの -/
def Confidentiality (owner : Doc → Uid) (uid : User → Uid) (exposed : Resp → List Doc)
    (handle : List Doc → User → Req → Resp × List Doc) : Prop :=
  ∀ db u req, ∀ d ∈ exposed (handle db u req).1, owner d = uid u

/-- 完全性: 他人のドキュメントは、変更も削除もされずに DB に残る -/
def Integrity (owner : Doc → Uid) (uid : User → Uid)
    (handle : List Doc → User → Req → Resp × List Doc) : Prop :=
  ∀ db u req, ∀ d ∈ db, owner d ≠ uid u → d ∈ (handle db u req).2

/-- 第1回の機密性は、一般形を第1回の型に当てはめたもの -/
theorem confidentiality_eq (h : SpecDemo.Auth.Handler) :
    SpecDemo.Auth.Confidentiality h
      = Confidentiality SpecDemo.Auth.Document.owner SpecDemo.Auth.User.id
          SpecDemo.Auth.Response.exposed h := rfl
```

この一般形を、go-lean の法則として Go のコメントに書きます。

```go:authz/spec.go
// Exposed はレスポンスでユーザに見えるドキュメントを返します。
//
//golean:verify confidentiality : AuthzGeneric.Confidentiality
//golean:verify+   (fun (d : Document) => d.«field:Owner») (fun (u : User) => u.«field:ID») Exposed
//golean:verify+   (fun db u req => ((Handle db u req).«field:Response», (Handle db u req).«field:DB»))
//golean:verify integrity : AuthzGeneric.Integrity
//golean:verify+   (fun (d : Document) => d.«field:Owner») (fun (u : User) => u.«field:ID»)
//golean:verify+   (fun db u req => ((Handle db u req).«field:Response», (Handle db u req).«field:DB»))
func Exposed(r Response) lean.List[Document] {
	switch v := r.Case().(type) {
	case Failure:
		return lean.Nil[Document]()
	case DocFound:
		return lean.Cons(v.Doc, lean.Nil[Document]())
	case DocList:
		return v.Docs
	case Updated:
		return lean.Nil[Document]()
	}
	return lean.Nil[Document]()
}
```

「レスポンスでユーザに見えるドキュメント」を表す `Exposed` も Go で書きました。
第1回では、`Response` の全種類をワイルドカードなしで列挙することで、新しいレスポンスの種類経由の漏洩を防ぎました。
go-lean は enum の型 switch で **列挙漏れをエラーにする** ので、同じ性質が自動的に保たれます。

## 証明する

`go tool go-lean transpile` は、法則ごとに証明のひな形（`sorry`）を `authz_proofs.lean` に生成します。それを埋めます。

方針は第1回と同じです。違うのは、Go のループが `List.foldl` になっている点です。
そこで、**各ループが何をしているか** を補題で示し、`simp` に渡します。

```lean:authz/authz_proofs.lean（抜粋）
/-- `ownedStep` のループは `filter`（逆順に積まれる） -/
@[simp] theorem owned_out (l : List Document) (s : «ownedState») :
    (l.foldl (fun s i => «ownedStep» i s) s).«field:Out»
      = (l.filter (fun x => decide (x.«field:Owner» = s.«field:Owner»))).reverse ++ s.«field:Out» := by
  induction l generalizing s with
  | nil => simp
  | cons x xs ih =>
    simp only [List.foldl]; rw [ih, ownedStep_eq]
    by_cases hx : x.«field:Owner» = s.«field:Owner» <;> simp [hx, List.filter]

/-- `updateStep` のループは `map`（逆順に積まれる） -/
@[simp] theorem update_out (l : List Document) (s : «updateState») :
    (l.foldl (fun s i => «updateStep» i s) s).«field:Out»
      = (l.map fun x => if x.«field:ID» = s.«field:ID» ∧ x.«field:Owner» = s.«field:Owner» then
          { x with «field:Body» := s.«field:Body» } else x).reverse ++ s.«field:Out» := by
  ...

theorem «confidentiality» : Laws.«confidentiality» := by
  intro db u req d hd
  cases req <;> unfold_handle <;> (repeat' split at hd) <;> simp_all [«Exposed»]

theorem «integrity» : Laws.«integrity» := by
  intro db u req d hd hne
  cases req <;> unfold_handle <;> (repeat' split) <;> simp_all
  all_goals exact ⟨d, hd, by simp [hne]⟩
```

`unfold_handle` は、`Handle` から呼ばれる関数を展開し、ループの補題を適用する自作のタクティクです。
`cases req` でリクエストの種類ごとに場合分けしたあとは、どの種類も同じ手順で処理します。
そのため、**エンドポイントが増えても証明を書き足す必要はなく、認可が抜けたエンドポイントでだけ失敗します**。

```console
$ go tool go-lean verify ./authz
Build completed successfully (14 jobs).
```

`go-lean verify` は証明をビルドするだけでなく、証明が `sorry` や独自の公理に頼っていないことも検査します。
第1回で自作した `#assert_trusted` に相当する検査が、最初から用意されています。

## HTTP の API

`server/` は普通の Go です。やっていることは3つだけです。

1. **認証**: `POST /login` でトークンを発行し、`Authorization: Bearer` のトークンからログインユーザを特定する
2. **変換**: パスパラメータや JSON を `authz.Request` にし、`authz.Response` を HTTP のレスポンスにする
3. **呼び出し**: `store.Do(user, req)` を呼ぶ

たとえば `GET /docs/:id` のハンドラは、ID を読んで `store.Do` を呼び、結果を返すだけです。

```go:server/server.go（抜粋）
render(c, s.store.Do(currentUser(c), authz.NewRequestGetDoc(authz.GetDoc{ID: id})))
```

ここで大事なのは、**HTTP 層が DB に直接触れない** ことです。
DB は `internal/store` の外からは見えないフィールドに入れていて、読み書きは必ず `Do` を通ります。
`Do` は検証済みの `authz.Handle` だけを呼びます。

```go:internal/store/store.go
type Store struct {
	mu sync.Mutex
	db lean.List[authz.Document]   // パッケージの外からは触れない
}

// Do は認証済みのユーザ u のリクエストを authz.Handle で処理し、DB を更新します。
func (s *Store) Do(u authz.User, req authz.Request) authz.Response {
	s.mu.Lock()
	defer s.mu.Unlock()
	result := authz.Handle(s.db, u, req)
	s.db = result.DB
	return result.Response
}
```

こうしておくと、HTTP のハンドラに認可のロジックを書く（そして書き忘れる）ことが、構造的にできなくなります。

### 動かしてみる

alice（ID 1）はドキュメント 1 と 2 を、bob（ID 2）はドキュメント 3 を持っています。

```console
$ go run ./cmd/server &
$ TOKEN=$(curl -s -X POST localhost:8080/login -d '{"name":"alice","password":"alice-pass"}' | jq -r .token)

$ curl -s localhost:8080/me/docs -H "Authorization: Bearer $TOKEN"
{"docs":[{"id":1,"owner":1,"title":"alice の日記","body":"今日は Lean を書いた"},{"id":2,"owner":1,"title":"alice のメモ","body":"go-lean を試す"}]}

$ curl -s localhost:8080/docs/3 -H "Authorization: Bearer $TOKEN"          # bob の文書
{"error":"forbidden"}                                                      # 403

$ curl -s -X PUT localhost:8080/docs/3 -H "Authorization: Bearer $TOKEN" -d '{"body":"書き換えた"}'
{"error":"forbidden"}                                                      # 403

$ curl -s localhost:8080/me/docs                                           # ログインなし
{"error":"login required"}                                                 # 401
```

## 仕様違反の PR を落とす

CI では、生成ファイルが最新であることを確かめたうえで、証明と Go のテストを実行します。

```yaml:.github/workflows/ci.yml（抜粋）
      - name: Generated Go and Lean files are up to date
        run: |
          go tool go-lean generate ./authz
          go tool go-lean transpile ./authz
          git diff --exit-code
      - name: Prove the authorization spec (go-lean verify)
        run: go tool go-lean verify ./authz
      - name: Go tests
        run: go test ./...
```

PR を想定したブランチを3つ用意しました。結果は次のとおりです。

| ブランチ | 変更内容 | Go のテスト | Lean の証明 |
| --- | --- | --- | --- |
| `pr/list-user-docs` | `GET /users/:userId/docs` を追加 | ✅ 通る | ❌ 落ちる（IDOR） |
| `pr/update-trust-request-owner` | 更新時にリクエストボディの `owner` を信用 | ✅ 通る | ❌ 落ちる（mass assignment） |
| `pr/get-hide-existence` | 他人のドキュメントに 404 を返して存在を隠す | ✅ 通る | ✅ 通る |

**どの PR も Go のテストは通ります。** 仕様違反を見つけているのは Lean の証明です。

### PR ①：ユーザ別一覧 API を追加 → ❌ IDOR

チーム機能のために、ユーザ ID を指定してドキュメント一覧を返すエンドポイントを追加する PR です。

```diff_go:authz/handler.go
 	case ListMyDocs:
 		return Result{Response: NewResponseDocList(DocList{Docs: listDocsOf(db, u.ID)}), DB: db}
+	case ListUserDocs:
+		return Result{Response: NewResponseDocList(DocList{Docs: listDocsOf(db, r.Owner)}), DB: db}
```

既存の `listDocsOf` を使い回していて、コードとしては自然です。既存のテストには新しいエンドポイントの入力が含まれていないので、テストは通ります。

```console
$ go test ./...
ok  	github.com/kokeshiM0chi/lean-go-api-check/server	0.383s

$ go tool go-lean verify ./authz
error: authz/authz_proofs.lean:62:54: unsolved goals
case ListUserDocs
db : List Document
u : User
d : Document
payload✝ : ListUserDocs
hd : d ∈ db ∧ d.«field:Owner» = payload✝.«field:Owner»
⊢ payload✝.«field:Owner» = u.«field:ID»
error: build failed
```

第1回とまったく同じ形のエラーです。

- `case ListUserDocs`：問題のエンドポイント
- `hd`：返したドキュメント `d` は、URL で指定された `owner` のもの
- `⊢`：示すべきこと（指定された `owner` がログインユーザ本人であること）

**Go のコードを Lean に書き写したわけではなく、go-lean が自動で変換した** ので、
「書き写すときに意図を汲んで、所有者のチェックを補ってしまう」心配はありません。

### PR ②：更新時に送られてきた owner を信用 → ❌ mass assignment

共同編集のために、更新リクエストに `owner` を持たせ、その `owner` で権限を確かめるように変えた PR です。

```diff_go:authz/handler.go
-		if d.Owner != u.ID {
+		if d.Owner != r.Owner {
 			return failure(Forbidden, db)
 		}
-		return Result{Response: NewResponseUpdated(Updated{}), DB: updateBody(db, u.ID, r.ID, r.Body)}
+		return Result{Response: NewResponseUpdated(Updated{}), DB: updateBody(db, r.Owner, r.ID, r.Body)}
```

PR の作者はテストも直していて（自分の文書を更新するテストで `"owner": 1` を送る）、テストは通ります。
しかし、クライアントが `"owner": 2` を送れば、bob の文書を書き換えられます。

```console
$ go tool go-lean verify ./authz
error: authz/authz_proofs.lean:69:26: unsolved goals
db : List Document
u : User
d : Document
hd : d ∈ db
payload✝ : UpdateDoc
hne : ¬d.«field:Owner» = u.«field:ID»
...
⊢ d.«field:ID» = payload✝.«field:ID» →
    d.«field:Owner» = payload✝.«field:Owner» →
      { «field:ID» := payload✝.«field:ID», «field:Owner» := payload✝.«field:Owner», «field:Title» := d.«field:Title»,
          «field:Body» := payload✝.«field:Body» } =
        d
error: build failed
```

`hne`（`d` はログインユーザのものではない）なのに、
「ID とリクエストの `owner` が一致すれば、`d` の本文が書き換わる」というゴールが残っています。
**他人の文書が、リクエストの内容しだいで書き換わる** ことを示しています。

### PR ③：他人の文書に 404 を返す → ✅

他人のドキュメントに 403（Forbidden）を返すと、「その ID の文書が存在する」ことが漏れます。
そこで 404 を返すように変える PR です。

```diff_go:authz/handler.go
 		if d.Owner != u.ID {
-			return failure(Forbidden, db)
+			// 他人のドキュメントは「存在しない」ことにして、存在自体を漏らさない
+			return failure(NotFound, db)
 		}
```

仕様（機密性と完全性）は守られているので、**証明はそのまま通ります**。
ステータスコードは仕様の外なので、その変化は Go のテストで確かめています（テストの期待値も 404 に変更）。

## 人間と AI エージェントの役割分担

AI エージェントがコードを書き、PR を出すことが当たり前になってきました。
そこで問題になるのが、**人間はどこまで責任を負うのか、人間と AI はどう役割を分けるのか** です。

O'Reilly でも、この問いが繰り返し取り上げられています。
2026年11月刊行の書籍 [Agentic Reliability Engineering](https://www.oreilly.com/library/view/agentic-reliability-engineering/0642572294809/)（David Jambor 著）は、
紹介ページによると、SRE やプラットフォームエンジニア向けに、エージェントが「機械の速さで」安全に動くシステムを設計するための枠組みを扱っていて、
**意図に基づく信頼性の境界（intent-driven reliability boundaries）** の設計や、**エージェントによるインシデント対応** を学習目標に挙げています。
O'Reilly Radar の記事も、同じ方向の議論をしています。

- [Own the outer loop](https://www.oreilly.com/radar/own-the-outer-loop/)：エージェントは内側のループで作業し、人間は外側の境界での判断を持つ。仕事をエージェントに委ねても、その仕事の責任は委ねた人間にある
- [From Capabilities to Responsibilities](https://stackoverflow.blog/2026/06/19/dispatches-from-o-reilly-from-capabilities-to-responsibilities/)（Stack Overflow Blog による紹介）：人間がすべてを承認する方式は、量が増えると形だけになる。人間はポリシーを設計し、実行環境がそれを強制し、例外だけを人間に上げる（Governance by Exception）

Lean の仕様は、この **「人間が設計し、機械が強制するポリシー」** として使えます。
第2回の構成に当てはめると、役割は次のように分かれます。

| 役割 | 担当 | やること |
| --- | --- | --- |
| ドメインルールを決め、責任を持つ | **人間**（仕様のオーナー） | 「ログインユーザは自分のドキュメントにしか触れない」という仕様を Lean で書く。仕様の変更を承認する |
| 実装し、証明を通す | **AI エージェント**（または開発者） | Go のコードを書き、`go-lean verify` が通るまで直す |
| 仕様を守っているかを判定する | **Lean**（`go-lean verify`） | 既存の API も **新しく追加した API も**、すべての入力について仕様を満たすかを判定する |
| ズルを防ぎ、マージを止める | **CI** | `sorry` や独自の公理、生成ファイルのずれを弾く。証明が落ちた PR はマージさせない |
| 仕様の外側を確かめる | **人間**（テストとレビュー） | API として妥当か（ステータスコードなど）、ログインや HTTP の変換が正しいか |

### エージェントが変えられないもの

エージェントの PR で証明が落ちたとき、エージェントが取れる手は2つです。

1. **コードを直す**：Lean のエラーは「どのリクエストで、何が示せないか」を具体的に示します（`case ListUserDocs`、`⊢ owner = u.ID`）。エージェントにとっても、そのまま修正の手がかりになります
2. **仕様の変更を人間に提案する**：「共有機能のために、他人の文書を見せたい」のように、仕様そのものを変える必要がある場合です

**仕様を弱めて証明を通す、という手は取れません。** 仕様のファイルは CODEOWNERS で保護されていて、変更には人間の承認が要るからです。
ここが、エージェントの自律性と人間の責任の **境界** になります。

### 人間が見るのは「例外」だけ

この分担では、人間がすべての PR のすべての行を読む必要はありません。

| PR | 人間が見ること |
| --- | --- |
| 仕様を守る PR（PR ③ など） | API として妥当か、検証の外側に変更がないか。認可が守られているかは見なくてよい |
| 証明が落ちた PR（PR ①、PR ②） | 原則として見なくてよい。マージできないので、エージェントが直すか、仕様の変更を提案してくる |
| 仕様を変える PR | **ここに集中する。** ドメインルールの変更として、その意味と影響を判断する |

さらに、`internal/store` で DB に `authz.Handle` 経由でしか触れない構造にしているので、
「検証の外側」は HTTP の入出力の変換とログインだけに限られます。
**人間が責任を持つ範囲を、構造と仕様で小さく、はっきりさせている** のがポイントです。

## 注意点・限界

- **go-lean の変換を信頼しています。** go-lean は Go の AST と型情報から構文に沿って Lean を生成しますが、
  「生成された Lean が Go と同じ動きをする」という意味保存の定理はまだありません（go-lean のロードマップで長期目標とされています）。
  手で書き写す方法よりは信頼できますが、ゼロではありません。
- **検証しているのは `authz` パッケージだけです。** ログイン、トークンの管理、HTTP と型の変換は普通の Go で、テストで確かめています。
  HTTP 層が DB に直接触れない構造（`internal/store`）にすることで、認可を迂回しにくくしています。
- **書き方に制約があります。** slice や `for` ループの代わりに `lean.List` と `lean.FoldList` を使うなど、普通の Go より窮屈です。
  slice、map、ポインタ、interface、複数戻り値などへの対応を go-lean に足せないか、別途試しています。
- **ループの補題は手で書く必要があります。** `owned_out` や `update_out` のように、ループが何をしているかの補題は自分で証明します。
  ただし、一度書けば、ループの条件が変わっても使い回せます。

## まとめ

- 認可の判断をする部分だけを go-lean のサブセットで書き、HTTP の API から呼び出した
- go-lean で Go を Lean に **自動変換** し、第1回の仕様（の一般形）を満たすことを証明した
- エンドポイントを追加して IDOR を作り込んだ PR と、mass assignment を作り込んだ PR は、**Go のテストは通るが、Lean の証明で落ちた**
- 仕様を守るセキュリティ改善の PR は、証明を変えずに通った
- **人間がドメインルール（仕様）を持ち、AI エージェントが実装し、Lean が判定する。** 人間は仕様の変更と、仕様の外側だけに責任を集中できる

第1回の「Lean のモデルを検証する」から一歩進んで、**実際に動く Go のコードそのもの** の認可を、すべての入力について保証できました。

## 次回予告：ドメインルールで障害を調査するエージェント

今回の仕様は、PR を止めるためだけのものではありません。
「ログインユーザは自分のドキュメントにしか触れない」という **ドメインルールを、機械が判定できる形で持っている** ことに価値があります。

次回は、この Lean のドメインルールを使って **障害調査を行うエージェント** を作ってみる予定です。
『Agentic Reliability Engineering』が挙げる「エージェントによるインシデント対応」を、
人間が決めた **検証可能なドメインルール** を境界にして実現できるかを試します。
たとえば「他人の文書が見えた」という報告があったときに、エージェントがログや DB の状態を集め、
どのルールが破られたのか、どのリクエストで破られたのかを Lean の判定で絞り込む、という流れです。
ここでも、ルールを決めるのは人間、調査するのはエージェント、判定するのは Lean、という分担を保ちます。

## 参考文献

- David Jambor, [*Agentic Reliability Engineering: Building Agentic Systems That Think, Adapt, and Recover*](https://www.oreilly.com/library/view/agentic-reliability-engineering/0642572294809/), O'Reilly Media, 2026
- [Own the outer loop](https://www.oreilly.com/radar/own-the-outer-loop/), O'Reilly Radar
- [Dispatches from O'Reilly: From capabilities to responsibilities](https://stackoverflow.blog/2026/06/19/dispatches-from-o-reilly-from-capabilities-to-responsibilities/), Stack Overflow Blog, 2026
- [go-lean](https://github.com/kokeshiM0chi/go-lean)（[fork 元](https://github.com/frederik-jatzkowski/go-lean)）
- [LeanでAPIを検証する仕組み](https://www.m3tech.blog/entry/lean-api-verification), エムスリーテックブログ, 2026
- [Lean で仕様違反を検出する #1 仕様を破る PR を Lean 4 で落とす](https://qiita.com/kokeshiM0chi/items/31b6ab313e5b738b24d1)（連載第1回）
