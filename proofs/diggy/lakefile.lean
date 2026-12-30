import Lake
open Lake DSL

package diggy_proofs where
  leanOptions := #[
    ⟨`autoImplicit, false⟩,
    ⟨`relaxedAutoImplicit, false⟩
  ]

@[default_target]
lean_lib Diggy where
  roots := #[`Diggy]

@[default_target]
lean_exe «diggy-vectors» where
  root := `Main
