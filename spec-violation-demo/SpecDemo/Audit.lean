import Lean
import SpecDemo.Tax.Proof
import SpecDemo.Auth.Proof
import SpecDemo.Sum.Proof

/-!
# 監査: 証明が「ズル」をしていないか

`sorry` は `warningAsError = true` でエラーになりますが、PR が独自の `axiom` を追加したり、
`native_decide`（コンパイラを信頼する）を使ったりして仕様の証明を回避する可能性もあります。
そこで、仕様の定理が標準の 3 公理以外に依存していないことを CI で確認します。
-/
open Lean Elab Command

/-- 定理が許可された公理（`propext`, `Classical.choice`, `Quot.sound`）だけに依存していることを検査する -/
elab "#assert_trusted " id:ident : command => do
  let n ← liftCoreM <| realizeGlobalConstNoOverloadWithInfo id
  let axs ← liftCoreM <| collectAxioms n
  let allowed := [``propext, ``Classical.choice, ``Quot.sound]
  let bad := axs.filter (!allowed.contains ·)
  unless bad.isEmpty do
    throwError "{n} は許可されていない公理に依存しています: {bad}"

#assert_trusted SpecDemo.Tax.taxIncluded_spec
#assert_trusted SpecDemo.Auth.handle_spec
#assert_trusted SpecDemo.Sum.sumFast_spec
