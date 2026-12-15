// Package tax は、連載第 1 回の税込価格の計算（消費税 10%、1 円未満切り捨て）を Go で書いたものです。
package tax

// TaxIncluded は税込価格を返す。第 1 回の Lean の実装 `price * 110 / 100` と同じ式。
func TaxIncluded(price int) int {
	return price * 110 / 100
}

// TaxIncludedRounded は「四捨五入にしました」という PR の実装（第 1 回の PR ①）。
func TaxIncludedRounded(price int) int {
	return (price*110 + 50) / 100
}

// ApplyTax はカートの全商品の価格を税込に置き換える（LHL の記事の税込ループ）。
func ApplyTax(a []int) {
	for i := 0; i < len(a); i++ {
		a[i] = TaxIncluded(a[i])
	}
}

// ApplyTaxBuggy はループ条件を `<=` にした off-by-one の PR。
func ApplyTaxBuggy(a []int) {
	for i := 0; i <= len(a); i++ {
		a[i] = TaxIncluded(a[i])
	}
}

// TaxIncludedSale は特定の価格でだけ税込にしない（まれな入力でだけ起きるバグ）。
func TaxIncludedSale(price int) int {
	if price == 1_234_567 { // キャンペーン価格の特別処理（のつもりで入れたバグ）
		return price
	}
	return price * 110 / 100
}
