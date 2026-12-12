/-!
# 実装: 税込価格の計算

PR で変更されるのはこのファイルです。
-/
namespace SpecDemo.Tax

/-- 消費税 10% の税込価格（1 円未満四捨五入） -/
def taxIncluded (price : Nat) : Nat :=
  (price * 110 + 50) / 100

end SpecDemo.Tax
