# pbt-demo: プロパティベーステストと形式検証を比べる

連載第 1 回の税込価格の仕様（Lean の `TaxSpec`）と同じ性質を、Go の PBT ライブラリ
[rapid](https://github.com/flyingmutant/rapid) で書いた例です。

## 実行

```sh
cd pbt-demo
go test ./...    # 正しい実装: すべて成功
PBT_DEMO=1 go test -run 'TestDemo_(Rounded|OffByOne|Overflow)' ./...   # 仕様を破る例: 失敗する
PBT_DEMO=1 go test -count=1 -run 'TestDemo_RareInput$' ./...           # まれな入力のバグ: PBT は見逃して通る
```

| テスト | 対象 | 結果 |
| --- | --- | --- |
| `TestDemo_Rounded` | 四捨五入にした実装 | ❌ 反例 `price = 5` |
| `TestDemo_OffByOne` | ループを `<=` にした実装 | ❌ 反例 `[]int{}`（panic） |
| `TestDemo_Overflow` | 正しい実装を `int` の全範囲で検査 | ❌ 反例 `83848836698679781`（オーバーフロー。Lean の `Nat` のモデルでは起きない） |
| `TestDemo_RareInput` | `1_234_567` でだけ間違える実装 | ✅ 通ってしまう（PBT が見逃す。Lean の証明なら見つかる） |

解説記事: [`../public/pbt-vs-formal-verification.md`](../public/pbt-vs-formal-verification.md)
