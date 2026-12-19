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
