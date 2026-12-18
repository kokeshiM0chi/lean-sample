import LeanZ3Demo.Euler

/-!
# 人が書く主張: n² + n + 41 は素数

最初は `n ≤ 100` と書いていた。`lake build` が「この命題は偽」と判定してエラーになったので、
Z3 で反例を探し（`z3/euler.py`）、最小の反例 n = 40 の手前までに範囲を書き直した（`--fix-claim`）。
-/

namespace LeanZ3Demo.Euler

/-- 主張: 範囲内のどの n でも、n² + n + 41 は素数 -/
theorem euler_prime_in_range : ∀ n, n < 40 → IsPrime (euler n) := by
  intro n hn
  apply isPrimeUpTo_sound (b := 40)
  revert n
  decide +kernel

end LeanZ3Demo.Euler
