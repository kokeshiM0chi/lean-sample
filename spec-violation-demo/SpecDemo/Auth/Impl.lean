import SpecDemo.Auth.Model

/-!
# 実装: ドキュメント管理 API

PR で変更されるのはこのファイル（と、エンドポイントを追加するなら `Model.lean`）です。
-/
namespace SpecDemo.Auth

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
  | .renameDoc id title =>
    match findDoc db id with
    | none => (.error .notFound, db)
    | some _ =>
      (.ok, db.map fun x => if x.id = id then { x with title := title } else x)

end SpecDemo.Auth
