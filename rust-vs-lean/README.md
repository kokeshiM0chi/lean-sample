# rust-vs-lean: Rust の例示テストと Lean の証明を比べる

0 から n までの和を、Rust と Lean の両方で書いた例です。Lean 版は [`../spec-violation-demo/SpecDemo/Sum/`](../spec-violation-demo/SpecDemo/Sum/) にあります。

| Rust | Lean | 内容 |
| --- | --- | --- |
| `sum_to` | `sumTo` | 仕様: 1 つずつ足す |
| `sum_fast` | `sumFast` | 実装: ガウスの公式 `n * (n + 1) / 2` |
| `sum_split` | （PR ブランチ `pr/sum-split-formula`） | PR の実装: `n * n / 2 + n / 2`。n が奇数のとき 1 小さい |

| 確かめ方 | `sum_fast` | `sum_split` |
| --- | --- | --- |
| 例示テスト（0, 10, 100, 1000, 10000） | ✅ | ✅ 通ってしまう（入力がすべて偶数） |
| 範囲テスト（0..=1000） | ✅ | ❌ `n = 1` で失敗 |
| Lean の証明（すべての n、数学的帰納法） | ✅ | ❌ ビルドが落ちる |

```sh
cargo test --lib                 # 正しい実装と、例示テストの sum_split: 成功
cargo test --lib -- --ignored    # 範囲テストの sum_split: n = 1 で失敗
```

解説記事: [`../public/rust-test-vs-lean-proof.md`](../public/rust-test-vs-lean-proof.md)
