# lean-sample
lean sample

- [`spec-violation-demo/`](spec-violation-demo/) — 仕様違反を Lean で検出する例（税込価格の計算、API の認可）
- [`lhl-demo/`](lhl-demo/) — Meta の Leanified Hoare Logic（LHL）で、ループの仕様を証明・反証する例
- [`lean-z3-demo/`](lean-z3-demo/) — Z3 で反例を列挙し、Lean で検査する例（オイラーの素数生成式、和の公式の分割バグ）
- [`z3-optimization-demo/`](z3-optimization-demo/) — Z3 の `Optimize` で整数計画・線形計画を解く例（生産計画、ナップサック、割当、シフト表）
- [`rust-vs-lean/`](rust-vs-lean/) — 0 から n までの和を Rust の例示テストで検査し、Lean の数学的帰納法の証明（`spec-violation-demo/SpecDemo/Sum/`）と比べる例
- [`pbt-demo/`](pbt-demo/) — 同じ税込価格の仕様を Go のプロパティベーステスト（rapid）で検査し、形式検証と比べる例
- [`public/lean-spec-violation-demo.md`](public/lean-spec-violation-demo.md) — 解説記事（Qiita）
