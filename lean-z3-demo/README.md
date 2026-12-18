# lean-z3-demo: Lean は反例の存在を検知し、Z3 が具体的に探す

Lean は、偽の主張を書くとビルドを止めて「反例がある」ことを検知します（どの n かは教えてくれない）。
Z3 はその反例を具体的に列挙します。Z3 の結果を手がかりに主張を書き直すと、ビルドが通ります。
Z3 が見つけた反例は Lean の定理として書き出し、最後に Lean が確かめます。

| 題材 | Lean | Z3 |
| --- | --- | --- |
| オイラーの素数生成式 `n² + n + 41` | 主張「n ≤ 100 なら素数」は `decide` が偽と判定してビルドエラー。範囲を n < 40 に直すと通る（`EulerClaim.lean`）。Z3 の反例と「漏れがないこと」を検査 | `z3/euler.py`: n ≤ 100 で素数にならない n を列挙（14 個、最小は n = 40）。`--fix-claim` で主張の範囲を書き直す |
| 和の公式の分割バグ `n*n/2 + n/2` | `omega` が反例の条件を出す。Z3 の反例を検査し、「奇数のときだけ」をすべての n で証明（`sumSplit_ne_iff_odd`） | `z3/sum_split.py`: omega の条件だけの解（偽物）と、本当の関係を足した反例（奇数）を列挙 |

## 実行

```sh
pip install z3-solver          # Z3 の Python バインディング
cd lean-z3-demo
lake build                     # 書き直し済みの状態なので、ビルドは通る
```

題材 1 の流れを最初から試すには:

1. `LeanZ3Demo/EulerClaim.lean` の `n < 40` を `n ≤ 100` に、`(b := 40)` を `(b := 101)` に書き換える
2. `lake build` → 「偽」と判定されてエラー
3. `python3 z3/euler.py --fix-claim` → 反例を列挙し、`EulerCounterexamples.lean` を書き出し、主張の範囲を `n < 40` に書き直す
4. `lake build` → 通る

`python3 z3/sum_split.py` は、反例を列挙して `SumSplitCounterexamples.lean` を書き出します。

`*Counterexamples.lean` は生成物ですが、Z3 がなくても `lake build` で検査できるようにコミットしています。

解説記事: [`../public/lean-z3-counterexamples.md`](../public/lean-z3-counterexamples.md)
