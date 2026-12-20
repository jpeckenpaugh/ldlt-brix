import Lake
open Lake DSL

package «brix» where

@[default_target]
lean_lib Brix where
  roots := #[`Brix]

@[default_target]
lean_exe verify where
  root := `Verify
