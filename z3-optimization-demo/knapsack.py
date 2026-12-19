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
