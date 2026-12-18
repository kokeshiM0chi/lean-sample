/-!
# オイラーの素数生成式 n² + n + 41

「`n² + n + 41` は、どんな自然数 `n` でも素数になる」という主張を考えます。
n = 0 から 39 までは本当にすべて素数なので、テストを書くと全部通ってしまいます。
-/
namespace LeanZ3Demo.Euler

/-- 素数（仕様）: 2 以上で、2 以上 p 未満のどの数でも割り切れない -/
def IsPrime (p : Nat) : Prop :=
  2 ≤ p ∧ ∀ d, d < p → 2 ≤ d → p % d ≠ 0

/-- オイラーの多項式 -/
def euler (n : Nat) : Nat := n * n + n + 41

/-- 主張: どんな n でも `euler n` は素数 -/
def EulerClaim : Prop := ∀ n, IsPrime (euler n)

/-! ## 素数判定の計算（速く計算するための関数と、その正しさの証明） -/

/-- 2 以上 k 以下のどの数でも `p` が割り切れないなら `true` -/
def noDivisorUpTo (p : Nat) : Nat → Bool
  | 0 => true
  | k + 1 => (k + 1 < 2 || p % (k + 1) != 0) && noDivisorUpTo p k

theorem noDivisorUpTo_sound {p : Nat} (k : Nat) (h : noDivisorUpTo p k = true) :
    ∀ d, d ≤ k → 2 ≤ d → p % d ≠ 0 := by
  induction k with
  | zero => intro d hd h2; omega
  | succ k ih =>
    intro d hd h2
    simp only [noDivisorUpTo, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq,
      bne_iff_ne, ne_eq] at h
    by_cases hdk : d ≤ k
    · exact ih h.2 d hdk h2
    · have hd' : d = k + 1 := by omega
      subst hd'
      rcases h.1 with h1 | h1
      · omega
      · exact h1

/-- 素数判定の計算: `p < (b + 1)²` なら、割り切れるかを調べるのは `b` まで（`p` 自身は除く）で十分 -/
def isPrimeUpTo (p b : Nat) : Bool :=
  2 ≤ p && p < (b + 1) * (b + 1) && noDivisorUpTo p (min b (p - 1))

/-- 計算が `true` なら、仕様の意味で素数。
    `p = d × q` と割り切れるなら、`d` か `q` のどちらかは `b` 以下になる、という事実を使う。 -/
theorem isPrimeUpTo_sound {p b : Nat} (h : isPrimeUpTo p b = true) : IsPrime p := by
  simp only [isPrimeUpTo, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨h2, hsq⟩, hnd⟩ := h
  have hnd' := noDivisorUpTo_sound (min b (p - 1)) hnd
  refine ⟨h2, fun d hlt hd2 hmod => ?_⟩
  by_cases hdb : d ≤ b
  · exact hnd' d (by omega) hd2 hmod
  · -- d > b のときは、相方 q = p / d が b 以下の約数になる
    have hpq : d * (p / d) = p := Nat.mul_div_cancel' (Nat.dvd_of_mod_eq_zero hmod)
    generalize p / d = q at hpq
    have hq2 : 2 ≤ q := by
      rcases (by omega : q = 0 ∨ q = 1 ∨ 2 ≤ q) with h0 | h1 | h
      · subst h0; rw [Nat.mul_zero] at hpq; omega
      · subst h1; rw [Nat.mul_one] at hpq; omega
      · exact h
    have hqb : q ≤ b := by
      apply Nat.le_of_not_lt
      intro hbq
      have : (b + 1) * (b + 1) ≤ d * q := Nat.mul_le_mul (by omega) hbq
      omega
    have hqp : q ≤ p - 1 := by
      have : 2 * q ≤ d * q := Nat.mul_le_mul_right q hd2
      omega
    exact hnd' q (by omega) hq2 (Nat.mod_eq_zero_of_dvd ⟨d, by rw [← hpq, Nat.mul_comm]⟩)

/-! ## n = 0〜39 では本当に素数 -/

/-- n = 0〜39 では本当にすべて素数（テストを 40 個書いて全部通ったのと同じ状況） -/
theorem first_40_prime : ∀ n, n < 40 → IsPrime (euler n) := by
  intro n hn
  apply isPrimeUpTo_sound (b := 40)  -- euler 39 = 1601 < 41²
  revert n
  decide +kernel

/-! ## 反例の確認に使う補題 -/

/-- 約数 `d` が見つかれば、素数ではない -/
theorem not_prime_of_dvd {p : Nat} (d : Nat) (h2 : 2 ≤ d) (hlt : d < p) (hmod : p % d = 0) :
    ¬ IsPrime p :=
  fun h => h.2 d hlt h2 hmod

end LeanZ3Demo.Euler
