import SpecDemo.Sum.Spec
import SpecDemo.Sum.Impl

/-!
# 証明: 公式で計算した和が、1 つずつ足した和と一致すること

鍵になるのは `2 * sumTo n = n * (n + 1)` で、これを **数学的帰納法** で証明します。
-/
namespace SpecDemo.Sum

/-- 2 × (0 + 1 + ... + n) = n × (n + 1)。数学的帰納法で証明する -/
theorem two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  induction n with
  | zero =>
    -- 基底: n = 0 のとき、2 × 0 = 0 × 1
    rfl
  | succ k ih =>
    -- 帰納法の仮定 ih : 2 * sumTo k = k * (k + 1)
    -- 示すこと        : 2 * sumTo (k + 1) = (k + 1) * (k + 1 + 1)
    rw [sumTo, Nat.mul_add, ih]
    -- 残り: k * (k + 1) + 2 * (k + 1) = (k + 1) * (k + 1 + 1)
    grind

theorem sumFast_spec : SumSpec sumFast where
  correct n := by
    have h := two_mul_sumTo n
    unfold sumFast
    omega

end SpecDemo.Sum
