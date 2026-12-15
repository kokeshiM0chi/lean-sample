//! 0 から n までの和を計算する。
//!
//! Lean 版は `spec-violation-demo/SpecDemo/Sum/` にある。
//! 同じ関数を Rust と Lean の両方で書き、例示テストと証明の違いを比べる。

/// 仕様: 0 + 1 + ... + n を 1 つずつ足す（Lean の `sumTo` に対応）。
pub fn sum_to(n: u64) -> u64 {
    let mut s = 0;
    for i in 1..=n {
        s += i;
    }
    s
}

/// 実装: ガウスの公式 n(n+1)/2 で一度に計算する（Lean の `sumFast` に対応）。
pub fn sum_fast(n: u64) -> u64 {
    n * (n + 1) / 2
}

/// PR の実装: 「n*(n+1) が大きくなるのを避けるため」に分けて計算する。
/// n が奇数のとき 1 小さくなるバグがある。
pub fn sum_split(n: u64) -> u64 {
    n * n / 2 + n / 2
}

#[cfg(test)]
mod tests {
    use super::*;

    // ---- 1. 例示テスト: 切りのいい入力で期待値と比べる ----

    const CASES: [(u64, u64); 5] = [
        (0, 0),
        (10, 55),
        (100, 5050),
        (1000, 500500),
        (10000, 50005000),
    ];

    #[test]
    fn example_sum_fast() {
        for (n, want) in CASES {
            assert_eq!(sum_fast(n), want, "sum_fast({n})");
        }
    }

    /// バグのある実装でも通ってしまう（入力がすべて偶数のため）。
    #[test]
    fn example_sum_split() {
        for (n, want) in CASES {
            assert_eq!(sum_split(n), want, "sum_split({n})");
        }
    }

    // ---- 2. 範囲テスト: 0..=1000 のすべての n で、仕様（1 つずつ足す）と比べる ----

    #[test]
    fn range_sum_fast() {
        for n in 0..=1000 {
            assert_eq!(sum_fast(n), sum_to(n), "n = {n}");
        }
    }

    /// バグのある実装は n = 1 で落ちる。普段の `cargo test` を通すため `#[ignore]` にしてある。
    /// `cargo test --lib -- --ignored` で実行できる。
    #[test]
    #[ignore]
    fn range_sum_split() {
        for n in 0..=1000 {
            assert_eq!(sum_split(n), sum_to(n), "n = {n}");
        }
    }
}
