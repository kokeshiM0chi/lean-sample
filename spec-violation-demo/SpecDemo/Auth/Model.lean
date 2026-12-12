/-!
# モデル: ドキュメント管理 API のデータ型

ユーザ ID とドキュメント ID を別々の型にしているので、
「ドキュメント ID とユーザ ID を取り違えて比較する」ミスは型エラーになります。
-/
namespace SpecDemo.Auth

structure UserId where
  val : Nat
  deriving DecidableEq, Repr

structure DocId where
  val : Nat
  deriving DecidableEq, Repr

structure User where
  id : UserId
  name : String
  deriving Repr

structure Document where
  id : DocId
  owner : UserId
  title : String
  body : String
  deriving DecidableEq, Repr

/-- データベース（簡単のためドキュメントのリスト） -/
abbrev DB := List Document

inductive ApiError
  | notFound
  | forbidden
  deriving DecidableEq, Repr

/-- API へのリクエスト（エンドポイント） -/
inductive Request
  /-- GET /docs/:id -/
  | getDoc (id : DocId)
  /-- GET /me/docs -/
  | listMyDocs
  /-- PUT /docs/:id -/
  | updateDoc (id : DocId) (body : String)
  /-- PATCH /docs/:id/title （タイトル変更 API を追加） -/
  | renameDoc (id : DocId) (title : String)
  deriving Repr

/-- API のレスポンス -/
inductive Response
  | doc (d : Document)
  | docs (ds : List Document)
  | ok
  | error (e : ApiError)
  deriving Repr

end SpecDemo.Auth
