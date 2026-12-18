/-!
# 和の公式の分割バグ（連載おまけ4 の例）

`sumSplit n = n * n / 2 + n / 2` は、0 から n までの和 `sumTo n` と一致するか。
-/
namespace LeanZ3Demo.SumSplit

/-- `0 + 1 + ... + n`（仕様） -/
def sumTo : Nat → Nat
  | 0 => 0
  | n + 1 => sumTo n + (n + 1)

/-- PR の実装: 公式 n(n+1)/2 を分けて計算した -/
def sumSplit (n : Nat) : Nat := n * n / 2 + n / 2

/-- ガウスの公式（おまけ4 で数学的帰納法で証明したもの）。Z3 に `sumTo` を渡すときに使う -/
theorem two_mul_sumTo (n : Nat) : 2 * sumTo n = n * (n + 1) := by
  induction n with
  | zero => rfl
  | succ k ih =>
    rw [sumTo, Nat.mul_add, ih]
    grind

/-! ## Z3 の列挙で見えたパターンを、すべての n について証明する

Z3 が列挙した反例は 1, 3, 5, … と奇数ばかりだった（`z3/sum_split.py`）。
そこから「n が奇数のときに限って、仕様と一致しない」という予想を立て、Lean で証明する。 -/

/-- n × n と n の偶奇は同じ -/
theorem mul_self_mod_two (n : Nat) : n * n % 2 = n % 2 := by
  rcases Nat.mod_two_eq_zero_or_one n with h | h <;> simp [Nat.mul_mod, h]

/-- 分割した公式が仕様と一致しないのは、n が奇数のときちょうどその時だけ -/
theorem sumSplit_ne_iff_odd (n : Nat) : sumSplit n ≠ sumTo n ↔ n % 2 = 1 := by
  have h := two_mul_sumTo n
  have hsq : n * (n + 1) = n * n + n := Nat.mul_succ n n
  have hpar := mul_self_mod_two n
  unfold sumSplit
  omega

end LeanZ3Demo.SumSplit
