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
