# spec-violation-demo: 仕様違反を Lean で検出する例

仕様を Lean の定理として書いておき、PR が実装を変えたときに
**仕様を破る変更だけを `lake build` で落とす** デモです。

| 例 | 仕様 | 実装 | 証明 |
| --- | --- | --- | --- |
| 算術: 税込価格（10%、切り捨て） | `SpecDemo/Tax/Spec.lean` | `SpecDemo/Tax/Impl.lean` | `SpecDemo/Tax/Proof.lean` |
| API の認可: 他人のドキュメントにアクセスできない | `SpecDemo/Auth/Spec.lean` | `SpecDemo/Auth/Impl.lean` | `SpecDemo/Auth/Proof.lean` |

`SpecDemo/Audit.lean` は、証明が `sorry`・独自の `axiom`・`native_decide` を使って
ズルをしていないかを検査します。

## 実行

```sh
cd spec-violation-demo
lake build
```

## PR を想定したブランチ

| ブランチ | 内容 | 結果 |
| --- | --- | --- |
| `pr/tax-rounding` | 税込価格を四捨五入に変更 | ❌ 仕様違反 |
| `pr/tax-refactor` | `price + price / 10` に書き換え | ✅ 仕様を満たす |
| `pr/auth-idor-list-user-docs` | `GET /users/:userId/docs` を追加（本人確認なし） | ❌ 機密性違反（IDOR） |
| `pr/auth-rename-no-owner-check` | `PATCH /docs/:id/title` を追加（所有者確認なし） | ❌ 完全性違反 |

```sh
git switch pr/tax-rounding && (cd spec-violation-demo && lake build)
```

解説記事: [`../public/lean-spec-violation-demo.md`](../public/lean-spec-violation-demo.md)
