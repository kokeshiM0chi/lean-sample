# lhl-demo: Meta の Leanified Hoare Logic（LHL）を使ってみる

Meta Superintelligence Labs が公開した [Leanified Hoare Logic（LHL）](https://github.com/facebookresearch/leanified-hoare-logic)
を使う小さな例です。LHL は、Lean 4 で書かれた小さな命令型言語とその意味論、そして Hoare 論理です。

| 例 | 内容 | 結果 |
| --- | --- | --- |
| `LhlDemo/TaxLoop.lean` | 配列の全価格を税込（`price * 110 / 100`、切り捨て）にするループ | ✅ `Holds spec program` を証明 |
| `LhlDemo/TaxLoopBug.lean` | ループ条件を `i <= n` にした off-by-one 版 | ❌ 反例（`n = 0`）で `¬ Holds` を証明 |

## 使い方の流れ

1. **コードを LHL に写す**: 元のコード（C、Go など）を、LHL の `Cmd`（`::=`、`WHILE`、`A "a" i` など）で書く。
2. **仕様を書く**: 事前条件と事後条件（`Spec`）。`Holds` は「フォルトなし」と「停止したなら事後条件が成り立つ」を意味する。
3. **証明するか反証する**:
   - 証明: ループ不変条件を与えて `hoare_vcg` で検証条件を出し、`hoare_simp` / `hoare_arith` で閉じる
   - 反証: 反例となる実行（`BigStep`）を組み立てて `¬ Holds` を示す

## 実行

```sh
cd lhl-demo
lake build   # 初回は LHL 本体をビルドするため時間がかかる
```

## 実務での使い方: code-proof スキル

上の 1〜3 を人が手で書くのではなく、エージェントにやらせるのが
[code-proof](https://github.com/facebookresearch/code-proof) です。Claude Code では次のようにインストールします。

```text
/plugin marketplace add facebookresearch/code-proof
/plugin install code-proof@code-proof
```

| レーン | 目的 | やること |
| --- | --- | --- |
| breeze | バグを見つける（数分） | 関数を LHL に写して仕様を証明か反証し、反例を実コードで再実行する |
| flight | 複数関数・プロトコルのバグを見つける（数日〜数週間） | 言語の意味論（Lean）に機械的に翻訳し、コンパイラとの差分テストで意味論を確かめる |
| cert | C コードにバグがないことを証明する | CompCert の C 意味論で未定義動作がないことと事後条件を証明する |

依頼文の例:

```text
Use the code-proof skill in breeze lane to check parse_header
in src/parser.c against its docstring.
```

注意: breeze と flight の証明は、「LHL へのモデル化（または生成した意味論）が実コードと一致する範囲」でしか保証しません。
反例を実コードで再実行して確認できたものは本物のバグです。
