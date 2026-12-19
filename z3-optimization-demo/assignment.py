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
