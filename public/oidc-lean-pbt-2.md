---
title: 第2回 redirect_uri の完全一致と、オープンリダイレクト ― Lean と PBT で確かめる OIDC ログイン
tags:
  - OIDC
  - OAuth
  - Security
  - lean4
  - Go
private: false
updated_at: '2026-12-20T17:22:01+09:00'
id: 760999e1e4bc1d580fa9
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean と PBT で確かめる OIDC ログイン」**

1. [第1回 認証と認可、OIDC のログインの全体像](https://qiita.com/kokeshiM0chi/items/277c399a1b5b936cb0fb)
2. **第2回 redirect_uri の完全一致と、オープンリダイレクト（この記事）**
3. [第3回 PKCE で認可コードの横取りを防ぐ](https://qiita.com/kokeshiM0chi/items/a186550b805d3ee97a2f)
4. [第4回 マルチログインと mix-up 攻撃：state と iss](https://qiita.com/kokeshiM0chi/items/a72a36c14055d62977ca)
:::

## はじめに

第 1 回では、OIDC の認可コードフローの全体像と、この連載の進め方（Lean で仕様を証明し、Go の実装を PBT で仕様と比べる）を説明しました。第 2 回は、OP が認可リクエストで最初に確かめる **`redirect_uri`** を扱います。

- `redirect_uri` を確かめないと、何が起きるのか（オープンリダイレクト）
- なぜ「完全一致」なのか、なぜループバックだけはポート番号の違いを許すのか
- そのルールを Lean でどう書き、何を証明したのか
- Go の実装を PBT でどう確かめるのか。生成器の作り方で、バグを見つけられる割合がどう変わったか

サンプルコード: https://github.com/kokeshiM0chi/oidc-login-lean-pbt

## redirect_uri とオープンリダイレクト

認可コードフローでは、ユーザーが OP でログインしたあと、OP は **`redirect_uri` に認可コードを付けて** ブラウザをリダイレクトします（第 1 回の図の手順 6）。

```
https://app.example.com/callback?code=SplxlOBeZQQYbYS6WxSbIA&state=xyz&iss=...
```

`redirect_uri` は認可リクエストのパラメータなので、**誰でも好きな値を書けます**。OP が何も確かめずにリダイレクトすると、攻撃者は次のようにして認可コードを手に入れられます。

1. 攻撃者が、`redirect_uri=https://evil.example/collect` にした認可リクエストの URL を作り、ユーザーに踏ませる
2. ユーザーは本物の OP の画面でログインする（画面は本物なので気づきにくい）
3. OP が `https://evil.example/collect?code=...` にリダイレクトし、**認可コードが攻撃者のサーバーに届く**

これが OAuth / OIDC での **オープンリダイレクト** の問題です。そこで OP は、クライアントごとに `redirect_uri` を **事前に登録** させ、認可リクエストの `redirect_uri` が登録済みのものかを確かめます。

## なぜ「完全一致」なのか

「登録済みのものか」の比べ方が甘いと、意味がありません。例えば **前方一致**（登録済みの URI で始まれば受け付ける）で比べたとします。

| 登録済みの URI | リクエストの redirect_uri | 前方一致 | 実際の送り先 |
| --- | --- | --- | --- |
| `https://app.example.com` | `https://app.example.com.evil.example/callback` | **受け付ける** | ホスト `app.example.com.evil.example`（攻撃者のドメイン） |
| `https://app.example.com` | `https://app.example.com@evil.example/callback` | **受け付ける** | ホスト `evil.example`（`app.example.com` はユーザー名として扱われる） |
| `https://app.example.com/callback` | `https://app.example.com/callback/../redirect?to=https://evil.example` | **受け付ける** | アプリの `/redirect`。アプリに「指定した URL へ飛ばす」ページがあれば、そこから攻撃者のサーバーへ |

ワイルドカードやパターンでの比較も、同じように抜け道を作りがちです。そのため、OAuth 2.0 のセキュリティの指針（RFC 9700）は、`redirect_uri` を **文字列の完全一致** で比べることを求めています。例外は 1 つだけで、ネイティブアプリのループバックの URI でのポート番号です。

## ループバックの例外

デスクトップアプリやコマンドラインツールが OIDC でログインするときは、自分のパソコンの中で一時的に HTTP サーバーを立て、そこにリダイレクトしてもらう方法がよく使われます（RFC 8252 7.3）。

```
http://127.0.0.1:51234/callback
```

このポート番号は、起動するたびに空いているものを OS から借りるので、事前には決まりません。そこで RFC 8252 は、**ループバックの IP アドレスの redirect_uri では、リクエストのときに任意のポート番号を付けてよい** としています。登録はポートなしで `http://127.0.0.1/callback` のように行います。

ループバックのアドレスに届く通信は、そのパソコンの外に出ないので、ポート番号が違っても認可コードが別のホストに送られることはありません。ただし、**「ポート番号だけが違う」** ことを正しく確かめる必要があります。例えば `http://127.0.0.1:80@evil.example/callback` は、`127.0.0.1:80` の部分がユーザー名とパスワード（userinfo）として解釈され、実際の送り先は `evil.example` です。

この連載のサンプルでは、ルールを次のように決めました。

- 登録済みの URI と **文字の並びとして完全一致** するときは受け付ける
- 登録済みの URI が `http://127.0.0.1` で始まるときは、リクエストの URI が `http://127.0.0.1:<数字1文字以上>` の後ろに **空か `/` で始まる残り** が続く形で、ポート部分を取り除くと登録済みの URI と一致すれば受け付ける
- それ以外は受け付けない

RFC 8252 は IPv6 のループバック `[::1]` も認めていますが、サンプルでは簡単にするため `127.0.0.1` だけを扱います。

## Lean で仕様を書く

このルールを Lean で書いたのが `spec/Spec/Redirect.lean` です。URI はパースせず、**文字の並び（`List Char`）** として扱います。

```lean:spec/Spec/Redirect.lean
/-!
# redirect_uri の検証

- 登録済みの URI と **完全一致** するときだけ受け付ける（OAuth 2.1、RFC 9700 4.1.3）。
- 例外: ループバック `http://127.0.0.1` の URI は、ポート番号だけ違ってもよい（RFC 8252 7.3）。
  登録は `http://127.0.0.1/callback` のようにポートなしで行い、
  リクエストでは `http://127.0.0.1:51234/callback` のように任意のポートを付けられる。

URI はパースせず、文字の並びとして扱う。
-/

namespace Spec

/-- ループバックの URI の先頭。 -/
def loopback : List Char := "http://127.0.0.1".toList

/-- 先頭の数字を 0 文字以上取り除く。 -/
def dropDigits : List Char → List Char
  | c :: t => if c.isDigit then dropDigits t else c :: t
  | [] => []

/-- パスの始まりとして正しいか: 空か、`/` で始まる。 -/
def pathStart (r : List Char) : Bool :=
  r.isEmpty || r.head? == some '/'

/-- ポート番号（数字 1 文字以上）を取り除いた残り。残りがパスの始まりのときだけ `some`。 -/
def afterPort : List Char → Option (List Char)
  | c :: t => if c.isDigit && pathStart (dropDigits t) then some (dropDigits t) else none
  | [] => none

/-- ループバックの URI から、`:` とポート番号を取り除く。それ以外の URI はそのまま。 -/
def stripPort (u : List Char) : List Char :=
  if loopback.isPrefixOf u then
    let d := u.drop loopback.length
    if d.head? = some ':' then
      match afterPort d.tail with
      | some rest => loopback ++ rest
      | none => u
    else u
  else u

/-- redirect_uri を受け付けるか。 -/
def redirectAllowed (registered : List String) (u : String) : Bool :=
  registered.any fun r =>
    r.toList == u.toList || (loopback.isPrefixOf r.toList && stripPort u.toList == r.toList)

/-! ## 性質 -/

theorem stripPort_of_not_prefix (u : List Char) (h : loopback.isPrefixOf u = false) :
    stripPort u = u := by
  simp [stripPort, h]

/-- ループバック以外の URI は、登録済みの URI と完全一致しない限り受け付けない。
つまり、登録していないホストへリダイレクトさせることはできない。 -/
theorem redirect_exact_unless_loopback (registered : List String) (u : String)
    (hl : loopback.isPrefixOf u.toList = false)
    (h : redirectAllowed registered u = true) :
    ∃ r ∈ registered, r.toList = u.toList := by
  simp only [redirectAllowed, List.any_eq_true, Bool.or_eq_true, beq_iff_eq,
    Bool.and_eq_true, stripPort_of_not_prefix _ hl] at h
  obtain ⟨r, hr, h | ⟨_, h⟩⟩ := h
  · exact ⟨r, hr, h⟩
  · exact ⟨r, hr, h.symm⟩

theorem dropDigits_spec (t : List Char) :
    ∃ ds, t = ds ++ dropDigits t ∧ ∀ c ∈ ds, c.isDigit = true := by
  induction t with
  | nil => exact ⟨[], by simp [dropDigits], by simp⟩
  | cons c t ih =>
    by_cases hc : c.isDigit = true
    · obtain ⟨ds, h1, h2⟩ := ih
      refine ⟨c :: ds, ?_, ?_⟩
      · simp only [dropDigits, hc, ite_true, List.cons_append]
        exact congrArg _ h1
      · intro x hx
        simp only [List.mem_cons] at hx
        rcases hx with rfl | hx
        · exact hc
        · exact h2 x hx
    · exact ⟨[], by simp [dropDigits, hc], by simp⟩

theorem afterPort_spec (t rest : List Char) (h : afterPort t = some rest) :
    ∃ port, port ≠ [] ∧ (∀ c ∈ port, c.isDigit = true) ∧ t = port ++ rest ∧
      pathStart rest = true := by
  cases t with
  | nil => simp [afterPort] at h
  | cons c t' =>
    by_cases hb : (c.isDigit && pathStart (dropDigits t')) = true
    · simp only [afterPort, hb, ite_true, Option.some.injEq] at h
      subst h
      simp only [Bool.and_eq_true] at hb
      obtain ⟨ds, h1, h2⟩ := dropDigits_spec t'
      refine ⟨c :: ds, by simp, ?_, ?_, hb.2⟩
      · intro x hx
        simp only [List.mem_cons] at hx
        rcases hx with rfl | hx
        · exact hb.1
        · exact h2 x hx
      · rw [List.cons_append, ← h1]
    · simp [afterPort, hb] at h

/-- ループバックの URI でポートを取り除いたときは、
`http://127.0.0.1:<数字1文字以上><残り>` の形で、残りは空か `/` で始まる。 -/
theorem stripPort_changed (u : List Char) (h : stripPort u ≠ u) :
    ∃ port rest, port ≠ [] ∧ (∀ c ∈ port, c.isDigit = true) ∧ pathStart rest = true ∧
      u = loopback ++ ':' :: (port ++ rest) ∧ stripPort u = loopback ++ rest := by
  unfold stripPort at h ⊢
  by_cases hp : loopback.isPrefixOf u = true
  · have hu : loopback ++ u.drop loopback.length = u :=
      List.prefix_iff_eq_append.mp (List.isPrefixOf_iff_prefix.mp hp)
    rw [ite_eq_left hp] at h ⊢
    dsimp only at h ⊢
    revert h hu
    generalize u.drop loopback.length = d
    intro h hu
    by_cases hc : d.head? = some ':'
    · rw [ite_eq_left hc] at h ⊢
      have hd : d = ':' :: d.tail := by
        cases d with
        | nil => simp at hc
        | cons x t => simp at hc; subst hc; rfl
      cases ha : afterPort d.tail with
      | none => rw [ha] at h; exact absurd rfl h
      | some rest =>
        obtain ⟨port, h1, h2, h3, h4⟩ := afterPort_spec _ rest ha
        refine ⟨port, rest, h1, h2, h4, ?_, rfl⟩
        rw [← hu, hd, h3]
    · rw [ite_eq_right hc] at h; exact absurd rfl h
  · rw [ite_eq_right hp] at h; exact absurd rfl h

/-- 完全一致しないのに受け付けるのは、ループバックの URI のポート番号だけが違う場合に限る。
そのときも、ポートの後ろは空か `/` で始まる（`http://127.0.0.1:80@evil.com` などは受け付けない）。 -/
theorem redirect_loopback_port_only (registered : List String) (u : String)
    (h : redirectAllowed registered u = true)
    (hne : ∀ r ∈ registered, r.toList ≠ u.toList) :
    ∃ r ∈ registered, ∃ port rest, port ≠ [] ∧ (∀ c ∈ port, c.isDigit = true) ∧
      pathStart rest = true ∧
      u.toList = loopback ++ ':' :: (port ++ rest) ∧ r.toList = loopback ++ rest := by
  simp only [redirectAllowed, List.any_eq_true, Bool.or_eq_true, beq_iff_eq,
    Bool.and_eq_true] at h
  obtain ⟨r, hr, h | ⟨_, h⟩⟩ := h
  · exact absurd h (hne r hr)
  · have hch : stripPort u.toList ≠ u.toList := by
      rw [h]; exact hne r hr
    obtain ⟨port, rest, h1, h2, h3, h4, h5⟩ := stripPort_changed u.toList hch
    exact ⟨r, hr, port, rest, h1, h2, h3, h4, by rw [← h, h5]⟩

/-! ## 受け付けるべきものは受け付ける

上の 2 つの定理は「危ないものは受け付けない」側だけを言っている。
何も受け付けない検証でも満たしてしまうので、反対側も証明しておく。 -/

/-- 登録済みの URI そのものは受け付ける。 -/
theorem redirect_allows_registered (registered : List String) (r : String) (h : r ∈ registered) :
    redirectAllowed registered r = true := by
  simp only [redirectAllowed, List.any_eq_true, Bool.or_eq_true, beq_iff_eq]
  exact ⟨r, h, Or.inl rfl⟩

theorem dropDigits_append (ds rest : List Char) (hd : ∀ c ∈ ds, c.isDigit = true)
    (hr : pathStart rest = true) : dropDigits (ds ++ rest) = rest := by
  induction ds with
  | nil =>
    cases rest with
    | nil => rfl
    | cons c t =>
      simp only [pathStart, List.isEmpty_cons, List.head?_cons, Bool.false_or, beq_iff_eq,
        Option.some.injEq] at hr
      subst hr
      simp [dropDigits]
  | cons c ds ih =>
    simp only [List.mem_cons, forall_eq_or_imp] at hd
    simp only [List.cons_append, dropDigits, hd.1, ite_true]
    exact ih hd.2

/-- ループバックの URI として登録したものは、ポート番号（数字 1 文字以上）を付けても受け付ける。 -/
theorem redirect_allows_loopback_port (registered : List String) (r u : String)
    (port rest : List Char) (hreg : r ∈ registered)
    (hp : port ≠ []) (hd : ∀ c ∈ port, c.isDigit = true) (hrest : pathStart rest = true)
    (hr : r.toList = loopback ++ rest) (hu : u.toList = loopback ++ ':' :: (port ++ rest)) :
    redirectAllowed registered u = true := by
  have hpre : loopback.isPrefixOf r.toList = true := by
    rw [hr]; exact List.isPrefixOf_iff_prefix.mpr (List.prefix_append _ _)
  have hstrip : stripPort u.toList = r.toList := by
    obtain ⟨c, cs, rfl⟩ : ∃ c cs, port = c :: cs := by
      cases port with
      | nil => exact absurd rfl hp
      | cons c cs => exact ⟨c, cs, rfl⟩
    simp only [List.mem_cons, forall_eq_or_imp] at hd
    have hap : afterPort (c :: (cs ++ rest)) = some rest := by
      simp [afterPort, hd.1, dropDigits_append cs rest hd.2 hrest, hrest]
    have hpu : loopback.isPrefixOf u.toList = true := by
      rw [hu]; exact List.isPrefixOf_iff_prefix.mpr (List.prefix_append _ _)
    have hdrop : u.toList.drop loopback.length = ':' :: (c :: (cs ++ rest)) := by
      rw [hu]; simp
    unfold stripPort
    rw [ite_eq_left hpu]
    dsimp only
    rw [hdrop]
    simp [hap, hr]
  simp only [redirectAllowed, List.any_eq_true, Bool.or_eq_true, beq_iff_eq, Bool.and_eq_true]
  exact ⟨r, hreg, Or.inr ⟨hpre, hstrip⟩⟩

end Spec
```

### 定義

| 定義 | 意味 |
| --- | --- |
| `loopback` | `http://127.0.0.1` という文字の並び |
| `dropDigits` | 先頭の数字を取り除く |
| `pathStart` | 空か `/` で始まるか |
| `afterPort` | ポート番号（数字 1 文字以上）を取り除いた残り。残りが `pathStart` を満たすときだけ `some` |
| `stripPort` | `http://127.0.0.1:` で始まり、ポート番号の後ろが `pathStart` を満たすときだけ、`:<ポート番号>` を取り除く。それ以外はそのまま |
| `redirectAllowed` | 登録済みのどれかと完全一致するか、登録済みのループバックの URI と `stripPort` した結果が一致すれば `true` |

### 定理

証明したのは、**危ないものは受け付けない** 側の 2 つと、**受け付けるべきものは受け付ける** 側の 2 つです。

| 定理 | 言っていること |
| --- | --- |
| `redirect_exact_unless_loopback` | `http://127.0.0.1` で始まらない URI は、登録済みのどれかと完全一致しない限り受け付けない。つまり、登録していないホストへ認可コードを送らせることはできない |
| `redirect_loopback_port_only` | 完全一致しないのに受け付けるのは、URI が `http://127.0.0.1:<数字1文字以上><残り>` の形で、残りが空か `/` で始まり、`http://127.0.0.1<残り>` が登録済みのときだけ。`http://127.0.0.1:80@evil.example/callback` は、ポートの後ろが `@` なので受け付けない |
| `redirect_allows_registered` | 登録済みの URI そのものは受け付ける |
| `redirect_allows_loopback_port` | ループバックとして登録した URI は、ポート番号（数字 1 文字以上）を付けても受け付ける |

前の 2 つだけでは、「何も受け付けない」検証でも定理を満たしてしまいます。後ろの 2 つがあることで、ルールが厳しすぎないことも保証されます。

どれも「**どんな文字列でも**」成り立つ定理です。テストのように入力を選んでいないので、`@` を使った細工や、まだ誰も思いついていない紛らわしい URI も、すべてこの定理の範囲に入ります。`make audit` で、どの定理も `sorry`（証明の省略）に頼っていないことを確かめられます。

## Go で実装する

Go の実装は `validate/redirect.go` です。Lean のモデルと同じく、URI はパースせず文字列として扱います。

```go:validate/redirect.go
// Package validate は、OIDC のログインで使う文字列の検証をまとめる。
// それぞれの関数は spec/ の Lean のモデルと同じ判定をする（validate_test.go の PBT で確かめる）。
package validate

import "strings"

// loopback は、ポート番号の違いを許すループバックの URI の先頭（RFC 8252 7.3）。
const loopback = "http://127.0.0.1"

// RedirectAllowed は、redirect_uri を受け付けるかを返す。
// 登録済みの URI と完全一致するときだけ受け付ける。
// 例外として、ループバックの URI はポート番号だけ違ってもよい。
// Lean のモデル: Spec.redirectAllowed（spec/Spec/Redirect.lean）
func RedirectAllowed(registered []string, uri string) bool {
	for _, r := range registered {
		if r == uri {
			return true
		}
		if strings.HasPrefix(r, loopback) && stripPort(uri) == r {
			return true
		}
	}
	return false
}

// stripPort は、"http://127.0.0.1:<数字1文字以上><残り>" の形で、
// 残りが空か "/" で始まるときだけ、":<数字>" を取り除く。それ以外はそのまま返す。
func stripPort(uri string) string {
	rest, ok := strings.CutPrefix(uri, loopback+":")
	if !ok {
		return uri
	}
	i := 0
	for i < len(rest) && '0' <= rest[i] && rest[i] <= '9' {
		i++
	}
	if i == 0 {
		return uri
	}
	if path := rest[i:]; path == "" || path[0] == '/' {
		return loopback + path
	}
	return uri
}
```

OP（`cmd/op`）は、認可リクエストを受け取ると、`parseAuthRequest` の中でこの `RedirectAllowed` を呼びます。受け付けない `redirect_uri` には、**リダイレクトせずに** エラー画面を返します。リダイレクトしてエラーを伝えると、その時点で登録していない URI に飛ばしてしまうからです。

<details><summary>OP の実装 cmd/op/main.go（全文）</summary>

```go:cmd/op/main.go
// op は、学習用の最小の OpenID Provider（OP）。
// 認可コードフロー + PKCE（S256）だけに対応し、ID トークンを RS256 で署名して返す。
// マルチログインを試すため、issuer とポートを変えて複数起動できる。
//
//	go run ./cmd/op -addr :9001 -issuer http://localhost:9001 -name OP-A
//	go run ./cmd/op -addr :9002 -issuer http://localhost:9002 -name OP-B
package main

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"flag"
	"html/template"
	"log"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"

	"github.com/kokeshiM0chi/oidc-login-lean-pbt/validate"
)

// client は、OP に登録済みの RP。PKCE を使う公開クライアントなので、シークレットはない。
type client struct {
	redirectURIs []string
}

var clients = map[string]client{
	"demo-rp": {redirectURIs: []string{
		"http://localhost:8080/callback",
		"http://127.0.0.1/callback", // ネイティブアプリ用。ポート番号は任意（RFC 8252 7.3）
	}},
}

// authRequest は、検証済みの認可リクエスト。
type authRequest struct {
	ClientID, RedirectURI, State, Nonce, Challenge string
}

// authCode は、発行した認可コードに結び付けて覚えておく情報。
type authCode struct {
	req     authRequest
	subject string
	name    string
	expires time.Time
}

type server struct {
	issuer, name         string
	user, password       string
	key                  *rsa.PrivateKey
	keyID                string
	signer               jose.Signer
	mu                   sync.Mutex
	codes                map[string]authCode
	loginPage, errorPage *template.Template
}

func main() {
	addr := flag.String("addr", ":9001", "待ち受けるアドレス")
	issuer := flag.String("issuer", "http://localhost:9001", "issuer（ID トークンの iss とコールバックの iss）")
	name := flag.String("name", "OP-A", "画面に出す OP の名前")
	user := flag.String("user", "alice", "ログインできるユーザー名")
	password := flag.String("password", "alice-pass", "そのユーザーのパスワード")
	flag.Parse()

	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		log.Fatal(err)
	}
	keyID := randomString(8)
	signer, err := jose.NewSigner(
		jose.SigningKey{Algorithm: jose.RS256, Key: jose.JSONWebKey{Key: key, KeyID: keyID}},
		(&jose.SignerOptions{}).WithType("JWT"),
	)
	if err != nil {
		log.Fatal(err)
	}
	s := &server{
		issuer: strings.TrimSuffix(*issuer, "/"), name: *name,
		user: *user, password: *password,
		key: key, keyID: keyID, signer: signer,
		codes:     map[string]authCode{},
		loginPage: template.Must(template.New("login").Parse(loginHTML)),
		errorPage: template.Must(template.New("error").Parse(errorHTML)),
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /.well-known/openid-configuration", s.discovery)
	mux.HandleFunc("GET /jwks", s.jwks)
	mux.HandleFunc("GET /authorize", s.authorize)
	mux.HandleFunc("POST /login", s.login)
	mux.HandleFunc("POST /token", s.token)
	log.Printf("%s: issuer %s を %s で起動しました（ユーザー %s / %s）", s.name, s.issuer, *addr, s.user, s.password)
	log.Fatal(http.ListenAndServe(*addr, mux))
}

func (s *server) discovery(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"issuer":                                s.issuer,
		"authorization_endpoint":                s.issuer + "/authorize",
		"token_endpoint":                        s.issuer + "/token",
		"jwks_uri":                              s.issuer + "/jwks",
		"response_types_supported":              []string{"code"},
		"subject_types_supported":               []string{"public"},
		"id_token_signing_alg_values_supported": []string{"RS256"},
		"code_challenge_methods_supported":      []string{"S256"},
		"token_endpoint_auth_methods_supported": []string{"none"},
		// コールバックに iss を付ける（RFC 9207）。複数の OP を使う RP の mix-up 対策
		"authorization_response_iss_parameter_supported": true,
	})
}

func (s *server) jwks(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, jose.JSONWebKeySet{Keys: []jose.JSONWebKey{
		{Key: &s.key.PublicKey, KeyID: s.keyID, Algorithm: string(jose.RS256), Use: "sig"},
	}})
}

// parseAuthRequest は、認可リクエストを検証する。
// client_id と redirect_uri が正しくないときは、リダイレクトせずにエラー画面を出す（errPage）。
// それ以外の誤りは、redirect_uri にエラーを付けて返す（errCode）。
func parseAuthRequest(v url.Values) (req authRequest, errPage, errCode string) {
	req = authRequest{
		ClientID: v.Get("client_id"), RedirectURI: v.Get("redirect_uri"),
		State: v.Get("state"), Nonce: v.Get("nonce"), Challenge: v.Get("code_challenge"),
	}
	c, ok := clients[req.ClientID]
	if !ok {
		return req, "client_id が登録されていません", ""
	}
	// 登録していない URI にリダイレクトすると、認可コードが攻撃者に渡る（オープンリダイレクト）
	if !validate.RedirectAllowed(c.redirectURIs, req.RedirectURI) {
		return req, "redirect_uri が登録されていません", ""
	}
	switch {
	case v.Get("response_type") != "code":
		return req, "", "unsupported_response_type"
	case !strings.Contains(" "+v.Get("scope")+" ", " openid "):
		return req, "", "invalid_scope"
	case v.Get("code_challenge_method") != "S256" || !validate.ChallengeValid(req.Challenge):
		return req, "", "invalid_request"
	}
	return req, "", ""
}

func (s *server) authorize(w http.ResponseWriter, r *http.Request) {
	s.handleAuth(w, r.URL.Query(), "")
}

func (s *server) handleAuth(w http.ResponseWriter, v url.Values, message string) {
	req, errPage, errCode := parseAuthRequest(v)
	if errPage != "" {
		w.WriteHeader(http.StatusBadRequest)
		s.errorPage.Execute(w, map[string]string{"Name": s.name, "Message": errPage})
		return
	}
	if errCode != "" {
		s.redirectBack(w, req, url.Values{"error": {errCode}})
		return
	}
	s.loginPage.Execute(w, map[string]any{
		"Name": s.name, "Message": message, "Params": v,
	})
}

func (s *server) login(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	params := url.Values{}
	for _, k := range []string{"response_type", "client_id", "redirect_uri", "scope", "state", "nonce", "code_challenge", "code_challenge_method"} {
		params.Set(k, r.PostForm.Get(k))
	}
	// フォームの hidden の値は書き換えられるので、もう一度すべて検証する
	req, errPage, errCode := parseAuthRequest(params)
	if errPage != "" || errCode != "" {
		s.handleAuth(w, params, "")
		return
	}
	if r.PostForm.Get("username") != s.user || r.PostForm.Get("password") != s.password {
		s.handleAuth(w, params, "ユーザー名かパスワードが違います")
		return
	}
	code := randomString(32)
	s.mu.Lock()
	s.codes[code] = authCode{req: req, subject: s.user, name: s.user + " (" + s.name + ")", expires: time.Now().Add(time.Minute)}
	s.mu.Unlock()
	s.redirectBack(w, req, url.Values{"code": {code}})
}

// redirectBack は、redirect_uri に結果を付けてリダイレクトする。state と iss も付ける。
func (s *server) redirectBack(w http.ResponseWriter, req authRequest, q url.Values) {
	q.Set("state", req.State)
	q.Set("iss", s.issuer)
	w.Header().Set("Location", req.RedirectURI+"?"+q.Encode())
	w.WriteHeader(http.StatusFound)
}

func (s *server) token(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_request"})
		return
	}
	if r.PostForm.Get("grant_type") != "authorization_code" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "unsupported_grant_type"})
		return
	}
	code := r.PostForm.Get("code")
	s.mu.Lock()
	ac, ok := s.codes[code]
	delete(s.codes, code) // 認可コードは 1 回だけ使える
	s.mu.Unlock()
	verifier := r.PostForm.Get("code_verifier")
	if !ok || time.Now().After(ac.expires) ||
		r.PostForm.Get("client_id") != ac.req.ClientID ||
		r.PostForm.Get("redirect_uri") != ac.req.RedirectURI ||
		!validate.VerifierValid(verifier) ||
		validate.S256(verifier) != ac.req.Challenge {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_grant"})
		return
	}
	now := time.Now()
	idToken, err := jwt.Signed(s.signer).Claims(map[string]any{
		"iss":   s.issuer,
		"sub":   ac.subject,
		"aud":   ac.req.ClientID,
		"iat":   now.Unix(),
		"exp":   now.Add(5 * time.Minute).Unix(),
		"nonce": ac.req.Nonce,
		"name":  ac.name,
	}).Serialize()
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "server_error"})
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token": randomString(32),
		"token_type":   "Bearer",
		"expires_in":   300,
		"id_token":     idToken,
	})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func randomString(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

const loginHTML = `<!DOCTYPE html>
<html lang="ja"><head><meta charset="utf-8"><title>{{.Name}} ログイン</title></head>
<body>
<h1>{{.Name}} にログイン</h1>
{{if .Message}}<p style="color:#b00">{{.Message}}</p>{{end}}
<form method="post" action="/login">
{{range $k, $v := .Params}}{{range $v}}<input type="hidden" name="{{$k}}" value="{{.}}">{{end}}{{end}}
<p><label>ユーザー名 <input name="username" autocomplete="username"></label></p>
<p><label>パスワード <input name="password" type="password" autocomplete="current-password"></label></p>
<p><button type="submit">ログイン</button></p>
</form>
</body></html>`

const errorHTML = `<!DOCTYPE html>
<html lang="ja"><head><meta charset="utf-8"><title>{{.Name}} エラー</title></head>
<body><h1>{{.Name}}: リクエストを受け付けられません</h1><p>{{.Message}}</p></body></html>`
```

</details>

OP を起動して（`make op-a`）、`curl` で確かめます。サンプルの OP には、クライアント `demo-rp` の `redirect_uri` として `http://localhost:8080/callback` と `http://127.0.0.1/callback` を登録してあります。

```console
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://localhost:9001/authorize?client_id=demo-rp&response_type=code&scope=openid&state=xyz&code_challenge_method=S256&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&redirect_uri=http%3A%2F%2Flocalhost%3A8080%2Fcallback'
200
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://localhost:9001/authorize?client_id=demo-rp&response_type=code&scope=openid&state=xyz&code_challenge_method=S256&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&redirect_uri=http%3A%2F%2F127.0.0.1%3A51234%2Fcallback'
200
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://localhost:9001/authorize?client_id=demo-rp&response_type=code&scope=openid&state=xyz&code_challenge_method=S256&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&redirect_uri=http%3A%2F%2F127.0.0.1%2Fcallback%3F'
400
$ curl -s -o /dev/null -w '%{http_code}\n' 'http://localhost:9001/authorize?client_id=demo-rp&response_type=code&scope=openid&state=xyz&code_challenge_method=S256&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&redirect_uri=https%3A%2F%2Fevil.example%2Fcallback'
400
```

| redirect_uri | 結果 | 理由 |
| --- | --- | --- |
| `http://localhost:8080/callback` | 200（ログイン画面） | 登録済みと完全一致 |
| `http://127.0.0.1:51234/callback` | 200（ログイン画面） | ループバックで、ポート番号だけが違う |
| `http://127.0.0.1/callback?` | 400（エラー画面） | 末尾の `?` の分だけ、文字の並びが違う |
| `https://evil.example/callback` | 400（エラー画面） | 登録していない |

## PBT で Go の実装を Lean のモデルと比べる

Lean の定理が保証するのはモデルについてだけです。Go の `RedirectAllowed` がモデルと同じ判定をしているかは、PBT で確かめます。PBT が作った `(登録済みの URI の一覧, リクエストの URI)` を、Go の実装と Lean のモデル（オラクル）の両方に渡し、答えが一致するかを比べます。オラクルの仕組みは第 1 回で説明しました。

<details><summary>PBT のテスト validate/validate_test.go（全文）</summary>

```go:validate/validate_test.go
package validate

import (
	"strconv"
	"strings"
	"testing"

	"pgregory.net/rapid"
)

// ---- 例示テスト ----

var registered = []string{
	"https://app.example.com/callback",
	"http://localhost:8080/callback",
	"http://127.0.0.1/callback",
}

func TestRedirectAllowed_Examples(t *testing.T) {
	cases := []struct {
		uri  string
		want bool
	}{
		{"https://app.example.com/callback", true},
		{"http://localhost:8080/callback", true},
		{"http://127.0.0.1:51234/callback", true}, // ループバックはポートが違ってもよい
		{"https://app.example.com/callback/", false},
		{"https://app.example.com.evil.com/callback", false},
		{"http://localhost:9999/callback", false}, // localhost はループバックの例外の対象外
		{"http://127.0.0.1:80@evil.com/callback", false},
	}
	for _, c := range cases {
		if got := RedirectAllowed(registered, c.uri); got != c.want {
			t.Errorf("RedirectAllowed(%q) = %v, want %v", c.uri, got, c.want)
		}
	}
}

func TestVerifierValid_Examples(t *testing.T) {
	cases := []struct {
		v    string
		want bool
	}{
		{strings.Repeat("a", 43), true},
		{strings.Repeat("a", 42), false},
		{strings.Repeat("a", 128), true},
		{strings.Repeat("a", 129), false},
		{"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", true}, // RFC 7636 付録 B の例
		{strings.Repeat("a", 42) + "+", false},
	}
	for _, c := range cases {
		if got := VerifierValid(c.v); got != c.want {
			t.Errorf("VerifierValid(%q) = %v, want %v", c.v, got, c.want)
		}
	}
}

func TestS256_RFC7636Example(t *testing.T) {
	// RFC 7636 付録 B
	if got := S256("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"); got != "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM" {
		t.Fatalf("S256 = %s", got)
	}
}

// ---- プロパティベーステスト（Lean のモデルと比べる） ----

// 登録済みの URI の候補。
var registeredPool = []string{
	"https://app.example.com/callback",
	"http://localhost:8080/callback",
	"http://127.0.0.1/callback",
	"http://127.0.0.1",
	"http://127.0.0.1:8080/callback",
}

// uriParts は、URI を部品に分けたもの。scheme + user + host + port + path + query の順に並べる。
type uriParts struct {
	scheme, host, port, path string
}

var poolParts = map[string]uriParts{
	"https://app.example.com/callback": {"https://", "app.example.com", "", "/callback"},
	"http://localhost:8080/callback":   {"http://", "localhost", ":8080", "/callback"},
	"http://127.0.0.1/callback":        {"http://", "127.0.0.1", "", "/callback"},
	"http://127.0.0.1":                 {"http://", "127.0.0.1", "", ""},
	"http://127.0.0.1:8080/callback":   {"http://", "127.0.0.1", ":8080", "/callback"},
}

// keepOr は、元の部品をそのまま使うか、紛らわしい部品に変える。
func keepOr(orig string, variants ...string) *rapid.Generator[string] {
	return rapid.OneOf(rapid.Just(orig), rapid.Just(orig), rapid.SampledFrom(variants))
}

// genURI は、登録済みの URI を少しだけ変えた、紛らわしい URI を作る。
// ときどき、まったくランダムな文字列も混ぜる。
func genURI(regs []string) *rapid.Generator[string] {
	near := rapid.Custom(func(t *rapid.T) string {
		pool := regs
		if len(pool) == 0 {
			pool = registeredPool
		}
		b := poolParts[rapid.SampledFrom(pool).Draw(t, "base")]
		scheme := keepOr(b.scheme, "https://", "http://", "HTTP://", "http:/", "").Draw(t, "scheme")
		user := keepOr("", "evil@", "a:b@").Draw(t, "user")
		host := keepOr(b.host, "APP.example.com", "app.example.com.evil.com", "127.0.0.1.evil.com",
			"127.0.0.2", "localhost", "[::1]", "evil.com").Draw(t, "host")
		port := keepOr(b.port, "", ":", ":0", ":80", ":8080", ":51234", ":65536", ":8a", ":80@evil.com").Draw(t, "port")
		path := keepOr(b.path, "", "/", "/callback/", "/Callback", "/callback/../x", "/%63allback", "//evil.com").Draw(t, "path")
		query := keepOr("", "?", "?next=https://evil.com", "#frag").Draw(t, "query")
		return scheme + user + host + port + path + query
	})
	random := rapid.StringMatching(`[ -~]{0,40}`)
	return rapid.OneOf(near, near, near, random)
}

// checkRedirectMatchesLean は、redirect_uri の検証の実装 allowed が、Lean のモデルと同じ判定をするかを確かめる。
func checkRedirectMatchesLean(t *testing.T, allowed func([]string, string) bool) {
	rapid.Check(t, func(t *rapid.T) {
		regs := rapid.SliceOfNDistinct(rapid.SampledFrom(registeredPool), 0, 3, rapid.ID).Draw(t, "registered")
		uri := genURI(regs).Draw(t, "uri")
		got := allowed(regs, uri)
		want := ask(t, append([]string{"redirect", uri}, regs...)...) == "true"
		if got != want {
			t.Fatalf("RedirectAllowed(%q, %q) = %v, Lean のモデルは %v", regs, uri, got, want)
		}
	})
}

func TestRedirectAllowed_MatchesLean(t *testing.T) {
	checkRedirectMatchesLean(t, RedirectAllowed)
}

var (
	unreservedRunes = []rune("ABCXYZabcxyz0189-._~")
	trickyRunes     = []rune("+/= é日ａ") // unreserved ではない文字（空白、非 ASCII を含む）
)

// genVerifier は、紛らわしい code_verifier を作る。
// 正しい形式の code_verifier（境界の前後の 40〜131 文字）を作ってから、0〜2 文字だけ紛らわしい文字に変える。
// ときどき、まったくランダムな文字列も混ぜる。
func genVerifier() *rapid.Generator[string] {
	near := rapid.Custom(func(t *rapid.T) string {
		v := rapid.SliceOfN(rapid.RuneFrom(unreservedRunes), 40, 131).Draw(t, "base")
		changes := rapid.IntRange(0, 2).Draw(t, "changes")
		for range changes {
			pos := rapid.IntRange(0, len(v)-1).Draw(t, "pos")
			v[pos] = rapid.RuneFrom(trickyRunes).Draw(t, "tricky")
		}
		return string(v)
	})
	random := rapid.StringOfN(rapid.RuneFrom(append(append([]rune{}, unreservedRunes...), trickyRunes...)), 0, 140, -1)
	return rapid.OneOf(near, near, near, random)
}

// checkVerifierMatchesLean は、code_verifier の検証の実装 valid が、Lean のモデルと同じ判定をするかを確かめる。
func checkVerifierMatchesLean(t *testing.T, valid func(string) bool) {
	rapid.Check(t, func(t *rapid.T) {
		v := genVerifier().Draw(t, "verifier")
		got := valid(v)
		want := ask(t, "verifier", v) == "true"
		if got != want {
			t.Fatalf("VerifierValid(%q)（%d 文字、%d バイト）= %v, Lean のモデルは %v", v, len([]rune(v)), len(v), got, want)
		}
	})
}

func TestVerifierValid_MatchesLean(t *testing.T) {
	checkVerifierMatchesLean(t, VerifierValid)
}

// checkCallbackMatchesLean は、コールバックの照合の実装 resolve が、Lean のモデルと同じ判定をするかを確かめる。
// 進行中のログイン（0〜4 個）と、コールバックの state と iss を作る。
// state は、進行中のログインのどれかと同じものを選びやすくする。
// iss は、OP の issuer に紛らわしいもの（末尾の "/"）と空文字（iss が付いていない）を混ぜる。
func checkCallbackMatchesLean(t *testing.T, resolve func([]Pending, string, string) (int, bool)) {
	states := []string{"", "s1", "s2", "S1"}
	issuers := []string{"http://localhost:9001", "http://localhost:9002", "http://localhost:9001/"}
	rapid.Check(t, func(t *rapid.T) {
		pending := rapid.SliceOfN(rapid.Custom(func(t *rapid.T) Pending {
			return Pending{
				State:  rapid.SampledFrom(states).Draw(t, "state"),
				Issuer: rapid.SampledFrom(issuers).Draw(t, "issuer"),
			}
		}), 0, 4).Draw(t, "pending")
		state := rapid.SampledFrom(states).Draw(t, "callback state")
		if len(pending) > 0 && rapid.IntRange(0, 2).Draw(t, "use pending state") > 0 {
			state = pending[rapid.IntRange(0, len(pending)-1).Draw(t, "which")].State
		}
		iss := rapid.SampledFrom(append([]string{""}, issuers...)).Draw(t, "callback iss")

		fields := []string{"callback", state, iss}
		for _, p := range pending {
			fields = append(fields, p.State, p.Issuer)
		}
		want := ask(t, fields...)
		got := "none"
		if i, ok := resolve(pending, state, iss); ok {
			got = strconv.Itoa(i)
		}
		if got != want {
			t.Fatalf("ResolveCallback(%v, %q, %q) = %s, Lean のモデルは %s", pending, state, iss, got, want)
		}
	})
}

func TestResolveCallback_MatchesLean(t *testing.T) {
	checkCallbackMatchesLean(t, ResolveCallback)
}

// ---- プロパティベーステスト（Go の実装だけで確かめる） ----

// 形式の正しい code_verifier から作った code_challenge は、形式が正しい。
func TestS256_ChallengeValid(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		v := rapid.StringOfN(rapid.RuneFrom(unreservedRunes), 43, 128, -1).Draw(t, "verifier")
		if c := S256(v); !ChallengeValid(c) {
			t.Fatalf("S256(%q) = %q は形式が正しくない", v, c)
		}
	})
}
```

</details>

### 生成器の作り方で、見つけられる割合が変わる

PBT の結果は、**どんな入力を作るか（生成器）** で大きく変わります。今回、最初に書いた生成器は、URI の部品（スキーム、userinfo、ホスト、ポート、パス、クエリ）を **それぞれ独立に** 候補から選ぶものでした。この作り方だと、たいていの URI は登録済みのどれともかけ離れていて、Go の実装もモデルも「受け付けない」で一致します。**登録済みの URI とほとんど同じで、一部だけ違う** 入力がなかなか作られないのです。

そこで今の生成器 `genURI` は、**登録済みの URI をもとに、部品ごとに「そのまま使う」か「紛らわしいものに変える」かを選ぶ** ようにしました（`keepOr`）。部品はそれぞれ 3 分の 2 以上の確率で元のままなので、「1 か所だけ違う URI」がよく作られます。

この違いで、バグを見つけられる割合がどれだけ変わるかを測りました。比べる相手は、第 1 回で紹介した `net/url` に書き換えた実装（`validate/demo_test.go` の `redirectAllowedNetURL`）です。シードを 1〜50 に変えて 50 回ずつ実行し、食い違いを見つけた回数を数えました（1 回の実行は、rapid の既定どおり 100 個の入力です）。

<details><summary>測定用のテスト validate/measure_test.go（全文）</summary>

```go:validate/measure_test.go
package validate

// URI の生成器の作り方で、PBT がバグを見つけられる割合がどう変わるかを測る。
// MEASURE=1 のときだけ動かす（make measure）。

import (
	"os"
	"testing"

	"pgregory.net/rapid"
)

// 最初の生成器: 部品をそれぞれ独立に選ぶ（今の genURI に変える前のもの）。
func genURIOld() *rapid.Generator[string] {
	parts := rapid.Custom(func(t *rapid.T) string {
		scheme := rapid.SampledFrom([]string{"https://", "http://", "HTTP://", "http:/", ""}).Draw(t, "scheme")
		user := rapid.SampledFrom([]string{"", "evil@", "a:b@"}).Draw(t, "user")
		host := rapid.SampledFrom([]string{
			"app.example.com", "APP.example.com", "app.example.com.evil.com",
			"localhost", "127.0.0.1", "127.0.0.1.evil.com", "127.0.0.2", "[::1]", "evil.com",
		}).Draw(t, "host")
		port := rapid.SampledFrom([]string{"", ":", ":0", ":80", ":8080", ":51234", ":65536", ":8a", ":80@evil.com"}).Draw(t, "port")
		path := rapid.SampledFrom([]string{"/callback", "", "/", "/callback/", "/Callback", "/callback/../x", "/%63allback", "//evil.com"}).Draw(t, "path")
		query := rapid.SampledFrom([]string{"", "?", "?next=https://evil.com", "#frag"}).Draw(t, "query")
		return scheme + user + host + port + path + query
	})
	random := rapid.StringMatching(`[ -~]{0,40}`)
	return rapid.OneOf(parts, parts, parts, random)
}

// TestMeasureOld は、最初の生成器で、net/url に書き換えた実装を Lean のモデルと比べる。
func TestMeasureOld(t *testing.T) {
	if os.Getenv("MEASURE") == "" {
		t.Skip()
	}
	rapid.Check(t, func(t *rapid.T) {
		regs := rapid.SliceOfNDistinct(rapid.SampledFrom(registeredPool), 0, 3, rapid.ID).Draw(t, "registered")
		uri := genURIOld().Draw(t, "uri")
		if redirectAllowedNetURL(regs, uri) != (ask(t, append([]string{"redirect", uri}, regs...)...) == "true") {
			t.Fatalf("RedirectAllowed(%q, %q) の判定が Lean のモデルと違う", regs, uri)
		}
	})
}

// TestMeasureNew は、今の生成器（genURI）で、同じ実装を Lean のモデルと比べる。
func TestMeasureNew(t *testing.T) {
	if os.Getenv("MEASURE") == "" {
		t.Skip()
	}
	checkRedirectMatchesLean(t, redirectAllowedNetURL)
}
```

</details>

```console
$ make measure
cd spec && lake build
Build completed successfully (18 jobs).
Old: 50 回中 16 回で検出
New: 50 回中 50 回で検出

[exited with code 0]
```

| 生成器 | バグを見つけた回数 |
| --- | --- |
| 最初の生成器（部品を独立に選ぶ） | 50 回中 16 回 |
| 今の生成器（登録済みの URI を少しだけ変える） | 50 回中 50 回 |

最初の生成器では、3 回に 2 回はバグを見逃していました。実際、この連載のサンプルを作ったときも、最初の生成器では 1 回目の実行でバグを見つけられず、生成器を作り直しています。**PBT が通ったことは、生成器が作った入力の範囲で一致したことしか意味しません。** 生成器も、レビューで確かめるべき仕様の一部です。

### 違反を検出する

今の生成器で、`net/url` に書き換えた実装を比べた結果です（第 1 回と同じデモです）。

```console
$ make demo
cd spec && lake build
Build completed successfully (18 jobs).
PBT_DEMO=1 go test -run TestDemo ./validate/
--- FAIL: TestDemo_RedirectNetURL_MatchesLean (0.17s)
    validate_test.go:118: [rapid] failed after 18 tests: RedirectAllowed(["http://127.0.0.1/callback"], "http://127.0.0.1/callback?") = true, Lean のモデルは false
        To reproduce, specify -run="TestDemo_RedirectNetURL_MatchesLean" -rapid.failfile="testdata/rapid/TestDemo_RedirectNetURL_MatchesLean/TestDemo_RedirectNetURL_MatchesLean-20261220103227-51941.fail" (or -rapid.seed=13435851519114035809)
        Failed test output:
    validate_test.go:119: [rapid] draw registered: []string{"http://127.0.0.1/callback"}
    validate_test.go:120: [rapid] draw uri: "http://127.0.0.1/callback?"
    validate_test.go:124: RedirectAllowed(["http://127.0.0.1/callback"], "http://127.0.0.1/callback?") = true, Lean のモデルは false
FAIL
FAIL	github.com/kokeshiM0chi/oidc-login-lean-pbt/validate	0.688s
FAIL
make: [demo] Error 1 (ignored)
```

反例は `http://127.0.0.1/callback?` です。`net/url` は `?` を空のクエリとして扱い、パスはどちらも `/callback` なので、書き換えた実装は受け付けてしまいます。Lean のモデルは文字の並びとして比べるので、受け付けません。

この食い違いは、RFC 9700 の「文字列の完全一致」から外れています。末尾の `?` だけならすぐに害はないかもしれませんが、同じ実装は `http://evil@127.0.0.1/callback`（userinfo 付き）や `http://127.0.0.1/callback#frag` も受け付けます。「URL を正しくパースして意味で比べる」書き換えは一見よさそうですが、**仕様は文字列の完全一致** なので、意味で比べた時点で仕様とずれます。

## Lean・PBT・人の役割

| | 確かめること | 確かめないこと |
| --- | --- | --- |
| Lean | ルール（モデル）が、どんな文字列でも安全で、厳しすぎないこと | Go の実装がルールどおりか |
| PBT | Go の実装が、生成器の作った入力でルールと同じ判定をすること | 生成器が作らなかった入力 |
| 人 | ルールが RFC の要求を正しく表しているか。定理の主張が、守りたい性質を言えているか。生成器が紛らわしい入力を十分作るか | ― |

## まとめ

- `redirect_uri` を確かめないと、認可コードが攻撃者のサーバーに送られる（オープンリダイレクト）。前方一致やパターンの比較も抜け道になるので、RFC 9700 は文字列の完全一致を求めている。
- 例外は、ネイティブアプリのループバックの URI のポート番号だけ（RFC 8252）。そのときも「ポート番号だけが違う」ことを確かめる必要がある。
- Lean で、ルールが危ない URI を受け付けないこと（2 つの定理）と、受け付けるべき URI は受け付けること（2 つの定理）を、どんな文字列についても証明した。
- PBT で Go の実装を Lean のモデルと比べた。生成器を「登録済みの URI を少しだけ変える」作り方にしたことで、`net/url` に書き換えた実装のずれを、50 回中 16 回から 50 回中 50 回見つけられるようになった。

次回は、認可コードを盗まれても使えなくする PKCE を扱います。

## 参考

- [RFC 9700: Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700)（2.1、4.1）
- [RFC 8252: OAuth 2.0 for Native Apps](https://www.rfc-editor.org/rfc/rfc8252)（7.3、8.3）
- [RFC 6749: The OAuth 2.0 Authorization Framework](https://www.rfc-editor.org/rfc/rfc6749)（3.1.2）
- [flyingmutant/rapid](https://github.com/flyingmutant/rapid)
