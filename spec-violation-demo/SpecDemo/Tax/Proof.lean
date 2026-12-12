import SpecDemo.Tax.Spec
import SpecDemo.Tax.Impl

/-!
# 証明: 実装が仕様を満たすこと

`lake build` のたびに検査されます。実装が仕様に反する変更を受けると、ここでビルドが失敗します。
証明は `omega`（線形算術の決定手続き）と `decide` に任せているので、
仕様を満たす範囲のリファクタリングなら証明を書き直さなくてもそのまま通ります。
-/
namespace SpecDemo.Tax

theorem taxIncluded_spec : TaxSpec taxIncluded where
  not_less p := by unfold taxIncluded; omega
  upper p := by unfold taxIncluded; omega
  lower p := by unfold taxIncluded; omega
  mono p q h := by unfold taxIncluded; omega
  samples := by decide

end SpecDemo.Tax
