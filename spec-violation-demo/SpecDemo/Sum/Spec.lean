/-!
# 仕様: 0 から n までの和

仕様は「1 つずつ足す」という和の定義そのものです。
実装（`Impl.lean`）は import していません。
-/
namespace SpecDemo.Sum

/-- `0 + 1 + 2 + ... + n`。1 つずつ足していく、いちばん素直な定義 -/
def sumTo : Nat → Nat
  | 0 => 0
  | n + 1 => sumTo n + (n + 1)

/-- 和を計算する関数 `f` が満たすべき仕様: すべての `n` で、1 つずつ足した結果と一致する -/
structure SumSpec (f : Nat → Nat) : Prop where
  correct : ∀ n, f n = sumTo n

end SpecDemo.Sum
