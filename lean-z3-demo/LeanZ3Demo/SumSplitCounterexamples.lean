import LeanZ3Demo.SumSplit

/-!
# Z3 が見つけた反例（z3/sum_split.py が自動生成）

Z3 の答えは信用せず、ここで Lean が 1 つずつ検査します。
-/
namespace LeanZ3Demo.SumSplit

theorem counterexample_1 : sumSplit 1 ≠ sumTo 1 := by decide

theorem counterexample_3 : sumSplit 3 ≠ sumTo 3 := by decide

theorem counterexample_5 : sumSplit 5 ≠ sumTo 5 := by decide

theorem counterexample_7 : sumSplit 7 ≠ sumTo 7 := by decide

theorem counterexample_9 : sumSplit 9 ≠ sumTo 9 := by decide

theorem counterexample_11 : sumSplit 11 ≠ sumTo 11 := by decide

theorem counterexample_13 : sumSplit 13 ≠ sumTo 13 := by decide

theorem counterexample_15 : sumSplit 15 ≠ sumTo 15 := by decide

theorem counterexample_17 : sumSplit 17 ≠ sumTo 17 := by decide

theorem counterexample_19 : sumSplit 19 ≠ sumTo 19 := by decide

theorem counterexample_21 : sumSplit 21 ≠ sumTo 21 := by decide

theorem counterexample_23 : sumSplit 23 ≠ sumTo 23 := by decide

theorem counterexample_25 : sumSplit 25 ≠ sumTo 25 := by decide

theorem counterexample_27 : sumSplit 27 ≠ sumTo 27 := by decide

theorem counterexample_29 : sumSplit 29 ≠ sumTo 29 := by decide

/-- 反例が 1 つあれば、「すべての n で一致する」は偽 -/
theorem sumSplit_not_correct : ¬ ∀ n, sumSplit n = sumTo n :=
  fun h => counterexample_1 (h 1)

/-- Z3 の列挙に漏れがない: n ≤ 30 で、反例として挙がらなかった n では一致する -/
theorem no_other_counterexample :
    ∀ n, n ≤ 30 → n ∉ [1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29] → sumSplit n = sumTo n := by
  decide +kernel

end LeanZ3Demo.SumSplit
