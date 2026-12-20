---
title: 第4回 マルチログインと mix-up 攻撃：state と iss ― Lean と PBT で確かめる OIDC ログイン
tags:
  - OIDC
  - OAuth
  - Security
  - lean4
  - Go
private: false
updated_at: '2026-12-20T17:21:18+09:00'
id: a72a36c14055d62977ca
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean と PBT で確かめる OIDC ログイン」**

1. [第1回 認証と認可、OIDC のログインの全体像](https://qiita.com/kokeshiM0chi/items/277c399a1b5b936cb0fb)
2. [第2回 redirect_uri の完全一致と、オープンリダイレクト](https://qiita.com/kokeshiM0chi/items/760999e1e4bc1d580fa9)
3. [第3回 PKCE で認可コードの横取りを防ぐ](https://qiita.com/kokeshiM0chi/items/a186550b805d3ee97a2f)
4. **第4回 マルチログインと mix-up 攻撃：state と iss（この記事）**
:::

## はじめに

第 2 回と第 3 回では、**OP** が確かめる文字列（`redirect_uri` と `code_verifier`）を扱いました。最終回の第 4 回は、**RP** がコールバックを受け取ったときに確かめる `state` と `iss` を扱います。

- `state` は何を防ぐのか
- 複数の OP でログインできる RP（マルチログイン）で起きる **mix-up 攻撃** とは何か。なぜ PKCE では防げないのか
- `iss` の照合を Lean でどう書き、何を証明したのか
- 「互換性のため」に入れがちな分岐のずれを、PBT で見つける

サンプルコード: https://github.com/kokeshiM0chi/oidc-login-lean-pbt

## マルチログインの RP

サンプルの RP（`cmd/rp`）は、OP-A と OP-B のどちらでもログインでき、**2 つのアカウントを 1 つのセッションにつなげられます**（第 1 回で動かしました）。「Google でも GitHub でもログインできるアプリ」と同じ形です。

RP は、ログインを始めるたびに、次の値を **進行中のログイン** としてセッションに覚えておきます。

| 値 | 役割 |
| --- | --- |
| `state` | このログインの目印。ランダムな値を OP に送り、コールバックで同じ値が返ってくるかを確かめる |
| issuer | このログインを **どの OP で始めたか** |
| `nonce` | ID トークンが、このログインのために発行されたかを確かめる |
| `code_verifier` | PKCE（第 3 回） |

OP-A のログインを始めたあと、終わる前に OP-B のログインも始められるので、進行中のログインは複数ありえます。

## state：RP が始めたログインへの応答か

コールバック（`/callback?code=...&state=...`）は、ただの URL です。攻撃者が自分のアカウントでログインして手に入れた認可コードを使い、`/callback?code=<攻撃者のコード>` という URL を作ってユーザーに踏ませると、ユーザーのブラウザが **攻撃者のアカウントでログインした状態** になってしまいます（ログイン CSRF）。

これを防ぐのが `state` です。RP は、**自分のセッションで始めたログインの `state`** と一致するコールバックだけを受け付けます。攻撃者は、ユーザーのセッションの `state` を知らないので、一致する URL を作れません。`state` が空のログインは目印にならないので、空の `state` は受け付けません。

## mix-up 攻撃

複数の OP を使う RP では、`state` だけでは防げない攻撃があります。**mix-up 攻撃**（RFC 9700 4.4）です。

前提として、RP が使う OP の中に、**攻撃者が用意した OP**（または乗っ取られた OP）が混ざっているとします。ここでは OP-B を攻撃者の OP、OP-A を正しい OP とします。

```mermaid
sequenceDiagram
  participant U as ユーザーのブラウザ
  participant RP as RP
  participant B as OP-B（攻撃者）
  participant A as OP-A（正しい OP）
  U->>RP: 「OP-B でログイン」
  Note over RP: 進行中のログイン: state=s, OP-B
  RP->>U: OP-B の /authorize へ（state=s, code_challenge）
  U->>B: /authorize
  B->>U: 同じパラメータのまま、OP-A の /authorize へ
  U->>A: /authorize（ユーザーは OP-A でログイン）
  A->>U: RP の /callback へ（code=OP-A のコード, state=s, iss=OP-A）
  U->>RP: /callback
  Note over RP: state=s は OP-B のログインなので、<br/>OP-B のトークンエンドポイントに<br/>code と code_verifier を送ってしまう
  RP->>B: /token（OP-A のコード, code_verifier）
  Note over B: 攻撃者は OP-A のコードと code_verifier を手に入れ、<br/>OP-A で引き換えられる
```

ポイントは、RP が **「どの OP から返ってきた応答か」を確かめず、`state` から「OP-B のログインだ」と思い込む** ことです。

- `state` は一致しています。ユーザーのブラウザは、RP が作った `state` をそのまま OP-A に運んでいるからです。
- PKCE でも防げません。RP は OP-B のログインだと思っているので、`code_verifier` まで攻撃者に送ってしまうからです。

### 対策：iss パラメータ

対策の 1 つが、RFC 9207 の **`iss` パラメータ** です。OP は、コールバックに **自分の issuer** を付けます（`iss=http://localhost:9001`）。RP は、コールバックの `iss` が、**そのログインを始めた OP の issuer** と一致するときだけ受け付けます。上の図なら、`state=s` のログインは OP-B で始めたのに、`iss` は OP-A なので、RP は拒否します。

サンプルの OP は、メタデータで `authorization_response_iss_parameter_supported: true` を宣言し、コールバックに必ず `iss` を付けます。RFC 9207 では、OP が `iss` を付けると宣言しているなら、RP は **`iss` のない応答を拒否しなければならない** としています。

もう 1 つの対策は、OP ごとに別の `redirect_uri`（`/callback/op-a`、`/callback/op-b`）を使い、どの URL に返ってきたかで OP を見分ける方法です（RFC 9700 4.4.2）。`iss` に対応していない OP を使うときは、こちらを使います。

## 実際に確かめる

`cmd/mixup-demo` は、上の図の攻撃を、サンプルの OP-A・OP-B・RP に対して再現するプログラムです。攻撃者の OP-B の代わりに、プログラムが「同じパラメータのまま、ユーザーを OP-A に送る」部分を行います。

<details><summary>cmd/mixup-demo/main.go（全文）</summary>

```go:cmd/mixup-demo/main.go
// mixup-demo は、マルチログインの RP が mix-up 攻撃の応答を拒否することを確かめる。
// 先に OP-A、OP-B、RP を起動しておく（make op-a、make op-b、make rp）。
//
//	go run ./cmd/mixup-demo
//
// OP-B を「攻撃者が用意した OP」とみなす。
//  1. 正常なログイン: OP-A でログインを始め、OP-A から応答が返る → 受け付ける
//  2. mix-up 攻撃: OP-B でログインを始めたのに、攻撃者がユーザーを OP-A に送り、OP-A から応答が返る → 拒否する
package main

import (
	"flag"
	"fmt"
	"log"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"regexp"
	"strings"
)

var (
	rp       = flag.String("rp", "http://localhost:8080", "RP の URL")
	opA      = flag.String("op-a", "http://localhost:9001", "OP-A（正しい OP）の issuer")
	user     = flag.String("user", "alice", "OP-A にログインするユーザー名")
	password = flag.String("password", "alice-pass", "そのユーザーのパスワード")
)

func main() {
	flag.Parse()

	fmt.Println("== 1. 正常なログイン（OP-A で始めて、OP-A から応答が返る） ==")
	b := newBrowser()
	auth := b.startLogin("op-a")
	fmt.Printf("RP が送った認可リクエスト: %s（state=%s）\n", endpoint(auth), auth.Query().Get("state"))
	callback := b.loginAtOP(*opA, auth.Query())
	fmt.Printf("OP-A からのコールバック: %s\n", shorten(callback))
	fmt.Printf("RP の結果: %s\n", b.finish(callback))

	fmt.Println()
	fmt.Println("== 2. mix-up 攻撃（OP-B で始めたのに、OP-A から応答が返る） ==")
	b = newBrowser()
	auth = b.startLogin("op-b")
	fmt.Printf("RP が送った認可リクエスト（OP-B 宛て）: %s（state=%s）\n", endpoint(auth), auth.Query().Get("state"))
	fmt.Println("攻撃者（OP-B）は、同じパラメータのまま、ユーザーを OP-A の /authorize に送る")
	callback = b.loginAtOP(*opA, auth.Query())
	fmt.Printf("OP-A からのコールバック: %s\n", shorten(callback))
	fmt.Printf("RP の結果: %s\n", b.finish(callback))
}

// browser は、Cookie を覚え、リダイレクトを 1 回ずつたどるブラウザの代わり。
type browser struct{ c *http.Client }

func newBrowser() *browser {
	jar, _ := cookiejar.New(nil)
	return &browser{c: &http.Client{Jar: jar, CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}}}
}

// startLogin は、RP の「ログイン」を押し、RP が返した OP の認可リクエストの URL を返す。
func (b *browser) startLogin(provider string) *url.URL {
	resp, err := b.c.Get(*rp + "/login?provider=" + provider)
	if err != nil {
		log.Fatal(err)
	}
	resp.Body.Close()
	u, err := url.Parse(resp.Header.Get("Location"))
	if err != nil {
		log.Fatal(err)
	}
	return u
}

// loginAtOP は、認可リクエストのパラメータで OP にログインし、OP が返したコールバックの URL を返す。
// ログイン画面を開く代わりに、フォームの送信先 /login に直接送る（OP は /login でもすべて検証し直す）。
func (b *browser) loginAtOP(op string, params url.Values) string {
	form := url.Values{}
	for k, v := range params {
		form[k] = v
	}
	form.Set("username", *user)
	form.Set("password", *password)
	resp, err := b.c.PostForm(op+"/login", form)
	if err != nil {
		log.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusFound {
		log.Fatalf("OP がコールバックを返さない: %d", resp.StatusCode)
	}
	return resp.Header.Get("Location")
}

var errorParam = regexp.MustCompile(`[?&]error=([^&]*)`)

// finish は、コールバックを RP に届け、RP の結果（ログインできたか、エラーか）を返す。
func (b *browser) finish(callback string) string {
	resp, err := b.c.Get(callback)
	if err != nil {
		log.Fatal(err)
	}
	resp.Body.Close()
	loc := resp.Header.Get("Location")
	if m := errorParam.FindStringSubmatch(loc); m != nil {
		msg, _ := url.QueryUnescape(m[1])
		return "拒否された（" + msg + "）"
	}
	if loc == "/" {
		return "ログインできた"
	}
	return fmt.Sprintf("想定外の応答: %d %s", resp.StatusCode, loc)
}

// endpoint は、URL のクエリを除いた部分を返す。
func endpoint(u *url.URL) string {
	return u.Scheme + "://" + u.Host + u.Path
}

// shorten は、URL の code の値を短くして表示する。
func shorten(s string) string {
	u, err := url.Parse(s)
	if err != nil {
		return s
	}
	q := u.Query()
	if c := q.Get("code"); len(c) > 8 {
		q.Set("code", c[:8]+"...")
	}
	u.RawQuery = q.Encode()
	return strings.ReplaceAll(u.String(), "%2F", "/")
}
```

</details>

`make op-a`、`make op-b`、`make rp` で 3 つを起動し、別のターミナルで実行します。

```console
$ make mixup-demo
go run ./cmd/mixup-demo
== 1. 正常なログイン（OP-A で始めて、OP-A から応答が返る） ==
RP が送った認可リクエスト: http://localhost:9001/authorize（state=00XgNEJBgbbKThXHGCvK0Q）
OP-A からのコールバック: http://localhost:8080/callback?code=owGmGd25...&iss=http%3A//localhost%3A9001&state=00XgNEJBgbbKThXHGCvK0Q
RP の結果: ログインできた

== 2. mix-up 攻撃（OP-B で始めたのに、OP-A から応答が返る） ==
RP が送った認可リクエスト（OP-B 宛て）: http://localhost:9002/authorize（state=-KGBsQadK_AhW5qKJ82G-A）
攻撃者（OP-B）は、同じパラメータのまま、ユーザーを OP-A の /authorize に送る
OP-A からのコールバック: http://localhost:8080/callback?code=DDfyYM0x...&iss=http%3A//localhost%3A9001&state=-KGBsQadK_AhW5qKJ82G-A
RP の結果: 拒否された（state か iss が、進行中のログインと一致しません）
```

1 は、OP-A で始めて OP-A から応答が返る正常なログインで、受け付けました。2 は、OP-B で始めたのに OP-A から応答が返る mix-up 攻撃で、`state` は一致していますが、`iss` が OP-A なので拒否しました。

RP のコールバックの処理（`cmd/rp/main.go` の `callback`）は、最初に `validate.ResolveCallback` で `state` と `iss` を照合し、通ったときだけ、そのログインの OP のトークンエンドポイントに `code` と `code_verifier` を送ります。

<details><summary>RP の実装 cmd/rp/main.go（全文）</summary>

```go:cmd/rp/main.go
// rp は、複数の OP でログインできる Relying Party（RP）。
// 1 つのセッションに、複数の OP のアカウントをつなげられる（マルチログイン）。
//
//	go run ./cmd/rp -providers op-a=http://localhost:9001,op-b=http://localhost:9002
package main

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"flag"
	"fmt"
	"html/template"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	"golang.org/x/oauth2"

	"github.com/kokeshiM0chi/oidc-login-lean-pbt/validate"
)

// provider は、ログインに使える OP 1 つ。
type provider struct {
	name     string
	issuer   string
	oauth2   oauth2.Config
	verifier *oidc.IDTokenVerifier
}

// pendingLogin は、進行中のログイン。コールバックで照合するために覚えておく。
type pendingLogin struct {
	validate.Pending        // state と、ログインを始めた OP の issuer
	provider         string // OP の名前
	nonce            string
	codeVerifier     string // PKCE
}

// identity は、セッションにつないだ OP のアカウント。
type identity struct {
	Provider, Issuer, Subject, Name string
}

type session struct {
	pending    []pendingLogin
	identities []identity
}

type app struct {
	providers []*provider
	mu        sync.Mutex
	sessions  map[string]*session
	page      *template.Template
}

const maxPending = 10

func main() {
	addr := flag.String("addr", ":8080", "待ち受けるアドレス")
	base := flag.String("base", "http://localhost:8080", "RP の URL（redirect_uri は <base>/callback）")
	providers := flag.String("providers", "op-a=http://localhost:9001,op-b=http://localhost:9002", "名前=issuer をカンマ区切りで並べる")
	flag.Parse()

	a := &app{sessions: map[string]*session{}, page: template.Must(template.New("page").Parse(pageHTML))}
	for _, item := range strings.Split(*providers, ",") {
		name, issuer, ok := strings.Cut(item, "=")
		if !ok {
			log.Fatalf("-providers の形式が違います: %q", item)
		}
		p, err := discover(name, issuer, *base+"/callback")
		if err != nil {
			log.Fatalf("%s（%s）: %v", name, issuer, err)
		}
		a.providers = append(a.providers, p)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", a.index)
	mux.HandleFunc("GET /login", a.login)
	mux.HandleFunc("GET /callback", a.callback)
	mux.HandleFunc("POST /logout", a.logout)
	log.Printf("RP を %s で起動しました", *base)
	log.Fatal(http.ListenAndServe(*addr, mux))
}

// discover は、OP の設定を取得する（OP の起動を少し待つ）。
func discover(name, issuer, redirectURL string) (*provider, error) {
	var op *oidc.Provider
	var err error
	for range 20 {
		if op, err = oidc.NewProvider(context.Background(), issuer); err == nil {
			break
		}
		time.Sleep(500 * time.Millisecond)
	}
	if err != nil {
		return nil, err
	}
	endpoint := op.Endpoint()
	endpoint.AuthStyle = oauth2.AuthStyleInParams // シークレットのない公開クライアント
	return &provider{
		name:   name,
		issuer: issuer,
		oauth2: oauth2.Config{
			ClientID:    "demo-rp",
			Endpoint:    endpoint,
			RedirectURL: redirectURL,
			Scopes:      []string{oidc.ScopeOpenID, "profile"},
		},
		verifier: op.Verifier(&oidc.Config{ClientID: "demo-rp"}),
	}, nil
}

func (a *app) providerByName(name string) *provider {
	for _, p := range a.providers {
		if p.name == name {
			return p
		}
	}
	return nil
}

// session は、Cookie のセッションを返す（なければ作る）。
func (a *app) session(w http.ResponseWriter, r *http.Request) *session {
	a.mu.Lock()
	defer a.mu.Unlock()
	if c, err := r.Cookie("sid"); err == nil {
		if s, ok := a.sessions[c.Value]; ok {
			return s
		}
	}
	id := randomString(32)
	s := &session{}
	a.sessions[id] = s
	http.SetCookie(w, &http.Cookie{Name: "sid", Value: id, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode})
	return s
}

func (a *app) index(w http.ResponseWriter, r *http.Request) {
	s := a.session(w, r)
	a.mu.Lock()
	ids := append([]identity(nil), s.identities...)
	a.mu.Unlock()
	type view struct{ Name, Issuer string }
	var ps []view
	for _, p := range a.providers {
		ps = append(ps, view{p.name, p.issuer})
	}
	a.page.Execute(w, map[string]any{"Identities": ids, "Providers": ps, "Error": r.URL.Query().Get("error")})
}

func (a *app) login(w http.ResponseWriter, r *http.Request) {
	p := a.providerByName(r.URL.Query().Get("provider"))
	if p == nil {
		http.Error(w, "provider が違います", http.StatusBadRequest)
		return
	}
	s := a.session(w, r)
	pl := pendingLogin{
		Pending:      validate.Pending{State: randomString(16), Issuer: p.issuer},
		provider:     p.name,
		nonce:        randomString(16),
		codeVerifier: oauth2.GenerateVerifier(),
	}
	a.mu.Lock()
	s.pending = append(s.pending, pl)
	if len(s.pending) > maxPending {
		s.pending = s.pending[len(s.pending)-maxPending:]
	}
	a.mu.Unlock()
	http.Redirect(w, r, p.oauth2.AuthCodeURL(pl.State,
		oidc.Nonce(pl.nonce), oauth2.S256ChallengeOption(pl.codeVerifier)), http.StatusFound)
}

func (a *app) callback(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	s := a.session(w, r)

	// state と iss を、進行中のログインと照合する（Lean のモデル: Spec.resolveCallback）
	a.mu.Lock()
	pending := make([]validate.Pending, len(s.pending))
	for i, pl := range s.pending {
		pending[i] = pl.Pending
	}
	i, ok := validate.ResolveCallback(pending, q.Get("state"), q.Get("iss"))
	var pl pendingLogin
	if ok {
		pl = s.pending[i]
		s.pending = append(s.pending[:i], s.pending[i+1:]...) // 同じ state は 1 回だけ使える
	}
	a.mu.Unlock()
	if !ok {
		a.fail(w, r, "state か iss が、進行中のログインと一致しません")
		return
	}
	if e := q.Get("error"); e != "" {
		a.fail(w, r, pl.provider+" がエラーを返しました: "+e)
		return
	}

	p := a.providerByName(pl.provider)
	token, err := p.oauth2.Exchange(r.Context(), q.Get("code"), oauth2.VerifierOption(pl.codeVerifier))
	if err != nil {
		a.fail(w, r, "トークンを取得できません: "+err.Error())
		return
	}
	raw, _ := token.Extra("id_token").(string)
	idToken, err := p.verifier.Verify(r.Context(), raw) // 署名、iss、aud、exp を検証する
	if err != nil {
		a.fail(w, r, "ID トークンが正しくありません: "+err.Error())
		return
	}
	if idToken.Nonce != pl.nonce {
		a.fail(w, r, "nonce が一致しません")
		return
	}
	var claims struct {
		Name string `json:"name"`
	}
	idToken.Claims(&claims)

	a.mu.Lock()
	linked := false
	for _, id := range s.identities {
		if id.Issuer == idToken.Issuer && id.Subject == idToken.Subject {
			linked = true
		}
	}
	if !linked {
		s.identities = append(s.identities, identity{Provider: p.name, Issuer: idToken.Issuer, Subject: idToken.Subject, Name: claims.Name})
	}
	a.mu.Unlock()
	http.Redirect(w, r, "/", http.StatusFound)
}

func (a *app) fail(w http.ResponseWriter, r *http.Request, msg string) {
	log.Printf("ログイン失敗: %s", msg)
	http.Redirect(w, r, "/?error="+template.URLQueryEscaper(msg), http.StatusFound)
}

func (a *app) logout(w http.ResponseWriter, r *http.Request) {
	s := a.session(w, r)
	a.mu.Lock()
	*s = session{}
	a.mu.Unlock()
	http.Redirect(w, r, "/", http.StatusFound)
}

func randomString(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(fmt.Sprint("乱数を作れません: ", err))
	}
	return base64.RawURLEncoding.EncodeToString(b)
}

const pageHTML = `<!DOCTYPE html>
<html lang="ja"><head><meta charset="utf-8"><title>マルチログインのデモ</title></head>
<body>
<h1>マルチログインのデモ（RP）</h1>
{{if .Error}}<p style="color:#b00">{{.Error}}</p>{{end}}
{{if .Identities}}
<h2>つないでいるアカウント</h2>
<table border="1" cellpadding="4">
<tr><th>OP</th><th>iss</th><th>sub</th><th>name</th></tr>
{{range .Identities}}<tr><td>{{.Provider}}</td><td>{{.Issuer}}</td><td>{{.Subject}}</td><td>{{.Name}}</td></tr>{{end}}
</table>
<form method="post" action="/logout"><p><button type="submit">ログアウト</button></p></form>
{{else}}<p>ログインしていません。</p>{{end}}
<h2>ログイン / アカウントを追加</h2>
<ul>{{range .Providers}}<li><a href="/login?provider={{.Name}}">{{.Name}}（{{.Issuer}}）でログイン</a></li>{{end}}</ul>
</body></html>`
```

</details>

## Lean で仕様を書く

```lean:spec/Spec/Callback.lean
/-!
# 複数の OP でログインするときの、コールバックの照合

RP は、ログインを始めるたびに「state と、どの OP（issuer）で始めたか」を保存しておく（`Pending`）。
OP からコールバックが来たら、`state` で保存しておいたログインを探し、
コールバックの `iss`（RFC 9207）が、そのログインを始めた OP の issuer と一致するときだけ受け付ける。

複数の OP を使う RP では、ある OP の応答を別の OP のものとして処理させる mix-up 攻撃がある
（RFC 9700 4.4）。`iss` の照合はその対策。
-/

namespace Spec

/-- 進行中のログイン。 -/
structure Pending where
  state : String
  issuer : String

/-- コールバックの照合。`state` が一致する最初のログインを探し、
`state` が空でなく、`iss` がそのログインの issuer と一致すれば、その番号を返す。 -/
def resolveCallback : List Pending → String → String → Option Nat
  | [], _, _ => none
  | p :: ps, state, iss =>
    if p.state = state then
      if p.state ≠ "" ∧ p.issuer = iss then some 0 else none
    else (resolveCallback ps state iss).map (· + 1)

/-- 受け付けたなら、返した番号のログインは、
`state` が一致し（空ではない）、`iss` がそのログインを始めた OP の issuer と一致する。 -/
theorem resolveCallback_sound (ps : List Pending) (state iss : String) (k : Nat)
    (h : resolveCallback ps state iss = some k) :
    ∃ p, ps[k]? = some p ∧ p.state = state ∧ state ≠ "" ∧ p.issuer = iss := by
  induction ps generalizing k with
  | nil => simp [resolveCallback] at h
  | cons p ps ih =>
    by_cases hs : p.state = state
    · by_cases hc : p.state ≠ "" ∧ p.issuer = iss
      · rw [resolveCallback, ite_eq_left hs, ite_eq_left hc, Option.some.injEq] at h
        subst h
        exact ⟨p, rfl, hs, hs ▸ hc.1, hc.2⟩
      · rw [resolveCallback, ite_eq_left hs, ite_eq_right hc] at h
        exact absurd h (by simp)
    · simp only [resolveCallback, hs, ite_false, Option.map_eq_some_iff] at h
      obtain ⟨j, hj, rfl⟩ := h
      obtain ⟨q, hq⟩ := ih j hj
      exact ⟨q, by simpa using hq.1, hq.2⟩

/-- 別の OP の issuer を名乗るコールバックは、state が合っていても受け付けない。 -/
theorem resolveCallback_rejects_other_issuer (p : Pending) (iss : String) (h : p.issuer ≠ iss) :
    resolveCallback [p] p.state iss = none := by
  simp [resolveCallback, h]

/-- どのログインも issuer が空でなければ、`iss` を付けずに来たコールバックは受け付けない。
（RFC 9207 に対応した OP だけを使うなら、`iss` のない応答は拒否しなければならない） -/
theorem resolveCallback_rejects_missing_iss (ps : List Pending) (state : String)
    (h : ∀ p ∈ ps, p.issuer ≠ "") :
    resolveCallback ps state "" = none := by
  cases hr : resolveCallback ps state "" with
  | none => rfl
  | some k =>
    obtain ⟨p, hp, _, _, hi⟩ := resolveCallback_sound ps state "" k hr
    exact absurd hi (h p (List.mem_of_getElem? hp))

end Spec
```

`resolveCallback` は、進行中のログインの一覧から、`state` が一致する **最初の** ログインを探します。見つかったログインの `state` が空でなく、`iss` がそのログインの issuer と一致すれば、その番号を返します。

| 定理 | 言っていること |
| --- | --- |
| `resolveCallback_sound` | 受け付けたなら、返した番号のログインは、`state` が一致していて（空ではない）、`iss` がそのログインを始めた OP の issuer と一致する |
| `resolveCallback_rejects_other_issuer` | 別の OP の issuer を名乗るコールバックは、`state` が合っていても受け付けない（mix-up 攻撃の応答） |
| `resolveCallback_rejects_missing_iss` | どのログインも issuer が空でなければ、`iss` のないコールバックは受け付けない |

`resolveCallback_sound` があれば、RP がトークンを引き換えに行く OP は、**必ずコールバックの `iss` の OP** になります。mix-up 攻撃のように、OP-A の応答を OP-B のトークンエンドポイントに送ることはありません。

## Go で実装する

```go:validate/callback.go
package validate

// Pending は、進行中のログイン。どの OP（issuer）で始めたかを覚えておく。
type Pending struct {
	State  string
	Issuer string
}

// ResolveCallback は、コールバックの state と iss（RFC 9207）を照合する。
// state が一致する最初のログインを探し、state が空でなく、
// iss がそのログインを始めた OP の issuer と一致すれば、その番号を返す。
// 複数の OP を使うときの mix-up 攻撃（RFC 9700 4.4）への対策。
// Lean のモデル: Spec.resolveCallback（spec/Spec/Callback.lean）
func ResolveCallback(pending []Pending, state, iss string) (int, bool) {
	for i, p := range pending {
		if p.State == state {
			if p.State != "" && p.Issuer == iss {
				return i, true
			}
			return 0, false
		}
	}
	return 0, false
}
```

## PBT で Go の実装を Lean のモデルと比べる

PBT は、進行中のログイン（0〜4 個）と、コールバックの `state` と `iss` を作り、Go の実装と Lean のモデルの答え（受け付けたログインの番号、または `none`）を比べます。

生成器では、第 2 回・第 3 回と同じく「正しい入力の近く」を作るように、次の 2 つを工夫しています。

- コールバックの `state` は、3 回に 2 回、**進行中のログインのどれかと同じもの** を選ぶ（違う `state` ばかりだと、どの実装も「拒否」で一致してしまう）
- コールバックの `iss` には、OP の issuer に加えて、**紛らわしいもの**（末尾に `/` が付いた issuer）と **空文字**（`iss` が付いていない応答）を混ぜる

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

### 「互換性のため」の分岐で、違反を検出する

`validate/demo_test.go` の `resolveCallbackOptionalIss` は、`ResolveCallback` を「**`iss` が付いていなければ、`iss` の照合を飛ばす**」ように書き換えたものです。`iss` に対応していない OP でもログインできるように、という「互換性のため」の分岐で、実際に入れたくなる書き換えです。

```go:validate/demo_test.go
package validate

import (
	"net/url"
	"os"
	"strings"
	"testing"
	"unicode"
)

// わざとバグを入れた実装を、Lean のモデルと比べるデモ。
// 違反が見つかってテストが落ちるので、PBT_DEMO=1 のときだけ動かす。
//
//	PBT_DEMO=1 go test -run TestDemo_Redirect ./validate/   # make demo
//	PBT_DEMO=1 go test -run TestDemo_Verifier ./validate/   # make demo-pkce
//	PBT_DEMO=1 go test -run TestDemo_Callback ./validate/   # make demo-callback

// redirectAllowedNetURL は、RedirectAllowed のループバックの比較を、
// 文字列の切り出しから net/url のパースに書き換えたもの（ホストとパスだけを比べ、ポートは見ない）。
func redirectAllowedNetURL(registered []string, uri string) bool {
	for _, r := range registered {
		if r == uri {
			return true
		}
		if strings.HasPrefix(r, loopback) && sameLoopbackNetURL(r, uri) {
			return true
		}
	}
	return false
}

func sameLoopbackNetURL(registered, uri string) bool {
	u, err := url.Parse(uri)
	if err != nil {
		return false
	}
	r, err := url.Parse(registered)
	if err != nil {
		return false
	}
	return u.Scheme == "http" && u.Hostname() == "127.0.0.1" && u.Path == r.Path
}

func TestDemo_RedirectNetURL_MatchesLean(t *testing.T) {
	if os.Getenv("PBT_DEMO") == "" {
		t.Skip("PBT_DEMO=1 で実行すると、Lean のモデルとの食い違いが表示される")
	}
	checkRedirectMatchesLean(t, redirectAllowedNetURL)
}

// verifierValidUnicode は、VerifierValid の文字の判定を、
// unicode.IsLetter と unicode.IsDigit で書き直したもの（長さは len でバイト数を数える）。
func verifierValidUnicode(v string) bool {
	if len(v) < 43 || len(v) > 128 {
		return false
	}
	for _, c := range v {
		if !unicode.IsLetter(c) && !unicode.IsDigit(c) && !strings.ContainsRune("-._~", c) {
			return false
		}
	}
	return true
}

func TestDemo_VerifierUnicode_MatchesLean(t *testing.T) {
	if os.Getenv("PBT_DEMO") == "" {
		t.Skip("PBT_DEMO=1 で実行すると、Lean のモデルとの食い違いが表示される")
	}
	checkVerifierMatchesLean(t, verifierValidUnicode)
}

// resolveCallbackOptionalIss は、ResolveCallback を「iss が付いていなければ、iss の照合を飛ばす」ように書き換えたもの。
// RFC 9207 に対応していない OP との互換性のつもりで入れがちな分岐。
func resolveCallbackOptionalIss(pending []Pending, state, iss string) (int, bool) {
	for i, p := range pending {
		if p.State == state {
			if p.State != "" && (iss == "" || p.Issuer == iss) {
				return i, true
			}
			return 0, false
		}
	}
	return 0, false
}

func TestDemo_CallbackOptionalIss_MatchesLean(t *testing.T) {
	if os.Getenv("PBT_DEMO") == "" {
		t.Skip("PBT_DEMO=1 で実行すると、Lean のモデルとの食い違いが表示される")
	}
	checkCallbackMatchesLean(t, resolveCallbackOptionalIss)
}
```

`make demo-callback` で、この実装を Lean のモデルと比べます。

```console
$ make demo-callback
cd spec && lake build
Build completed successfully (18 jobs).
PBT_DEMO=1 go test -run TestDemo_Callback ./validate/
--- FAIL: TestDemo_CallbackOptionalIss_MatchesLean (0.06s)
    validate_test.go:178: [rapid] failed after 1 tests: ResolveCallback([{S1 http://localhost:9001}], "S1", "") = 0, Lean のモデルは none
        To reproduce, specify -run="TestDemo_CallbackOptionalIss_MatchesLean" -rapid.failfile="testdata/rapid/TestDemo_CallbackOptionalIss_MatchesLean/TestDemo_CallbackOptionalIss_MatchesLean-20261220170816-86415.fail" (or -rapid.seed=11903061625703736099)
        Failed test output:
    validate_test.go:184: [rapid] draw pending: []validate.Pending{validate.Pending{State:"S1", Issuer:"http://localhost:9001"}}
    validate_test.go:185: [rapid] draw callback state: "S1"
    validate_test.go:186: [rapid] draw use pending state: 0
    validate_test.go:189: [rapid] draw callback iss: ""
    validate_test.go:201: ResolveCallback([{S1 http://localhost:9001}], "S1", "") = 0, Lean のモデルは none
FAIL
FAIL	github.com/kokeshiM0chi/oidc-login-lean-pbt/validate	0.406s
FAIL
make: [demo-callback] Error 1 (ignored)
```

PBT が縮めた反例は、「進行中のログインが 1 つ（`state` は `S1`、OP は `http://localhost:9001`）で、`state=S1` で `iss` のないコールバックが来た」場合です。書き換えた実装は受け付け（番号 0）、Lean のモデルは受け付けません（`none`）。

この分岐があると、`iss` のない応答には mix-up 攻撃の対策が働きません。しかも RP は、`iss` のない応答がどの OP から来たのかを区別できないので、`iss` を付けると宣言した OP のログインについても、`iss` のない応答を受け付けてしまいます。サンプルの OP はすべて `iss` を付けると宣言しているので、RFC 9207 のとおり、`iss` のない応答は拒否しなければなりません。Lean の定理 `resolveCallback_rejects_missing_iss` が言っているのが、まさにこのことです。`iss` に対応していない OP を使いたい場合は、分岐で照合を飛ばすのではなく、OP ごとに `redirect_uri` を分けるなど、別の対策を使います。

## 連載のまとめ

4 回で扱った検証を、まとめておきます。

| 回 | 確かめる人 | 検証 | Lean の定理 | PBT で見つけたずれ |
| --- | --- | --- | --- | --- |
| 第 2 回 | OP | `redirect_uri` の完全一致（ループバックはポートのみ例外） | 危ない URI を受け付けない（2 つ）、受け付けるべき URI は受け付ける（2 つ） | `net/url` で比べる実装が `http://127.0.0.1/callback?` を受け付ける |
| 第 3 回 | OP | `code_verifier` の形式（43〜128 文字、unreserved のみ） | RFC の文章どおり、通る文字列はすべて ASCII | `unicode.IsLetter` と `len` の実装が `日` + `A` 40 個を受け付ける |
| 第 4 回 | RP | `state` と `iss` の照合 | 受け付けたら state と iss が一致、別の OP や iss なしの応答は拒否 | `iss` がなければ照合を飛ばす実装が、`iss` なしの応答を受け付ける |

どの回でも、次の分担は同じでした。

| | 確かめること | 確かめないこと |
| --- | --- | --- |
| Lean | ルール（モデル）が、どんな入力でも安全な性質を満たすこと | Go の実装がルールどおりか |
| PBT | Go の実装が、生成器の作った入力でルールと同じ判定をすること | 生成器が作らなかった入力 |
| 人 | ルールが RFC を正しく表しているか。定理が守りたい性質を言えているか。生成器が「正しい入力の近く」を十分に作るか | ― |

特に、生成器の作り方は毎回効きました。第 2 回は 50 回中 16 回から 50 回中 50 回、第 3 回は 50 回中 0 回から 50 回中 50 回に、バグを見つけられる回数が変わりました。紛らわしい入力は、いつも「正しい入力の近く」にあります。

この連載のサンプルが保証するのは、扱った文字列の検証だけで、アプリ全体が安全になるわけではありません（セッションの管理、鍵の管理、ID トークンの検証の細部などは対象外です）。それでも、仕様を Lean で書いて証明し、実装を PBT でその仕様と比べる、という組み合わせは、認証認可のように「少しのずれが脆弱性になる」コードを確かめる方法として使えると思います。

## 参考

- [RFC 9207: OAuth 2.0 Authorization Server Issuer Identification](https://www.rfc-editor.org/rfc/rfc9207)
- [RFC 9700: Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700)（4.4 Mix-Up Attacks、4.7 CSRF）
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html)
- [flyingmutant/rapid](https://github.com/flyingmutant/rapid)
