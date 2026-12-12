import SpecDemo.Auth.Model

/-!
# 仕様: 認可（ユーザ A はユーザ B のドキュメントにアクセスできない）

API の実装はリクエストを処理する関数 `handle : DB → User → Request → Response × DB` です。
戻り値はレスポンスと、更新後の DB の組です。

仕様は **どのリクエストに対しても** 成り立つように書きます。
そのため、エンドポイントを追加する PR も自動的に検査の対象になります。
-/
namespace SpecDemo.Auth

/-- レスポンスでユーザに見えるドキュメント。

ワイルドカード `_` を使わずに全コンストラクタを列挙しています。
`Response` に新しい種類が増えたら、ここがコンパイルエラーになって仕様の見直しを強制します。
`_ => []` と書いてしまうと、新しいレスポンス経由の漏洩を見逃す「仕様の穴」になります。 -/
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

/-- 認可の仕様 -/
structure AuthzSpec (handle : Handler) : Prop where
  confidentiality : Confidentiality handle
  integrity : Integrity handle

end SpecDemo.Auth
