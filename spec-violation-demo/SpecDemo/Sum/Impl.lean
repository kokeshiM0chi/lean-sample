/-!
# 実装: 0 から n までの和（公式で一度に計算する）

PR で変更されるのはこのファイルです。
-/
namespace SpecDemo.Sum

/-- ガウスの公式 `n(n+1)/2` で、ループを回さずに和を計算する -/
def sumFast (n : Nat) : Nat :=
  n * n / 2 + n / 2

end SpecDemo.Sum
