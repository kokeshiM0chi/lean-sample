---
title: Z3 で整数計画・線形計画を解く ― 生産計画、ナップサック、割当、シフト表
tags:
  - Z3
  - Python
  - 最適化
  - 整数計画法
  - 線形計画法
private: false
updated_at: '2026-12-19T15:50:05+09:00'
id: 1ed00f9413d1920d9bc9
organization_url_name: null
slide: false
ignorePublish: false
posting_campaign_uuid: null
agreed_posting_campaign_term: false
---

## はじめに

Z3 は Microsoft Research が開発している SMT ソルバーです。「条件をすべて満たす値はあるか、あるならその例を 1 つ」を答えるのが基本の使い方ですが、Z3 には **条件を満たす値のうち、ある量を最大（または最小）にするものを探す** 機能 `Optimize` もあります。

この記事では、整数計画・線形計画の教科書によく出てくる 4 つの問題を、Z3 の `Optimize` で解きます。

| 題材 | 問題の種類 | 見どころ |
| --- | --- | --- |
| 1. 生産計画 | 線形計画 / 整数計画 | 実数で解いた答えを丸めても、整数の最適解にならない |
| 2. ナップサック問題 | 0-1 整数計画 | 「効率のよい順に詰める」では最適にならない |
| 3. 割当問題 | 0-1 整数計画 | 「1 人に 1 つ」の条件を `PbEq` で書く |
| 4. シフト表 | 0-1 整数計画 + ソフト制約 | 「できれば叶えたい希望」を重み付きで扱う |

コードはすべてそのまま動きます。

- サンプルコード: https://github.com/kokeshiM0chi/lean-sample/tree/main/z3-optimization-demo
- 動かした環境: Python 3.14.5、Z3 4.15.4

```console
$ pip install z3-solver
$ python3 production.py
```

## 整数計画・線形計画とは

どちらも「**制約を満たす中で、目的の量を最大（最小）にする**」問題です。

- **線形計画**: 変数は実数。制約も目的も 1 次式（`3x + 5y ≤ 47` のような形）。
- **整数計画**: 線形計画で、変数を整数に限ったもの。「椅子を 7.57 台作る」はできないので、現実の問題の多くは整数計画になります。変数が 0 か 1 だけのものを **0-1 整数計画** と呼び、「選ぶ / 選ばない」を表すのに使います。

## Z3 の Optimize の使い方

使うのは次の操作だけです。

| 操作 | 意味 |
| --- | --- |
| `opt = Optimize()` | 最適化用のソルバーを作る |
| `opt.add(条件)` | 必ず満たす条件（ハード制約）を足す |
| `h = opt.maximize(式)` / `opt.minimize(式)` | 最大化（最小化）する式を指定する |
| `opt.add_soft(条件, 重み)` | できれば満たしたい条件（ソフト制約）を足す。破った条件の重みの合計が最小になるように解く |
| `opt.check()` | 解く。解があれば `sat` |
| `opt.model()` | 見つけた解を取り出す |
| `h.value()` | 最適値を取り出す |

Z3 が返す答えは「良さそうな解」ではなく、**それより良い解はないことまで確かめた最適解** です。

## 題材 1: 生産計画（線形計画と整数計画）

家具工房で、椅子とテーブルを作ります。

| | 椅子 1 台 | テーブル 1 台 | 使える量 |
| --- | --- | --- | --- |
| 木材 | 3 kg | 5 kg | 47 kg |
| 作業時間 | 4 h | 2 h | 40 h |
| 利益 | 5 千円 | 6 千円 | |

椅子を $x$ 台、テーブルを $y$ 台作るとすると、問題は次のように書けます。

```math
\begin{aligned}
\text{最大化}\quad & 5x + 6y \\
\text{制約}\quad & 3x + 5y \le 47 \\
& 4x + 2y \le 40 \\
& x \ge 0,\ y \ge 0
\end{aligned}
```

同じ問題を、変数を実数（`Real`）にした場合と整数（`Int`）にした場合で解きます。

```python:production.py
"""生産計画: 椅子とテーブルを何台ずつ作れば利益が最大になるか（線形計画と整数計画）。"""

from z3 import Int, Optimize, Real, sat


def solve(kind: str) -> None:
    if kind == "実数":
        chair, table = Real("chair"), Real("table")
    else:
        chair, table = Int("chair"), Int("table")

    opt = Optimize()
    opt.add(chair >= 0, table >= 0)
    opt.add(3 * chair + 5 * table <= 47)  # 木材 (kg)
    opt.add(4 * chair + 2 * table <= 40)  # 作業時間 (h)
    profit = opt.maximize(5 * chair + 6 * table)  # 利益 (千円)

    assert opt.check() == sat
    m = opt.model()
    print(f"[{kind}] 椅子 = {m[chair]}, テーブル = {m[table]}, 利益 = {profit.value()} 千円")


solve("実数")
solve("整数")
```

```console
$ python3 production.py
[実数] 椅子 = 53/7, テーブル = 34/7, 利益 = 67 千円
[整数] 椅子 = 7, テーブル = 5, 利益 = 65 千円
```

- **実数で解くと** 椅子 53/7 ≒ 7.57 台、テーブル 34/7 ≒ 4.86 台で利益 67 千円です。Z3 は浮動小数点ではなく分数で計算するので、答えも `53/7` のように正確に出ます。
- **整数で解くと** 椅子 7 台、テーブル 5 台で利益 65 千円です。

ここで注意したいのは、**実数の答えを丸めても整数の最適解にはならない** ことです。

| 作り方 | 木材 | 作業時間 | 利益 |
| --- | --- | --- | --- |
| 切り捨て（7, 4） | 41 kg | 36 h | 59 千円 |
| 四捨五入（8, 5） | 49 kg（**足りない**） | 42 h（**足りない**） | ― |
| 整数の最適解（7, 5） | 46 kg | 38 h | **65 千円** |

整数計画が線形計画より難しく、専用の解き方が必要なのはこのためです。Z3 では `Real` を `Int` に変えるだけで、整数の最適解が求まります。

## 題材 2: ナップサック問題（0-1 整数計画）

重さ 15 kg までのリュックに、キャンプ道具を詰めます。価値の合計を最大にするには、どれを持っていけばよいでしょうか。

| 品物 | 重さ | 価値 | 価値 / 重さ |
| --- | --- | --- | --- |
| テント | 9 kg | 36 千円 | 4.00 |
| 寝袋 | 5 kg | 19 千円 | 3.80 |
| 水 | 6 kg | 22 千円 | 3.67 |
| ストーブ | 4 kg | 14 千円 | 3.50 |
| 食料 | 3 kg | 10 千円 | 3.33 |
| ランタン | 2 kg | 6 千円 | 3.00 |
| カメラ | 1 kg | 2 千円 | 2.00 |

品物ごとに「持っていくか」を `Bool` の変数にし、`If(持っていく, 重さ, 0)` を足し合わせて重さと価値の合計を表します。比較のため、**価値 / 重さ の大きい順に入るだけ詰める**（貪欲法）結果も出します。

```python:knapsack.py
"""ナップサック問題: 重さの上限までで、価値の合計が最大になる品物の組み合わせ（0-1 整数計画）。"""

from z3 import Bool, If, Optimize, Sum, is_true, sat

CAPACITY = 15  # kg
ITEMS = [  # (名前, 重さ kg, 価値 千円)
    ("テント", 9, 36),
    ("寝袋", 5, 19),
    ("水", 6, 22),
    ("ストーブ", 4, 14),
    ("食料", 3, 10),
    ("ランタン", 2, 6),
    ("カメラ", 1, 2),
]

take = [Bool(name) for name, _, _ in ITEMS]
weight = Sum([If(t, w, 0) for t, (_, w, _) in zip(take, ITEMS)])
value = Sum([If(t, v, 0) for t, (_, _, v) in zip(take, ITEMS)])

opt = Optimize()
opt.add(weight <= CAPACITY)
best = opt.maximize(value)

assert opt.check() == sat
m = opt.model()
chosen = [name for t, (name, _, _) in zip(take, ITEMS) if is_true(m.eval(t))]
print("Z3     :", chosen, "重さ", m.eval(weight), "kg, 価値", best.value(), "千円")

# 比較: 価値 / 重さ の大きい順に、入るだけ詰める（貪欲法）
greedy, w_sum, v_sum = [], 0, 0
for name, w, v in sorted(ITEMS, key=lambda it: it[2] / it[1], reverse=True):
    if w_sum + w <= CAPACITY:
        greedy.append(name)
        w_sum += w
        v_sum += v
print("貪欲法 :", greedy, "重さ", w_sum, "kg, 価値", v_sum, "千円")
```

```console
$ python3 knapsack.py
Z3     : ['テント', '水'] 重さ 15 kg, 価値 58 千円
貪欲法 : ['テント', '寝袋', 'カメラ'] 重さ 15 kg, 価値 57 千円
```

貪欲法は効率のいいテントと寝袋を先に入れ、残り 1 kg にカメラを入れて 57 千円です。Z3 の答えはテントと水で 58 千円です。寝袋のほうが水より効率はよいのですが、水を選ぶと 15 kg をちょうど使い切れます。**一つひとつの効率のよさを積み上げても、全体の最適にはならない** 典型例です。

## 題材 3: 割当問題（0-1 整数計画）

4 人に 4 つの仕事を 1 つずつ割り当てます。人によって、仕事にかかる時間が違います。合計の時間を最小にするには、誰に何を任せればよいでしょうか。

| | 設計 | 実装 | テスト | 資料 |
| --- | --- | --- | --- | --- |
| 佐藤 | 9 h | 2 h | 7 h | 8 h |
| 鈴木 | 6 h | 4 h | 3 h | 7 h |
| 高橋 | 5 h | 8 h | 1 h | 8 h |
| 田中 | 7 h | 6 h | 9 h | 4 h |

「佐藤さんが設計をする」のような組み合わせごとに `Bool` の変数を作ります。「1 人に仕事は 1 つ」「1 つの仕事に 1 人」は、`PbEq` で書きます。`PbEq([(b1, 1), (b2, 1), ...], 1)` は「真になっている変数の重みの合計がちょうど 1」、つまり **ちょうど 1 つだけ真** という条件です。

```python:assignment.py
"""割当問題: 4 人に 4 つの仕事を 1 つずつ割り当て、かかる時間の合計を最小にする（0-1 整数計画）。"""

from z3 import Bool, If, Optimize, PbEq, Sum, is_true, sat

PEOPLE = ["佐藤", "鈴木", "高橋", "田中"]
JOBS = ["設計", "実装", "テスト", "資料"]
HOURS = [  # HOURS[i][j] = PEOPLE[i] が JOBS[j] をするのにかかる時間 (h)
    [9, 2, 7, 8],
    [6, 4, 3, 7],
    [5, 8, 1, 8],
    [7, 6, 9, 4],
]

x = [[Bool(f"x_{p}_{j}") for j in JOBS] for p in PEOPLE]

opt = Optimize()
for i in range(len(PEOPLE)):
    opt.add(PbEq([(x[i][j], 1) for j in range(len(JOBS))], 1))  # 1 人に仕事は 1 つ
for j in range(len(JOBS)):
    opt.add(PbEq([(x[i][j], 1) for i in range(len(PEOPLE))], 1))  # 1 つの仕事に 1 人
total = Sum([If(x[i][j], HOURS[i][j], 0) for i in range(len(PEOPLE)) for j in range(len(JOBS))])
best = opt.minimize(total)

assert opt.check() == sat
m = opt.model()
for i, p in enumerate(PEOPLE):
    for j, job in enumerate(JOBS):
        if is_true(m.eval(x[i][j])):
            print(f"{p} → {job} ({HOURS[i][j]} h)")
print("合計:", best.value(), "h")
```

```console
$ python3 assignment.py
佐藤 → 実装 (2 h)
鈴木 → 設計 (6 h)
高橋 → テスト (1 h)
田中 → 資料 (4 h)
合計: 13 h
```

佐藤さんは設計が一番遅い（9 h）ので、得意な実装に回っています。鈴木さんはテストが得意（3 h）ですが、テストは高橋さんがもっと速い（1 h）ので、鈴木さんが設計を担当しています。4 人の割り当て方は 4! = 24 通りで、全部調べても合計 13 h が最小です。

## 題材 4: シフト表（ソフト制約）

5 人で 1 週間のシフトを組みます。

- **必ず守る条件（ハード制約）**
  - 毎日ちょうど 3 人が出勤する
  - 1 人が働くのは週 5 日まで
- **できれば叶えたい希望（ソフト制約）**: 「この日は休みたい」。希望には重みを付け、重みが大きいほど優先する

すべての希望を叶えるのは無理なので、**叶わなかった希望の重みの合計が最小** になるシフトを探します。ソフト制約は `add_soft(条件, 重み)` で足します。`maximize` や `minimize` を書かなくても、Z3 は破るソフト制約の重みの合計を最小にします。`PbLe` は `PbEq` の「以下」版です。

```python:shift.py
"""シフト表: 必ず守る条件（ハード制約）と、できれば叶えたい希望（ソフト制約）を混ぜる。"""

from z3 import Bool, Not, Optimize, PbEq, PbLe, is_true, sat

STAFF = ["A", "B", "C", "D", "E"]
DAYS = ["月", "火", "水", "木", "金", "土", "日"]
NEED = 3  # 1 日に必要な人数
MAX_DAYS = 5  # 1 人が 1 週間に働ける日数の上限
WISHES = [  # (人, 曜日, 重み): この日は休みたい
    ("A", "土", 3),
    ("A", "日", 3),
    ("B", "月", 1),
    ("B", "土", 2),
    ("C", "土", 2),
    ("C", "日", 1),
    ("D", "日", 2),
    ("D", "水", 1),
    ("E", "金", 3),
    ("E", "土", 1),
]

work = {(s, d): Bool(f"work_{s}_{d}") for s in STAFF for d in DAYS}

opt = Optimize()
for d in DAYS:  # ハード制約: 毎日ちょうど NEED 人
    opt.add(PbEq([(work[s, d], 1) for s in STAFF], NEED))
for s in STAFF:  # ハード制約: 1 人 MAX_DAYS 日まで
    opt.add(PbLe([(work[s, d], 1) for d in DAYS], MAX_DAYS))
for s, d, weight in WISHES:  # ソフト制約: 休みの希望
    opt.add_soft(Not(work[s, d]), weight)

assert opt.check() == sat
m = opt.model()
print("   " + " ".join(DAYS))
for s in STAFF:
    row = ["出" if is_true(m.eval(work[s, d])) else "休" for d in DAYS]
    print(f"{s}: " + " ".join(row))
broken = [(s, d, w) for s, d, w in WISHES if is_true(m.eval(work[s, d]))]
print("叶わなかった希望:", broken, "重みの合計", sum(w for _, _, w in broken))
```

```console
$ python3 shift.py
   月 火 水 木 金 土 日
A: 出 出 出 休 出 休 休
B: 休 出 出 休 出 休 出
C: 休 休 出 出 出 出 出
D: 出 休 休 出 休 出 休
E: 出 出 休 出 休 出 出
叶わなかった希望: [('C', '土', 2), ('C', '日', 1), ('E', '土', 1)] 重みの合計 4
```

叶わなかった希望は 3 つで、重みの合計は 4 です。これより減らせないことは、土曜日を見ると分かります。

- 土曜日も 3 人必要ですが、休みの希望がないのは D さんだけです。残り 2 人は希望を破るしかなく、一番軽いのは E さん（重み 1）と、B さんか C さん（重み 2）で、合計 3 です。
- 日曜日も 3 人必要で、希望がないのは B さんと E さんだけです。もう 1 人は希望を破るしかなく、一番軽いのは C さん（重み 1）です。

土日だけで重み 4 は避けられないので、Z3 の答えが最小です。

## Z3 で解くことの向き不向き

| | Z3 の Optimize | 整数計画・線形計画の専用ソルバー（OR-Tools、HiGHS、Gurobi など） |
| --- | --- | --- |
| 得意な問題 | 論理条件（「A なら B」「どちらか一方」）やビット演算が混ざった、中小規模の問題 | 変数が数万〜数百万ある、大規模な線形・整数計画 |
| 数の扱い | 分数で正確に計算する | 多くは浮動小数点で計算する（許容誤差の範囲で解く） |
| 書きやすさ | `If`・`Or`・`Implies` などをそのまま書ける | 1 次式の形に書き直す工夫が必要なことがある |

工場全体の生産計画や配送ルートのような大きな問題には、専用ソルバーを使うのが普通です。一方で、今回のような規模の問題や、論理的な条件がたくさん絡む問題（設定の組み合わせ、テストケースの選び方、ハードウェアの検証など）では、Z3 で手軽に書けて、正確な最適解が得られます。

## まとめ

- Z3 の `Optimize` を使うと、制約を `add` で並べて `maximize` / `minimize` を書くだけで、線形計画・整数計画を解けます。
- 実数（`Real`）と整数（`Int`）を変えるだけで、線形計画と整数計画を切り替えられます。実数の答えを丸めても整数の最適解にならない例も確かめました。
- 「選ぶ / 選ばない」は `Bool` と `If`、「ちょうど 1 つ」「k 個まで」は `PbEq` / `PbLe` で素直に書けます。
- 「できれば」の条件は `add_soft` で重み付きのソフト制約にできます。
