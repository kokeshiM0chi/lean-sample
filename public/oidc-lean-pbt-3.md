---
title: 第3回 PKCE で認可コードの横取りを防ぐ ― Lean と PBT で確かめる OIDC ログイン
tags:
  - OIDC
  - OAuth
  - PKCE
  - lean4
  - Go
private: false
updated_at: '2026-12-20T17:22:01+09:00'
id: a186550b805d3ee97a2f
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
3. **第3回 PKCE で認可コードの横取りを防ぐ（この記事）**
4. [第4回 マルチログインと mix-up 攻撃：state と iss](https://qiita.com/kokeshiM0chi/items/a72a36c14055d62977ca)
:::

## はじめに

第 2 回では、OP が `redirect_uri` を完全一致で確かめることで、認可コードが攻撃者のサーバーに **送られる** のを防ぎました。しかし、正しい `redirect_uri` に送られた認可コードでも、途中で **横取り** されることがあります。第 3 回は、横取りされた認可コードを使えなくする仕組み **PKCE**（ピクシー、Proof Key for Code Exchange、RFC 7636）を扱います。

- 認可コードは、どうやって横取りされるのか
- PKCE は、どうやってそれを防ぐのか（実際に OP に対して確かめる）
- `code_verifier` の形式のルールを Lean でどう書き、何を証明したのか
- Go の実装を PBT で確かめる。ここでも、生成器の作り方で結果がまったく変わった

サンプルコード: https://github.com/kokeshiM0chi/oidc-login-lean-pbt

## 認可コードの横取り

認可コードフローでは、認可コードはブラウザのリダイレクトで RP に届きます（第 1 回の図の手順 6）。その後 RP は、認可コードを OP のトークンエンドポイントに送り、ID トークンと引き換えます（手順 8）。

認可コードがブラウザを通る以上、途中で盗まれる可能性があります。RFC 7636 が最初に挙げているのは、スマホアプリの例です。

- スマホアプリは、`com.example.app:/callback` のような独自の URL スキームでリダイレクトを受け取ることがある
- 同じ URL スキームを登録した **悪いアプリ** が同じ端末に入っていると、リダイレクトをそちらが受け取ってしまうことがある
- 悪いアプリは、届いた認可コードを OP に送り、トークンを受け取れてしまう

サーバーで動く RP なら、引き換えのときに **クライアントシークレット**（RP だけが知る合言葉）を送ることで、「引き換えに来たのは本物の RP か」を OP が確かめられます。しかし、スマホアプリや SPA は、配布したアプリの中に合言葉を隠しきれません（アプリを解析すれば取り出せる）。こうした、シークレットを持てないクライアントを **公開クライアント** と呼びます。公開クライアントでは、認可コードを盗まれた時点で、トークンも取られてしまいます。

## PKCE の仕組み

PKCE は、ログインを始めるたびに、RP が **その場限りの合言葉** を作ることで、この問題を解決します。

| いつ | RP がすること | OP がすること |
| --- | --- | --- |
| ログイン開始（手順 2〜3） | ランダムな合言葉 **`code_verifier`** を作り、手元に隠しておく。OP には、そのハッシュ値 **`code_challenge`** = `BASE64URL(SHA256(code_verifier))` だけを送る | `code_challenge` を、これから発行する認可コードに結び付けて覚える |
| 引き換え（手順 8） | 認可コードと一緒に、隠しておいた `code_verifier` を送る | `SHA256(code_verifier)` を計算し、覚えておいた `code_challenge` と一致したときだけトークンを渡す |

- 認可コードを横取りした攻撃者は、`code_verifier` を持っていません。`code_verifier` はブラウザを通らず、RP の中にしかないからです。
- `code_challenge` はブラウザを通るので、攻撃者に見られるかもしれません。しかし、ハッシュ値から元の `code_verifier` は逆算できません。

たとえるなら、クリーニング店の引換券に「自分しか知らない合言葉」を足すようなものです。店には、合言葉を封をした形（ハッシュ値）でだけ預けておき、受け取るときに合言葉を言います。引換券だけを拾った人は、合言葉を知らないので受け取れません。

`code_challenge` の作り方には `S256`（SHA-256 のハッシュ）と `plain`（`code_verifier` をそのまま送る）がありますが、`plain` では `code_challenge` を見られた時点で `code_verifier` もばれるので、`S256` を使います。サンプルの OP は `S256` しか受け付けません。

OAuth 2.0 のセキュリティの指針（RFC 9700）では、公開クライアントは PKCE を **使わなければならず**、シークレットを持てるクライアントにも PKCE を **推奨** しています。今では、すべてのクライアントで使うものと考えてよい仕組みです。

## 実際に確かめる

`cmd/pkce-demo` は、OP-A に対して、次の 2 つを試すプログラムです。

1. 認可コードを横取りした攻撃者が、自分で作った `code_verifier` で引き換えようとする
2. 正しいアプリが、自分の `code_verifier` で引き換える

<details><summary>cmd/pkce-demo/main.go（全文）</summary>

```go:cmd/pkce-demo/main.go
// pkce-demo は、PKCE が認可コードの横取りを防ぐことを、学習用の OP に対して確かめる。
// 先に OP-A を起動しておく（make op-a）。
//
//	go run ./cmd/pkce-demo
//
// 1. 攻撃者が認可コードを横取りし、自分で作った code_verifier で引き換えようとする → 失敗する
// 2. 正しいアプリが、自分の code_verifier で引き換える → ID トークンを受け取れる
package main

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"

	"github.com/kokeshiM0chi/oidc-login-lean-pbt/validate"
)

const (
	clientID    = "demo-rp"
	redirectURI = "http://localhost:8080/callback"
)

var (
	op       = flag.String("op", "http://localhost:9001", "OP の issuer")
	user     = flag.String("user", "alice", "OP にログインするユーザー名")
	password = flag.String("password", "alice-pass", "そのユーザーのパスワード")
)

// リダイレクトを追わずに、Location を読めるようにする。
var client = &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error {
	return http.ErrUseLastResponse
}}

func main() {
	flag.Parse()

	fmt.Println("== 1. 攻撃者が認可コードを横取りする ==")
	verifier := newVerifier()
	fmt.Printf("正しいアプリの code_verifier（アプリの中だけにある）: %s\n", verifier)
	fmt.Printf("OP に送る code_challenge = S256(code_verifier): %s\n", validate.S256(verifier))
	code := login(verifier)
	fmt.Printf("ブラウザのリダイレクトで届いた認可コード（これを横取りされた）: %s\n", code)
	attacker := newVerifier()
	fmt.Printf("攻撃者は code_verifier を知らないので、自分で作ったもので引き換える: %s\n", attacker)
	status, body := exchange(code, attacker)
	fmt.Printf("トークンエンドポイントの応答: %d %s\n", status, body)

	fmt.Println()
	fmt.Println("== 2. 正しいアプリが引き換える ==")
	verifier = newVerifier()
	code = login(verifier)
	fmt.Printf("認可コード: %s\n", code)
	status, body = exchange(code, verifier)
	var tok struct {
		IDToken string `json:"id_token"`
	}
	json.Unmarshal([]byte(body), &tok)
	fmt.Printf("トークンエンドポイントの応答: %d（ID トークンの先頭 40 文字: %s...）\n", status, tok.IDToken[:40])
}

// newVerifier は、ランダムな code_verifier を作る（32 バイトを base64url にした 43 文字）。
func newVerifier() string {
	b := make([]byte, 32)
	rand.Read(b)
	v := base64.RawURLEncoding.EncodeToString(b)
	if !validate.VerifierValid(v) {
		log.Fatalf("code_verifier の形式が正しくない: %s", v)
	}
	return v
}

// login は、OP にログインし、redirect_uri に届いた認可コードを返す。
// ブラウザで /authorize のログイン画面を開く代わりに、認可リクエストのパラメータと
// ユーザー名・パスワードを、ログイン画面のフォームの送信先 /login に直接送る（OP は /login でもすべて検証し直す）。
func login(verifier string) string {
	form := url.Values{
		"response_type":         {"code"},
		"client_id":             {clientID},
		"redirect_uri":          {redirectURI},
		"scope":                 {"openid"},
		"state":                 {"demo-state"},
		"nonce":                 {"demo-nonce"},
		"code_challenge":        {validate.S256(verifier)},
		"code_challenge_method": {"S256"},
		"username":              {*user},
		"password":              {*password},
	}
	resp, err := client.PostForm(*op+"/login", form)
	if err != nil {
		log.Fatal(err)
	}
	resp.Body.Close()
	loc, err := url.Parse(resp.Header.Get("Location"))
	if err != nil || loc.Query().Get("code") == "" {
		log.Fatalf("認可コードを受け取れない: %d %s", resp.StatusCode, resp.Header.Get("Location"))
	}
	return loc.Query().Get("code")
}

// exchange は、認可コードと code_verifier をトークンエンドポイントに送る。
func exchange(code, verifier string) (int, string) {
	resp, err := client.PostForm(*op+"/token", url.Values{
		"grant_type":    {"authorization_code"},
		"code":          {code},
		"redirect_uri":  {redirectURI},
		"client_id":     {clientID},
		"code_verifier": {verifier},
	})
	if err != nil {
		log.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, strings.TrimSpace(string(b))
}
```

</details>

OP-A を起動し（`make op-a`）、別のターミナルで実行します。

```console
$ make pkce-demo
go run ./cmd/pkce-demo
== 1. 攻撃者が認可コードを横取りする ==
正しいアプリの code_verifier（アプリの中だけにある）: qFVrojPGdq6EoeKdKaMa9UZjbVNuw20Xu4iKTfjnSc4
OP に送る code_challenge = S256(code_verifier): 7Qbtd64s1rPzhqK62FbLR9uHeyCzUTzbUZ7DMFm7gfQ
ブラウザのリダイレクトで届いた認可コード（これを横取りされた）: -A4AFIdT-8a4jwcBkOG0tUxPbqPUokRu8lSp6R-urVA
攻撃者は code_verifier を知らないので、自分で作ったもので引き換える: lt-GzbLf8AicVXLDGUlM6tlqQKICIY303jCvsj3Wsfg
トークンエンドポイントの応答: 400 {"error":"invalid_grant"}

== 2. 正しいアプリが引き換える ==
認可コード: bEVLeEeHS6vuBfTwtnONvIXbJys2YX0qMgc2QPgQ2Lo
トークンエンドポイントの応答: 200（ID トークンの先頭 40 文字: eyJhbGciOiJSUzI1NiIsImtpZCI6Ikw3RUIwNFFB...）
```

横取りした認可コードは、正しい `code_verifier` がないので `invalid_grant`（400）で拒否されました。正しいアプリは、ID トークンを受け取れています。

OP のトークンエンドポイント（`cmd/op/main.go` の `token`）は、次の順に確かめています。

- 認可コードが存在し、期限が切れていない（認可コードは 1 回使うと消す）
- `client_id` と `redirect_uri` が、認可リクエストのときと同じ
- `code_verifier` の **形式** が正しい（`validate.VerifierValid`）
- `S256(code_verifier)` が、認可リクエストのときの `code_challenge` と一致する（`validate.S256`）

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

## code_verifier の形式

RFC 7636 は、`code_verifier` の形式を次のように決めています（4.1）。

```
code-verifier = 43*128unreserved
unreserved    = ALPHA / DIGIT / "-" / "." / "_" / "~"
```

- 長さは 43〜128 文字
- 使える文字は、英字（A〜Z、a〜z）、数字（0〜9）、`-`、`.`、`_`、`~` だけ

RFC 7636 は、32 バイトの乱数を base64url にした 43 文字を `code_verifier` にすることを推奨しています。`cmd/pkce-demo` の `newVerifier` も、この作り方です。

形式を確かめる理由は、乱数の弱い `code_verifier`（短すぎるもの）を受け付けないためと、仕様にない文字を受け付けて、実装ごとに扱いがずれるのを防ぐためです。

## Lean で仕様を書く

```lean:spec/Spec/Verifier.lean
/-!
# PKCE の code_verifier（RFC 7636 4.1）

code-verifier = 43*128unreserved
unreserved    = ALPHA / DIGIT / "-" / "." / "_" / "~"
-/

namespace Spec

/-- RFC 3986 の unreserved な文字。 -/
def unreserved (c : Char) : Bool :=
  ('A' ≤ c && c ≤ 'Z') || ('a' ≤ c && c ≤ 'z') || ('0' ≤ c && c ≤ '9') ||
  c == '-' || c == '.' || c == '_' || c == '~'

/-- code_verifier の形式の検証。長さは文字数で数える。 -/
def validVerifier (s : String) : Bool :=
  43 ≤ s.length && s.length ≤ 128 && s.toList.all unreserved

/-- 検証を通る ⇔ 長さが 43〜128 で、すべての文字が unreserved。 -/
theorem validVerifier_iff (s : String) :
    validVerifier s = true ↔
      43 ≤ s.length ∧ s.length ≤ 128 ∧ ∀ c ∈ s.toList, unreserved c = true := by
  simp [validVerifier, and_assoc]

/-- unreserved な文字は ASCII（コードポイントが 128 未満）。 -/
theorem unreserved_ascii (c : Char) (h : unreserved c = true) : c.toNat < 128 := by
  simp only [unreserved, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  rcases h with ((((((⟨_, h⟩ | ⟨_, h⟩) | ⟨_, h⟩) | h) | h) | h) | h)
  all_goals first
    | (subst h; decide)
    | (simp only [Char.le_def] at h; simp only [Char.toNat]; revert h; generalize c.val = v; intro h
       simp [UInt32.le_iff_toNat_le] at h; omega)

/-- 検証を通る code_verifier は、すべての文字が ASCII。 -/
theorem validVerifier_ascii (s : String) (h : validVerifier s = true) :
    ∀ c ∈ s.toList, c.toNat < 128 := by
  intro c hc
  exact unreserved_ascii c (((validVerifier_iff s).mp h).2.2 c hc)

end Spec
```

| 定義・定理 | 意味 |
| --- | --- |
| `unreserved` | RFC 3986 の unreserved な文字（英数字と `-._~`）か |
| `validVerifier` | 長さ（**文字数**）が 43〜128 で、すべての文字が unreserved か |
| `validVerifier_iff` | 検証を通る ⇔ 長さが 43〜128 で、すべての文字が unreserved。`validVerifier` の定義が RFC の文章どおりであることを、`Bool` の計算から命題の形に言い直している |
| `unreserved_ascii` | unreserved な文字は ASCII（コードポイントが 128 未満） |
| `validVerifier_ascii` | 検証を通る `code_verifier` は、すべての文字が ASCII |

`validVerifier_ascii` は、実装で起きやすいずれに関係します。Go の `len(s)` は文字列の **バイト数** を返します。ASCII の文字は 1 文字 1 バイトなので、検証を通る `code_verifier` については「文字数 = バイト数」が成り立ちます。逆に、ASCII 以外の文字（`é` は 2 バイト、`日` は 3 バイト）を通してしまう実装では、文字数とバイト数がずれ、長さの検証まで仕様からずれます。この後の PBT で見つかるのが、まさにこのずれです。

## Go で実装する

```go:validate/verifier.go
package validate

import (
	"crypto/sha256"
	"encoding/base64"
	"unicode/utf8"
)

// VerifierValid は、PKCE の code_verifier の形式を確かめる（RFC 7636 4.1）。
// 長さは 43〜128 文字で、使える文字は英数字と "-._~" だけ。
// Lean のモデル: Spec.validVerifier（spec/Spec/Verifier.lean）
func VerifierValid(v string) bool {
	n := utf8.RuneCountInString(v)
	if n < 43 || n > 128 {
		return false
	}
	for _, c := range v {
		if !unreserved(c) {
			return false
		}
	}
	return true
}

func unreserved(c rune) bool {
	return 'A' <= c && c <= 'Z' || 'a' <= c && c <= 'z' || '0' <= c && c <= '9' ||
		c == '-' || c == '.' || c == '_' || c == '~'
}

// S256 は、code_verifier から code_challenge を作る（BASE64URL(SHA256(verifier))、パディングなし）。
func S256(verifier string) string {
	sum := sha256.Sum256([]byte(verifier))
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

// ChallengeValid は、S256 の code_challenge の形式を確かめる。
// SHA-256 の 32 バイトを base64url にすると 43 文字になり、使う文字は unreserved に含まれる。
func ChallengeValid(c string) bool {
	if len(c) != 43 {
		return false
	}
	for _, r := range c {
		if !unreserved(r) || r == '.' || r == '~' {
			return false
		}
	}
	return true
}
```

長さは `utf8.RuneCountInString` で **文字数** を数え、文字は `unreserved` で 1 文字ずつ確かめます。

## PBT で Go の実装を Lean のモデルと比べる

第 2 回と同じく、PBT が作った文字列を Go の実装と Lean のモデル（オラクル）の両方に渡し、答えが一致するかを比べます。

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

### よくある書き換えで、違反を検出する

`validate/demo_test.go` の `verifierValidUnicode` は、文字の判定を Go 標準の `unicode.IsLetter` と `unicode.IsDigit` で書き直し、長さを `len` で数えるようにしたものです。「英字か数字か」を標準ライブラリで判定するのは、自然な書き換えに見えます。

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

`make demo-pkce` で、この実装を Lean のモデルと比べます。

```console
$ make demo-pkce
cd spec && lake build
Build completed successfully (18 jobs).
PBT_DEMO=1 go test -run TestDemo_Verifier ./validate/
--- FAIL: TestDemo_VerifierUnicode_MatchesLean (0.10s)
    validate_test.go:157: [rapid] failed after 8 tests: VerifierValid("日AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")（41 文字、43 バイト）= true, Lean のモデルは false
        To reproduce, specify -run="TestDemo_VerifierUnicode_MatchesLean" -rapid.failfile="testdata/rapid/TestDemo_VerifierUnicode_MatchesLean/TestDemo_VerifierUnicode_MatchesLean-20261220114926-76560.fail" (or -rapid.seed=588390297898029617)
        Failed test output:
    validate_test.go:158: [rapid] draw verifier: "日AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
    validate_test.go:162: VerifierValid("日AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")（41 文字、43 バイト）= true, Lean のモデルは false
FAIL
FAIL	github.com/kokeshiM0chi/oidc-login-lean-pbt/validate	0.406s
FAIL
make: [demo-pkce] Error 1 (ignored)
```

PBT が縮めた反例は、`日` の後ろに `A` が 40 個続く文字列（41 文字、43 バイト）です。ここには、2 つのずれが同時に出ています。

| | Lean のモデル | 書き換えた実装 |
| --- | --- | --- |
| 長さ | 41 **文字** なので、43 文字に足りない | `len` は 43 **バイト** なので、長さは足りている |
| `日` | unreserved ではない | `unicode.IsLetter('日')` は `true`（漢字も「文字」） |
| 判定 | **拒否** | **受け付ける** |

`unicode.IsLetter` の「文字」は、英字だけでなく、漢字やアクセント付きの文字など、Unicode で文字とされるものすべてです。RFC の `ALPHA` は ASCII の英字だけなので、ここで仕様とずれます。

### 生成器の作り方で、結果がまったく変わる

実は、最初に書いた生成器では、このバグを **まったく見つけられません** でした。最初の生成器は、unreserved な文字と紛らわしい文字（`+` `/` `=` 空白、`é` `日` `ａ`）から、**1 文字ずつ独立に** 選んで文字列を作るものでした。

この作り方だと、43 文字以上の文字列のどこかに、ほぼ必ず `+` や空白が入ります。`+` や空白は、Lean のモデルも書き換えた実装も拒否するので、答えは「どちらも拒否」で一致してしまいます。ずれが出るのは、**`é` や `日` が入っていて、それ以外はすべて正しい文字** という入力だけなのに、そういう入力がほとんど作られないのです。

そこで今の生成器 `genVerifier` は、**正しい形式の `code_verifier` を作ってから、0〜2 文字だけ紛らわしい文字に変える** ようにしました。長さも、境界（43 と 128）の前後の 40〜131 文字にしています。第 2 回の `redirect_uri` の生成器で「登録済みの URI を少しだけ変える」ようにしたのと、同じ考え方です。

シードを 1〜50 に変えて 50 回ずつ実行し、バグを見つけた回数を数えました。

<details><summary>測定用のテスト validate/measure_pkce_test.go（全文）</summary>

```go:validate/measure_pkce_test.go
package validate

// code_verifier の生成器の作り方で、PBT がバグを見つけられる割合がどう変わるかを測る。
// MEASURE=1 のときだけ動かす（make measure-pkce）。

import (
	"os"
	"testing"

	"pgregory.net/rapid"
)

// 最初の生成器: 文字を 1 文字ずつ独立に選ぶ（今の genVerifier に変える前のもの）。
func genVerifierOld() *rapid.Generator[string] {
	chars := rapid.OneOf(
		rapid.RuneFrom([]rune("ABCXYZabcxyz0189-._~")),
		rapid.RuneFrom([]rune("+/= é日ａ")),
	)
	return rapid.StringOfN(chars, 0, 140, -1)
}

// TestMeasureVerifierOld は、最初の生成器で、unicode で書き換えた実装を Lean のモデルと比べる。
func TestMeasureVerifierOld(t *testing.T) {
	if os.Getenv("MEASURE") == "" {
		t.Skip()
	}
	rapid.Check(t, func(t *rapid.T) {
		v := genVerifierOld().Draw(t, "verifier")
		if verifierValidUnicode(v) != (ask(t, "verifier", v) == "true") {
			t.Fatalf("VerifierValid(%q) の判定が Lean のモデルと違う", v)
		}
	})
}

// TestMeasureVerifierNew は、今の生成器（genVerifier）で、同じ実装を Lean のモデルと比べる。
func TestMeasureVerifierNew(t *testing.T) {
	if os.Getenv("MEASURE") == "" {
		t.Skip()
	}
	checkVerifierMatchesLean(t, verifierValidUnicode)
}
```

</details>

```console
$ make measure-pkce
cd spec && lake build
Build completed successfully (18 jobs).
Old: 50 回中 0 回で検出
New: 50 回中 50 回で検出
```

| 生成器 | バグを見つけた回数 |
| --- | --- |
| 最初の生成器（文字を 1 文字ずつ独立に選ぶ） | 50 回中 0 回 |
| 今の生成器（正しい形式から 0〜2 文字だけ変える） | 50 回中 50 回 |

最初の生成器でも、PBT 自体は毎回「OK, passed 100 tests」と表示して通ります。**通ったことは、生成器が作った入力の範囲で一致したことしか意味しない** のは、第 2 回と同じです。紛らわしい入力は、「正しい入力の近く」にあります。

## PKCE・state・nonce の違い

OIDC のログインには、ランダムな値を使う仕組みがほかにもあります。役割が違うので、整理しておきます。

| 値 | 作る人 | 守るもの | 確かめる人 | 連載 |
| --- | --- | --- | --- | --- |
| `code_verifier` / `code_challenge`（PKCE） | RP | 認可コード（横取りされても引き換えられない） | OP（トークンエンドポイント） | 第 3 回 |
| `state` | RP | コールバック（RP が始めたログインへの応答か） | RP | 第 4 回 |
| `nonce` | RP | ID トークン（今回のログインのために発行されたか） | RP | ― |

## Lean・PBT・人の役割

| | 確かめること | 確かめないこと |
| --- | --- | --- |
| Lean | `code_verifier` の形式のルールが、RFC の文章どおりであること（`validVerifier_iff`）。通る文字列はすべて ASCII であること | Go の実装がルールどおりか。SHA-256 や base64url の実装が正しいか |
| PBT | Go の実装が、生成器の作った入力でルールと同じ判定をすること。`S256` で作った `code_challenge` の形式が正しいこと | 生成器が作らなかった入力 |
| 人 | ルールが RFC 7636 を正しく表しているか。生成器が「正しい入力の近く」を十分に作るか | ― |

## まとめ

- 認可コードはブラウザを通るので、横取りされることがある。シークレットを持てない公開クライアントでは、横取りされた時点でトークンも取られる。
- PKCE は、RP がログインのたびに `code_verifier` を作り、OP にはそのハッシュ値 `code_challenge` だけを送ることで、横取りされた認可コードを引き換えられなくする。実際に、横取りした認可コードの引き換えが `invalid_grant` で拒否されることを確かめた。
- `code_verifier` の形式のルールを Lean で書き、RFC の文章どおりであることと、通る文字列がすべて ASCII であることを証明した。
- `unicode.IsLetter` と `len` で書き換えた実装のずれを、PBT が `日` + `A` 40 個（41 文字、43 バイト）という反例で見つけた。生成器を「正しい形式から少しだけ変える」作り方にしたことで、見つけられた回数は 50 回中 0 回から 50 回中 50 回になった。

次回は、複数の OP でログインできる RP で起きる mix-up 攻撃と、`state` と `iss` の照合を扱います。

## 参考

- [RFC 7636: Proof Key for Code Exchange by OAuth Public Clients](https://www.rfc-editor.org/rfc/rfc7636)（1、4.1、4.2）
- [RFC 9700: Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700)（2.1.1）
- [RFC 3986: Uniform Resource Identifier (URI): Generic Syntax](https://www.rfc-editor.org/rfc/rfc3986)（2.3 unreserved）
- [flyingmutant/rapid](https://github.com/flyingmutant/rapid)
