import LeanZ3Demo.Euler

/-!
# Z3 が見つけた反例（z3/euler.py が自動生成）

n ≤ 100 で、`euler n` が素数にならない n を Z3 が列挙した結果です。
Z3 の答えは信用せず、ここで Lean が 1 つずつ検査します。
-/
namespace LeanZ3Demo.Euler

/-- n = 40: euler 40 = 1681 = 41 × 41 -/
theorem counterexample_40 : ¬ IsPrime (euler 40) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 41: euler 41 = 1763 = 41 × 43 -/
theorem counterexample_41 : ¬ IsPrime (euler 41) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 44: euler 44 = 2021 = 43 × 47 -/
theorem counterexample_44 : ¬ IsPrime (euler 44) :=
  not_prime_of_dvd 43 (by decide) (by decide) (by decide)

/-- n = 49: euler 49 = 2491 = 47 × 53 -/
theorem counterexample_49 : ¬ IsPrime (euler 49) :=
  not_prime_of_dvd 47 (by decide) (by decide) (by decide)

/-- n = 56: euler 56 = 3233 = 53 × 61 -/
theorem counterexample_56 : ¬ IsPrime (euler 56) :=
  not_prime_of_dvd 53 (by decide) (by decide) (by decide)

/-- n = 65: euler 65 = 4331 = 61 × 71 -/
theorem counterexample_65 : ¬ IsPrime (euler 65) :=
  not_prime_of_dvd 61 (by decide) (by decide) (by decide)

/-- n = 76: euler 76 = 5893 = 71 × 83 -/
theorem counterexample_76 : ¬ IsPrime (euler 76) :=
  not_prime_of_dvd 71 (by decide) (by decide) (by decide)

/-- n = 81: euler 81 = 6683 = 41 × 163 -/
theorem counterexample_81 : ¬ IsPrime (euler 81) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 82: euler 82 = 6847 = 41 × 167 -/
theorem counterexample_82 : ¬ IsPrime (euler 82) :=
  not_prime_of_dvd 41 (by decide) (by decide) (by decide)

/-- n = 84: euler 84 = 7181 = 43 × 167 -/
theorem counterexample_84 : ¬ IsPrime (euler 84) :=
  not_prime_of_dvd 43 (by decide) (by decide) (by decide)

/-- n = 87: euler 87 = 7697 = 43 × 179 -/
theorem counterexample_87 : ¬ IsPrime (euler 87) :=
  not_prime_of_dvd 43 (by decide) (by decide) (by decide)

/-- n = 89: euler 89 = 8051 = 83 × 97 -/
theorem counterexample_89 : ¬ IsPrime (euler 89) :=
  not_prime_of_dvd 83 (by decide) (by decide) (by decide)

/-- n = 91: euler 91 = 8413 = 47 × 179 -/
theorem counterexample_91 : ¬ IsPrime (euler 91) :=
  not_prime_of_dvd 47 (by decide) (by decide) (by decide)

/-- n = 96: euler 96 = 9353 = 47 × 199 -/
theorem counterexample_96 : ¬ IsPrime (euler 96) :=
  not_prime_of_dvd 47 (by decide) (by decide) (by decide)

/-- 反例が 1 つあれば、「どんな n でも素数」という主張は偽 -/
theorem euler_claim_false : ¬ EulerClaim :=
  fun h => counterexample_40 (h 40)

/-- Z3 の列挙に漏れがない: n ≤ 100 で、反例として挙がらなかった n はすべて素数 -/
theorem no_other_counterexample :
    ∀ n, n ≤ 100 → n ∉ [40, 41, 44, 49, 56, 65, 76, 81, 82, 84, 87, 89, 91, 96] → IsPrime (euler n) := by
  intro n hn hnot
  apply isPrimeUpTo_sound (b := 101)  -- euler n < (102)²
  revert n
  decide +kernel

end LeanZ3Demo.Euler
