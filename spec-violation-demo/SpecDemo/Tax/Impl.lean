/-!
# 実装: 税込価格の計算

PR で変更されるのはこのファイルです。
-/
namespace SpecDemo.Tax

/-- 消費税 10% の税込価格（1 円未満切り捨て） -/
def taxIncluded (price : Nat) : Nat :=
  price * 110 / 100

end SpecDemo.Tax
