package tax

import (
	"os"
	"slices"
	"testing"

	"pgregory.net/rapid"
)

// 第 1 回の Lean の仕様 TaxSpec と同じ性質を、プロパティとして書く。
//
//	upper : ∀ p, f p * 100 ≤ p * 110
//	lower : ∀ p, p * 110 < (f p + 1) * 100
//
// 価格の範囲は、実際の商品として現実的な 0 円〜1 億円に絞る。
func TestTaxIncluded_Spec(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		p := rapid.IntRange(0, 100_000_000).Draw(t, "price")
		f := TaxIncluded(p)
		if !(f*100 <= p*110) {
			t.Fatalf("upper: f(%d) = %d は 1.1 倍を超える", p, f)
		}
		if !(p*110 < (f+1)*100) {
			t.Fatalf("lower: f(%d) = %d は 1 円以上切り捨てている", p, f)
		}
	})
}

// 単調性: 高い商品の税込価格が、安い商品の税込価格より安くなることはない。
func TestTaxIncluded_Monotone(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		p := rapid.IntRange(0, 100_000_000).Draw(t, "p")
		q := rapid.IntRange(p, 100_000_000).Draw(t, "q")
		if TaxIncluded(p) > TaxIncluded(q) {
			t.Fatalf("mono: f(%d) = %d > f(%d) = %d", p, TaxIncluded(p), q, TaxIncluded(q))
		}
	})
}

// カートの全商品が税込になり、長さが変わらない（LHL の記事の事後条件と同じ）。
func TestApplyTax(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		a := rapid.SliceOf(rapid.IntRange(0, 100_000_000)).Draw(t, "cart")
		orig := slices.Clone(a)
		ApplyTax(a)
		if len(a) != len(orig) {
			t.Fatalf("長さが変わった: %d -> %d", len(orig), len(a))
		}
		for k := range a {
			if a[k] != orig[k]*110/100 {
				t.Fatalf("a[%d] = %d, want %d", k, a[k], orig[k]*110/100)
			}
		}
	})
}

// ---- 以下は、仕様を破る PR を PBT が見つける様子を見るためのテスト ----
// 普段の `go test` では失敗させないよう、PBT_DEMO=1 のときだけ動かす。

func demoOnly(t *testing.T) {
	if os.Getenv("PBT_DEMO") != "1" {
		t.Skip("PBT_DEMO=1 で実行すると、反例が見つかる様子を確認できます")
	}
}

// 第 1 回の PR ①: 四捨五入にすると upper が破れる。
func TestDemo_Rounded(t *testing.T) {
	demoOnly(t)
	rapid.Check(t, func(t *rapid.T) {
		p := rapid.IntRange(0, 100_000_000).Draw(t, "price")
		f := TaxIncludedRounded(p)
		if !(f*100 <= p*110) {
			t.Fatalf("upper: f(%d) = %d は 1.1 倍を超える", p, f)
		}
	})
}

// LHL の記事の off-by-one: `<=` にすると範囲外アクセスで panic する。
func TestDemo_OffByOne(t *testing.T) {
	demoOnly(t)
	rapid.Check(t, func(t *rapid.T) {
		a := rapid.SliceOf(rapid.IntRange(0, 100_000_000)).Draw(t, "cart")
		ApplyTaxBuggy(a)
	})
}

// 価格の範囲を絞らない（Go の int の全範囲）と、Lean の Nat にはない「オーバーフロー」が見つかる。
func TestDemo_Overflow(t *testing.T) {
	demoOnly(t)
	rapid.Check(t, func(t *rapid.T) {
		p := rapid.IntMin(0).Draw(t, "price")
		f := TaxIncluded(p)
		if !(p <= f) {
			t.Fatalf("not_less: f(%d) = %d は税抜価格を下回る", p, f)
		}
	})
}

// 特定の入力でだけ起きるバグは、ランダムな 100 回ではほぼ見つからない（このテストは通ってしまう）。
func TestDemo_RareInput(t *testing.T) {
	demoOnly(t)
	rapid.Check(t, func(t *rapid.T) {
		p := rapid.IntRange(0, 100_000_000).Draw(t, "price")
		f := TaxIncludedSale(p)
		if !(p*110 < (f+1)*100) {
			t.Fatalf("lower: f(%d) = %d は 1 円以上切り捨てている", p, f)
		}
	})
}

// 入力を直接与えれば、もちろん失敗する（バグがあること自体は確か）。
func TestDemo_RareInputExample(t *testing.T) {
	demoOnly(t)
	if p, f := 1_234_567, TaxIncludedSale(1_234_567); !(p*110 < (f+1)*100) {
		t.Fatalf("lower: f(%d) = %d は 1 円以上切り捨てている", p, f)
	}
}
