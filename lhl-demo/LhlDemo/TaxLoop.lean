import LHL.Hoare.HoareHelpers
import LHL.Hoare.HoareSoundAndComplete

/-!
# LHL の例 1: カートの全商品に税込価格を付ける（証明できる版）

LHL では、検証したいコードを **LHL の小さな命令型言語** で書き（`Cmd`）、
仕様を **事前条件・事後条件のペア**（`Spec`、Hoare 3 つ組 `{P} c {Q}`）で書き、
`Holds spec program` を Lean で証明します。

`Holds` の意味（`LHL/Core.lean`）:
事前条件を満たすどの初期状態から `main` を実行しても、
* フォルト（配列の範囲外アクセス、ゼロ除算、`assert` 失敗など）を起こさず、
* 停止したなら、終了状態は事後条件を満たす。

元のコード（例えば Go）はこんなイメージです:

```go
for i := 0; i < n; i++ {
    a[i] = a[i] * 110 / 100   // 税込（10%、切り捨て）
}
r = i
```
-/

namespace LhlDemo.TaxLoop

open LHL

/-- `a[0..n)` の各価格を税込（`price * 110 / 100`、前の記事の `taxIncluded` と同じ式）に置き換え、処理件数を `r` に入れる。 -/
def mainBody : Cmd :=
  "i" ::= 0 ;;
  WHILE (V "i" <? G "n") (
    A "a" (V "i") ::= A "a" (V "i") * 110 / 100 ;;
    "i" ::= V "i" + 1) ;;
  "r" ::= V "i"

/-- 入力: グローバル変数 `n` と、長さ `n` のグローバル配列 `a`。 -/
def program : Program where
  ints := ["n"]
  arrays := [("a", G "n")]
  procs := [("main", proc [] ["i", "r"] mainBody)]
  main := "main"

/-- 仕様: どのセルも「元の価格 * 110 / 100」になり、配列の長さは変わらず、`r = n`。 -/
def spec : Spec where
  pre := fun σ => 0 ≤ σ.gv "n" ∧ (σ.arr "a").length = (σ.gv "n").toNat
  post := fun σ e =>
    (e.state.arr "a").length = (σ.arr "a").length ∧
    (∀ k : Nat, k < (σ.arr "a").length →
      (e.state.arr "a")[k]?.getD 0 =
        (σ.arr "a")[k]?.getD 0 * 110 / 100) ∧
    e.state.lv "r" = σ.gv "n"

open LHL.Hoare in
/-- Hoare 論理による証明。人間（または LLM）が書くのはループ不変条件だけで、
    残りの検証条件は `hoare_vcg` が生成し、`hoare_simp` / `hoare_arith` で閉じる。 -/
theorem program_ok : ProgramProvable spec program := by
  refine programProvable_of_main ⟨_, rfl, fun σ₀ hentry hpre => ?_⟩
  obtain ⟨hn, hlen⟩ := hpre
  generalize ha : σ₀.arr "a" = a₀ at hlen
  -- ループ不変条件: `a[0..i)` は税込済み、`a[i..)` は元のまま
  hoare_vcg [fun σ => σ.gv "n" = σ₀.gv "n" ∧ 0 ≤ σ.lv "i" ∧ σ.lv "i" ≤ σ.gv "n" ∧
    (σ.arr "a").length = a₀.length ∧
    ∀ k : Nat, k < a₀.length →
      (σ.arr "a")[k]?.getD 0 =
        if (k : Int) < σ.lv "i" then a₀[k]?.getD 0 * 110 / 100
        else a₀[k]?.getD 0]
  · intro σ ⟨hn', hi0, hin, hl, hcells⟩
    hoare_simp [spec, ha] at hn' hin hl hcells ⊢
    refine ⟨fun hlt => ?_, fun hge => ?_⟩
    · -- ループ 1 回分: 読み書きが配列の範囲内であること、不変条件が保たれること
      have hk : (σ.loc "i").toNat < a₀.length := by hoare_arith
      hoare_simp [hl, hk, hi0]
      refine ⟨by hoare_arith, by hoare_arith, by hoare_arith, fun k hk' => ?_⟩
      rw [hcells k hk', hcells _ hk]
      split <;> split <;> hoare_arith
    · -- ループを抜けたとき: `i = n` なので全セルが税込済み
      refine ⟨hl, fun k hk => ?_, by hoare_arith⟩
      rw [hcells k hk]
      split <;> hoare_arith
  · -- 初期状態が不変条件を満たす
    hoare_arith [ha]

/-- メタ理論（Hoare 論理の健全性）を通して、意味論上の `Holds` に落とす。 -/
theorem program_holds : Holds spec program :=
  LHL.Hoare.holds_of_programProvable program_ok

end LhlDemo.TaxLoop
