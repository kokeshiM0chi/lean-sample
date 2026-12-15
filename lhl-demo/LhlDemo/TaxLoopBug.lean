import LhlDemo.TaxLoop

/-!
# LHL の例 2: off-by-one のバグを「反証」する

ループ条件を `i < n` から `i <= n` に変えた PR を想定します。

```go
for i := 0; i <= n; i++ {   // ← バグ
    a[i] = a[i] * 110 / 100
}
```

LHL では範囲外の読み出しは `readOutOfBounds` という **フォルト** なので、
`Holds` は成り立ちません。証明が通らないだけでなく、
**具体的な反例の実行（n = 0, a = []）を組み立てて `¬ Holds` を証明** できます。
code-proof スキルの breeze レーンが返す「bug confirmed」は、この形の定理です。
-/

namespace LhlDemo.TaxLoopBug

open LHL LhlDemo.TaxLoop

def buggyBody : Cmd :=
  "i" ::= 0 ;;
  WHILE (V "i" <=? G "n") (
    A "a" (V "i") ::= A "a" (V "i") * 110 / 100 ;;
    "i" ::= V "i" + 1) ;;
  "r" ::= V "i"

def buggyProgram : Program :=
  { program with procs := [("main", proc [] ["i", "r"] buggyBody)] }

/-- 反例の初期状態: すべてのグローバル変数が 0（`n = 0`）、配列はすべて空、ローカル変数は 0。 -/
def badEntry : State := ⟨⟨fun _ => 0, fun _ => []⟩, fun _ => 0⟩

theorem buggy_not_holds : ¬ Holds spec buggyProgram := by
  rintro ⟨proc, hp, H⟩
  cases hp
  -- `badEntry` は正しい初期状態（配列 `a` の長さ = n = 0）
  have hentry : IsEntryState buggyProgram badEntry := by
    refine ⟨_, _, rfl, fun ga => ?_⟩
    by_cases h : ga = "a"
    · subst h; rfl
    · simp [buggyProgram, program, findSize, Ne.symm h]
  -- 事前条件も満たす
  have hpre : spec.pre badEntry := by
    simp [spec, badEntry, State.gv, State.arr]
  -- 実際の実行: i := 0 → `0 <= 0` で 1 回目に入る → `a[0]` の読み出しが範囲外
  have hrun : BigStep buggyProgram.table buggyBody badEntry (.error .readOutOfBounds) :=
    .seq_ok (.lassign_ok rfl)
      (.seq_err
        (.while_true_err
          (by simp [evalBExpr, evalExpr, State.updLocal, upd, IntCmpOp.apply, badEntry])
          (.seq_err
            (.store_err_val (i := 0)
              (by simp [evalExpr, State.updLocal, upd])
              (by simp [evalExpr, State.updLocal, upd, badEntry])))))
  -- `Holds` ならフォルトは起きないはずなので矛盾
  obtain ⟨_, he, _⟩ := H badEntry hentry hpre _ hrun
  cases he

end LhlDemo.TaxLoopBug
