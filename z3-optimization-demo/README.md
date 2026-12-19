# z3-optimization-demo: Z3 で整数計画・線形計画を解く

Z3 の `Optimize` で、整数計画・線形計画の典型的な問題を解く例です。

| ファイル | 題材 |
| --- | --- |
| `production.py` | 生産計画（線形計画と整数計画。実数の答えを丸めても整数の最適解にならない） |
| `knapsack.py` | ナップサック問題（0-1 整数計画。貪欲法との比較） |
| `assignment.py` | 割当問題（0-1 整数計画。`PbEq` で「ちょうど 1 つ」） |
| `shift.py` | シフト表（ハード制約と、重み付きのソフト制約 `add_soft`） |

```console
$ pip install z3-solver
$ python3 production.py
$ python3 knapsack.py
$ python3 assignment.py
$ python3 shift.py
```

解説記事: [`public/z3-optimization.md`](../public/z3-optimization.md)
