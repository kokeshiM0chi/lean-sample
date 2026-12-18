# lean-z3-demo: Z3 で反例を列挙し、Lean で検査する

| 題材 | Lean | Z3 |
| --- | --- | --- |
| オイラーの素数生成式 `n² + n + 41` | n = 0〜39 は素数と証明（`first_40_prime`）。Z3 の反例と「漏れがないこと」を検査 | `z3/euler.py`: n ≤ 100 で素数にならない n を列挙（14 個、最小は n = 40） |
| 和の公式の分割バグ `n*n/2 + n/2` | `omega` が反例の条件を出す。Z3 の反例を検査し、「奇数のときだけ」をすべての n で証明（`sumSplit_ne_iff_odd`） | `z3/sum_split.py`: omega の条件だけの解（偽物）と、本当の関係を足した反例（奇数）を列挙 |

## 実行

```sh
pip install z3-solver          # Z3 の Python バインディング
cd lean-z3-demo
python3 z3/euler.py            # 反例を列挙し、LeanZ3Demo/EulerCounterexamples.lean を生成
python3 z3/sum_split.py        # 反例を列挙し、LeanZ3Demo/SumSplitCounterexamples.lean を生成
lake build                     # Lean が Z3 の答えを検査する
```

`*Counterexamples.lean` は生成物ですが、Z3 がなくても `lake build` で検査できるようにコミットしています。

解説記事: [`../public/lean-z3-counterexamples.md`](../public/lean-z3-counterexamples.md)
