---
title: 第1回 認証と認可、OIDC のログインの全体像 ― Lean と PBT で確かめる OIDC ログイン
tags:
  - OIDC
  - OAuth
  - 認証
  - lean4
  - Go
private: false
updated_at: '2026-12-20T17:21:18+09:00'
id: 277c399a1b5b936cb0fb
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

:::note info
**連載「Lean と PBT で確かめる OIDC ログイン」**

1. **第1回 認証と認可、OIDC のログインの全体像（この記事）**
2. [第2回 redirect_uri の完全一致と、オープンリダイレクト](https://qiita.com/kokeshiM0chi/items/760999e1e4bc1d580fa9)
3. [第3回 PKCE で認可コードの横取りを防ぐ](https://qiita.com/kokeshiM0chi/items/a186550b805d3ee97a2f)
4. [第4回 マルチログインと mix-up 攻撃：state と iss](https://qiita.com/kokeshiM0chi/items/a72a36c14055d62977ca)
:::

## はじめに

「Google でログイン」「GitHub でログイン」のようなボタンの裏では、**OpenID Connect（OIDC）** という仕組みが動いています。OIDC のログインには、`redirect_uri`・`state`・`code_verifier` など、決められた形式や一致を確かめなければいけない **文字列** がたくさん出てきます。この確かめ方を間違えると、他人のアカウントでログインされたり、認可コードを盗まれたりする脆弱性になります。

この連載では、そうした文字列の検証を 2 つの方法で確かめます。

| 方法 | 確かめること |
| --- | --- |
| **Lean の証明** | 検証の **仕様（モデル）** が、どんな文字列に対しても安全な性質を満たす |
| **Go のプロパティベーステスト（PBT）** | Go の **実装** が、ランダムに作った紛らわしい入力で、Lean のモデルと同じ判定をする |

第 1 回は、認証と認可の違いと OIDC のログインの流れを説明し、サンプルのアプリを手元で動かします。最後に、この連載で Lean と PBT をどう組み合わせるかを説明します。

- サンプルコード: https://github.com/kokeshiM0chi/oidc-login-lean-pbt
- 動かした環境: Go 1.26.4、Lean 4.36.0、rapid 1.3.0、go-oidc 3.22.0、go-jose 4.1.9

## 認証と認可

ログインの話では、よく似た 2 つの言葉が出てきます。

| | 認証（Authentication） | 認可（Authorization） |
| --- | --- | --- |
| 答える問い | **あなたは誰か** | **あなたに何を許すか** |
| 例 | ユーザー名とパスワードで、本人だと確かめる | 「このアプリに、私の Google カレンダーを読むことを許す」 |
| 代表的な仕組み | OpenID Connect（OIDC） | OAuth 2.0 |

**OAuth 2.0** は認可の仕組みです。ユーザーが、あるアプリ（クライアント）に「自分の代わりに、このデータにアクセスしてよい」と許可を与え、アプリはその証として **アクセストークン** を受け取ります。OAuth 2.0 そのものは「ユーザーが誰か」をアプリに伝える方法を決めていません。

**OIDC** は、OAuth 2.0 の上に **認証** を足したものです。アプリは、アクセストークンに加えて **ID トークン** を受け取ります。ID トークンは「どの OP が」「どのユーザーについて」「どのアプリのために」発行したかを書いた、署名付きの JSON（JWT）です。

OIDC では、登場人物を次のように呼びます。

| 呼び方 | 意味 | この連載のサンプル |
| --- | --- | --- |
| **OP**（OpenID Provider） | ユーザーをログインさせ、ID トークンを発行する側。Google や GitHub など | `cmd/op`（学習用の最小の OP） |
| **RP**（Relying Party） | OP にログインを任せるアプリ | `cmd/rp`（マルチログインのアプリ） |
| **エンドユーザー** | ブラウザでログインする人 | あなた |

## 認可コードフロー

OIDC のログインで一番よく使われるのが **認可コードフロー** です。ポイントは、ブラウザを通るのは使い捨ての **認可コード** だけで、ID トークンは RP が OP から **直接** 受け取ることです。

```mermaid
sequenceDiagram
  participant B as ブラウザ
  participant RP as RP (:8080)
  participant OP as OP (:9001)
  B->>RP: 1. 「OP-A でログイン」を押す
  Note over RP: state・nonce・code_verifier を作って覚える
  RP->>B: 2. OP の /authorize へリダイレクト
  B->>OP: 3. 認可リクエスト（client_id, redirect_uri, state, nonce, code_challenge）
  Note over OP: redirect_uri と code_challenge を検証
  OP->>B: 4. ログイン画面
  B->>OP: 5. ユーザー名とパスワード
  OP->>B: 6. redirect_uri へリダイレクト（code, state, iss）
  B->>RP: 7. /callback?code&state&iss
  Note over RP: state と iss を、覚えておいたものと照合
  RP->>OP: 8. /token（code, code_verifier）
  Note over OP: code_verifier と code_challenge を照合
  OP->>RP: 9. ID トークン
  Note over RP: 署名・iss・aud・exp・nonce を検証して、ログイン完了
```

この流れの中で、検証を間違えると脆弱性になる文字列が、この連載の題材です。

| 文字列 | どこで確かめるか | 間違えると | 連載 |
| --- | --- | --- | --- |
| `redirect_uri` | OP（手順 3） | 登録していない URL に認可コードが送られる（オープンリダイレクト） | 第 2 回 |
| `code_challenge` / `code_verifier`（PKCE） | OP（手順 3 と 8） | 盗んだ認可コードでトークンを取られる | 第 3 回 |
| `state` / `iss` | RP（手順 7） | 別のログインや別の OP の応答を受け付けてしまう（CSRF、mix-up） | 第 4 回 |

## サンプルを動かす

サンプルのリポジトリには、学習用の OP と、**複数の OP のアカウントを 1 つのセッションにつなげる**（マルチログイン）RP が入っています。OP を 2 つ（OP-A と OP-B）起動して試します。

必要なものは Go と Lean（[elan](https://github.com/leanprover/elan) でインストール）です。ターミナルを 3 つ開き、それぞれで次を実行します。

```console
$ make op-a
$ make op-b
$ make rp
```

http://localhost:8080 を開き、「op-a でログイン」から OP-A に alice / alice-pass でログインします。続けて「op-b でログイン」から OP-B に bob / bob-pass でログインすると、2 つのアカウントが 1 つのセッションにつながります。

| OP | iss | sub | name |
| --- | --- | --- | --- |
| op-a | http://localhost:9001 | alice | alice (OP-A) |
| op-b | http://localhost:9002 | bob | bob (OP-B) |

## Lean と PBT をどう組み合わせるか

### Lean: 仕様（モデル）を証明する

検証のルールを、Lean で **モデル** として書きます。例えば第 2 回で扱う `redirect_uri` なら、「登録済みの URI と完全一致するときだけ受け付ける。ただしループバック `http://127.0.0.1` はポート番号だけ違ってもよい」というルールです。そのうえで、「ループバック以外の URI は、登録済みの URI と完全一致しない限り受け付けない」のような **安全性の定理** を証明します。

証明は「どんな文字列に対しても」成り立つので、テストのように入力を選ぶ必要がありません。ただし、証明が保証するのは **Lean で書いたモデル** についてだけです。Go で書いた実装が、モデルと同じ判定をしているかは分かりません。

### PBT: Go の実装をモデルと比べる

そこで、Lean のモデルを **実行ファイル（オラクル）** にして、Go のテストから呼び出します。Go の PBT（[rapid](https://github.com/flyingmutant/rapid)）がランダムに作った入力を、Go の実装と Lean のモデルの両方に渡して、答えが一致するかを確かめます。

```mermaid
flowchart LR
  G["PBT が入力を作る<br/>（紛らわしい URI など）"] --> I["Go の実装<br/>validate.RedirectAllowed"]
  G --> M["Lean のモデル<br/>（オラクル）"]
  I --> C{"答えが一致？"}
  M --> C
  C -- 一致しない --> F["反例を小さく縮めて報告"]
```

オラクルは、標準入力から 1 行ずつ問い合わせを読み、モデルの答えを 1 行で返すだけのプログラムです。

<details><summary>Lean のオラクル spec/Main.lean（全文）</summary>

```lean:spec/Main.lean
import Spec

/-!
# Lean のモデルを実行するオラクル

Go の PBT から使う。標準入力から 1 行ずつ問い合わせを読み、モデルの答えを 1 行で返す。
フィールドはタブ区切り。

- `verifier <s>` → `true` / `false`
- `redirect <uri> <登録済み URI 1> <登録済み URI 2> ...` → `true` / `false`
- `callback <state> <iss> <state 1> <issuer 1> <state 2> <issuer 2> ...` → 番号 / `none`
-/

open Spec

def pendings : List String → List Pending
  | s :: i :: rest => ⟨s, i⟩ :: pendings rest
  | _ => []

def answer : List String → String
  | ["verifier", s] => toString (validVerifier s)
  | "redirect" :: u :: registered => toString (redirectAllowed registered u)
  | "callback" :: state :: iss :: rest =>
    match resolveCallback (pendings rest) state iss with
    | some k => toString k
    | none => "none"
  | _ => "error"

partial def loop (stdin : IO.FS.Stream) (stdout : IO.FS.Stream) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  let line := if line.endsWith "\n" then line.dropEnd 1 |>.toString else line
  stdout.putStrLn (answer (line.splitOn "\t"))
  stdout.flush
  loop stdin stdout

def main : IO Unit := do
  loop (← IO.getStdin) (← IO.getStdout)
```

</details>

Go のテストは、テストの間ずっとオラクルを 1 つ動かしておき、`ask` で問い合わせます。

<details><summary>Go からオラクルを呼ぶ validate/oracle_test.go（全文）</summary>

```go:validate/oracle_test.go
package validate

import (
	"bufio"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
	"sync"
	"testing"
)

// Lean のモデルを実行するオラクル（spec/Main.lean）を、テストの間ずっと 1 つ動かしておく。
// 先に `cd spec && lake build` でビルドしておく。

var oracle struct {
	mu  sync.Mutex
	in  io.WriteCloser
	out *bufio.Reader
}

func TestMain(m *testing.M) {
	path := os.Getenv("LEAN_ORACLE")
	if path == "" {
		path = "../spec/.lake/build/bin/oracle"
	}
	cmd := exec.Command(path)
	in, err := cmd.StdinPipe()
	if err != nil {
		panic(err)
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		panic(err)
	}
	if err := cmd.Start(); err != nil {
		fmt.Fprintf(os.Stderr, "Lean のオラクル %s を起動できません（cd spec && lake build でビルドしてください）: %v\n", path, err)
		os.Exit(1)
	}
	oracle.in, oracle.out = in, bufio.NewReader(out)
	code := m.Run()
	in.Close()
	cmd.Wait()
	os.Exit(code)
}

// failer は、*testing.T と *rapid.T の両方が満たすメソッド。
type failer interface {
	Helper()
	Fatal(args ...any)
	Fatalf(format string, args ...any)
}

// ask は、Lean のモデルに問い合わせて、答えの 1 行を返す。
func ask(t failer, fields ...string) string {
	t.Helper()
	for _, f := range fields {
		if strings.ContainsAny(f, "\t\n") {
			t.Fatalf("タブと改行はオラクルに渡せない: %q", f)
		}
	}
	oracle.mu.Lock()
	defer oracle.mu.Unlock()
	if _, err := io.WriteString(oracle.in, strings.Join(fields, "\t")+"\n"); err != nil {
		t.Fatal(err)
	}
	line, err := oracle.out.ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSuffix(line, "\n")
}
```

</details>

### まとめて実行する

`make check` で、Lean の証明、定理が `sorry`（証明の省略）に頼っていないことの確認、Go のテストをまとめて実行します。

<details><summary>make check の出力</summary>

```console
$ make check
cd spec && lake build
Build completed successfully (18 jobs).
cd spec && lake env lean Audit.lean | tee /dev/stderr | (! grep -q sorryAx)
'Spec.validVerifier_iff' depends on axioms: [propext, Classical.choice, Quot.sound]
'Spec.validVerifier_ascii' depends on axioms: [propext, Classical.choice, Quot.sound]
'Spec.redirect_exact_unless_loopback' depends on axioms: [propext, Classical.choice, Quot.sound]
'Spec.redirect_loopback_port_only' depends on axioms: [propext, Classical.choice, Quot.sound]
'Spec.resolveCallback_sound' depends on axioms: [propext, Quot.sound]
'Spec.resolveCallback_rejects_other_issuer' depends on axioms: [propext]
go vet ./...
go test -v ./...
?   	github.com/kokeshiM0chi/oidc-login-lean-pbt/cmd/op	[no test files]
?   	github.com/kokeshiM0chi/oidc-login-lean-pbt/cmd/rp	[no test files]
=== RUN   TestDemo_RedirectNetURL_MatchesLean
    demo_test.go:43: PBT_DEMO=1 で実行すると、Lean のモデルとの食い違いが表示される
--- SKIP: TestDemo_RedirectNetURL_MatchesLean (0.00s)
=== RUN   TestRedirectAllowed_Examples
--- PASS: TestRedirectAllowed_Examples (0.00s)
=== RUN   TestVerifierValid_Examples
--- PASS: TestVerifierValid_Examples (0.00s)
=== RUN   TestS256_RFC7636Example
--- PASS: TestS256_RFC7636Example (0.00s)
=== RUN   TestRedirectAllowed_MatchesLean
    validate_test.go:118: [rapid] OK, passed 100 tests (16.946875ms)
--- PASS: TestRedirectAllowed_MatchesLean (0.02s)
=== RUN   TestVerifierValid_MatchesLean
    validate_test.go:143: [rapid] OK, passed 100 tests (1.530625ms)
--- PASS: TestVerifierValid_MatchesLean (0.00s)
=== RUN   TestResolveCallback_MatchesLean
    validate_test.go:156: [rapid] OK, passed 100 tests (1.316958ms)
--- PASS: TestResolveCallback_MatchesLean (0.00s)
=== RUN   TestS256_ChallengeValid
    validate_test.go:185: [rapid] OK, passed 100 tests (1.035459ms)
--- PASS: TestS256_ChallengeValid (0.00s)
PASS
ok  	github.com/kokeshiM0chi/oidc-login-lean-pbt/validate	0.315s
```

</details>

`TestRedirectAllowed_MatchesLean` などの `_MatchesLean` のテストが、Go の実装と Lean のモデルを比べる PBT です。それぞれ 100 個のランダムな入力で、答えが一致しました。

### 違反を検出する

最後に、Go の実装が Lean のモデルからずれたときに、PBT がそれを見つけることを確かめます。`validate/demo_test.go` には、`redirect_uri` のループバックの比較を、文字列の切り出しから Go 標準の `net/url` のパースに書き換えた実装を置いてあります。一見、URL をきちんとパースするほうが正しそうに見える書き換えです。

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

`make demo` で、この実装を Lean のモデルと比べます。

```console
$ make demo
cd spec && lake build
Build completed successfully (18 jobs).
PBT_DEMO=1 go test -run TestDemo ./validate/
--- FAIL: TestDemo_RedirectNetURL_MatchesLean (0.10s)
    validate_test.go:118: [rapid] failed after 9 tests: RedirectAllowed(["http://127.0.0.1/callback"], "http://127.0.0.1/callback?") = true, Lean のモデルは false
        To reproduce, specify -run="TestDemo_RedirectNetURL_MatchesLean" -rapid.failfile="testdata/rapid/TestDemo_RedirectNetURL_MatchesLean/TestDemo_RedirectNetURL_MatchesLean-20261220094640-37772.fail" (or -rapid.seed=15098831365879598372)
        Failed test output:
    validate_test.go:119: [rapid] draw registered: []string{"http://127.0.0.1/callback"}
    validate_test.go:120: [rapid] draw uri: "http://127.0.0.1/callback?"
    validate_test.go:124: RedirectAllowed(["http://127.0.0.1/callback"], "http://127.0.0.1/callback?") = true, Lean のモデルは false
FAIL
FAIL	github.com/kokeshiM0chi/oidc-login-lean-pbt/validate	0.395s
FAIL
make: [demo] Error 1 (ignored)
```

PBT は、`http://127.0.0.1/callback?`（末尾に `?` が付いた URI）で、Go の実装と Lean のモデルの答えが食い違うことを見つけました。

- Lean のモデルは、文字の並びとして比べるので、登録済みの `http://127.0.0.1/callback` とは違う URI として **拒否** します。
- `net/url` でパースすると、`?` は空のクエリとして扱われ、パスは `/callback` で同じになるので **受け付けて** しまいます。

この書き換えでは、Lean の証明は何も変わらず通ります。証明しているのはモデルで、Go の実装ではないからです。実装がモデルからずれたことは、PBT が見つけてくれます。

## この連載が保証すること・しないこと

- 保証するのは、各回で扱う **文字列の検証** が、Lean で書いた仕様のとおりであることです。アプリ全体が安全になるわけではありません。セッションの管理、鍵の管理、CSRF 対策の残りの部分などは対象外です。
- PBT は、試した入力の範囲でしか一致を確かめられません。どんな入力を作るか（生成器）の設計も、レビューの対象になります。
- サンプルの OP と RP は学習用です。データはメモリに置いていて、本番では使えません。

## まとめ

- 認証は「あなたは誰か」、認可は「あなたに何を許すか」。OIDC は、認可の仕組みである OAuth 2.0 の上に、ID トークンで認証を足したものです。
- OIDC の認可コードフローでは、`redirect_uri`・PKCE・`state` / `iss` などの文字列の検証が、安全性を左右します。
- この連載では、検証の仕様を Lean で証明し、Go の実装がその仕様どおりかを PBT で確かめます。第 1 回では、`net/url` に書き換えた実装のずれを、PBT が `http://127.0.0.1/callback?` という反例で見つけました。

次回は、`redirect_uri` の完全一致とオープンリダイレクトを、Lean の定理と合わせて詳しく見ていきます。

## 参考

- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html)
- [RFC 6749: The OAuth 2.0 Authorization Framework](https://www.rfc-editor.org/rfc/rfc6749)
- [RFC 9700: Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700)
- [flyingmutant/rapid](https://github.com/flyingmutant/rapid) ― Go の PBT ライブラリ
