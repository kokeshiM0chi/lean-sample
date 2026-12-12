import SpecDemo.Auth.Spec
import SpecDemo.Auth.Impl

/-!
# 証明: API 実装が認可の仕様を満たすこと

リクエストの種類ごとに場合分けし、各エンドポイントを `simp` で自動的に検査します。
-/
namespace SpecDemo.Auth

theorem handle_spec : AuthzSpec handle where
  confidentiality := by
    intro db u req d hd
    cases req <;> simp only [handle] at hd <;> (try split at hd) <;> (try split at hd) <;>
      simp_all [Response.exposed]
  integrity := by
    intro db u req d hd hne
    cases req <;> simp only [handle] <;> (try split) <;> (try split) <;>
      simp_all
    all_goals exact ⟨d, hd, by simp [hne]⟩

end SpecDemo.Auth
