/-!
# Brix core contract model

Lean model of the `#![no_std]` deterministic-appliance contract in
`crates/ldlt-brix-core/src/lib.rs`.

Model notes:
- `ContractVersion` is a triple of `UInt16` values, `seed` is a `UInt64`, and
  `tickHz` is a `UInt32`; this preserves the Rust bit-widths rather than using
  unbounded counts for configuration fields.
- `StateDigest` carries a `Nat` known to be below `2^64` once produced by
  `Brix.CanonicalHash`; canonical byte production is modelled separately.
-`Appliance` state transitions are functional: each method returns the updated
  appliance together with the Rust-style result. Failed steps in the counter
  model return the unchanged appliance.
-/

namespace Brix

/-- Decidable equality for `Except` outcomes (not provided by the core prelude). -/
instance instDecidableEqExcept {ε α : Type} [DecidableEq ε] [DecidableEq α] :
    DecidableEq (Except ε α) := fun x y =>
  match x, y with
  | .ok a, .ok b =>
      match decEq a b with
      | isTrue h => isTrue (by rw [h])
      | isFalse h => isFalse (by intro hxy; injection hxy with hab; exact h hab)
  | .error e, .error e' =>
      match decEq e e' with
      | isTrue h => isTrue (by rw [h])
      | isFalse h => isFalse (by intro hxy; injection hxy with he; exact h he)
  | .ok _, .error _ => isFalse (by intro hxy; cases hxy)
  | .error _, .ok _ => isFalse (by intro hxy; cases hxy)

/-- Semantic version `(major, minor, patch)` of the core contract. -/
abbrev ContractVersion := UInt16 × UInt16 × UInt16

/-- Frozen `ldlt-brix-core` contract version `(0, 1, 0)`. -/
def CONTRACT_VERSION : ContractVersion := (0, 1, 0)

/-- Typed faults mirroring `Fault` in `crates/ldlt-brix-core/src/lib.rs`. -/
inductive Fault where
  | unsupportedOperation
  | malformedInput
  | incompatibleVersion (expected found : ContractVersion)
  | invalidState
deriving DecidableEq, Repr

/-- Explicit initialization configuration mirroring `InitConfig`. -/
structure InitConfig where
  seed : UInt64
  tickHz : UInt32
  contractVersion : ContractVersion
deriving DecidableEq, Repr

namespace InitConfig

/-- Creates a configuration targeting the current contract version. -/
def new (seed : UInt64) (tickHz : UInt32) : InitConfig :=
  { seed := seed, tickHz := tickHz, contractVersion := CONTRACT_VERSION }

/-- Validates the contract version first, then requires a nonzero tick rate. -/
def validate (c : InitConfig) : Except Fault Unit :=
  if c.contractVersion != CONTRACT_VERSION then
    .error (.incompatibleVersion CONTRACT_VERSION c.contractVersion)
  else if c.tickHz == 0 then
    .error .malformedInput
  else
    .ok ()

/-- A mismatched contract version wins and reports expected/found versions,
regardless of `tickHz`. -/
theorem validate_version_mismatch (c : InitConfig)
    (h : c.contractVersion ≠ CONTRACT_VERSION) :
    c.validate = .error (.incompatibleVersion CONTRACT_VERSION c.contractVersion) := by
  simp [validate, h]

/-- With a matching version, a zero tick rate is malformed input. -/
theorem validate_tick_zero (c : InitConfig)
    (hv : c.contractVersion = CONTRACT_VERSION) (hz : c.tickHz = 0) :
    c.validate = .error .malformedInput := by
  simp [validate, hv, hz]

/-- Exact success characterization: `Ok` iff the version matches and the tick
rate is nonzero. -/
theorem validate_ok_iff (c : InitConfig) :
    c.validate = .ok () ↔ c.contractVersion = CONTRACT_VERSION ∧ c.tickHz ≠ 0 := by
  unfold validate
  by_cases hv : c.contractVersion = CONTRACT_VERSION
  · by_cases hz : c.tickHz = 0
    · simp [hv, hz]
    · simp [hv, hz]
  · simp [hv]

/-- Full error characterization of `validate`. -/
theorem validate_error_iff (c : InitConfig) (e : Fault) :
    c.validate = .error e ↔
      (c.contractVersion ≠ CONTRACT_VERSION ∧
        e = .incompatibleVersion CONTRACT_VERSION c.contractVersion) ∨
      (c.contractVersion = CONTRACT_VERSION ∧ c.tickHz = 0 ∧
        e = .malformedInput) := by
  unfold validate
  by_cases hv : c.contractVersion = CONTRACT_VERSION
  · by_cases hz : c.tickHz = 0
    · simp [hv, hz]
      constructor <;> intro h <;> exact h.symm
    · simp [hv, hz]
  · simp [hv]
    constructor <;> intro h <;> exact h.symm

theorem new_contractVersion (seed : UInt64) (tickHz : UInt32) :
    (new seed tickHz).contractVersion = CONTRACT_VERSION := rfl

theorem new_validate_iff (seed : UInt64) (tickHz : UInt32) :
    (new seed tickHz).validate = .ok () ↔ tickHz ≠ 0 := by
  simp [new, validate]

theorem new_validate_zero (seed : UInt64) :
    (new seed 0).validate = .error .malformedInput := by
  simp [new, validate]

end InitConfig

/-- Optional capabilities mirroring `Capabilities`. -/
structure Capabilities where
  presentation : Bool
  snapshots : Bool
  inspection : Bool
deriving DecidableEq, Repr

namespace Capabilities

def none : Capabilities :=
  { presentation := false, snapshots := false, inspection := false }

def all : Capabilities :=
  { presentation := true, snapshots := true, inspection := true }

theorem none_fields :
    none.presentation = false ∧ none.snapshots = false ∧
      none.inspection = false := by
  simp [none]

theorem all_fields :
    all.presentation = true ∧ all.snapshots = true ∧
      all.inspection = true := by
  simp [all]

theorem eq_none_iff (c : Capabilities) :
    c = none ↔
      c.presentation = false ∧ c.snapshots = false ∧
        c.inspection = false := by
  cases c
  simp [none]

theorem eq_all_iff (c : Capabilities) :
    c = all ↔
      c.presentation = true ∧ c.snapshots = true ∧
        c.inspection = true := by
  cases c
  simp [all]

end Capabilities

/-- Observable lifecycle and appliance-specific events. -/
inductive Event (E : Type) where
  | initialized
  | ticked (tick : UInt64)
  | reset
  | custom (event : E)
deriving DecidableEq, Repr

/-- Canonical 64-bit state digest value (always produced below `2^64`). -/
structure StateDigest where
  value : Nat
deriving DecidableEq, Repr

/-- Minimum common contract for a deterministic appliance. Transitions return
the updated appliance alongside the result so failed steps can leave the input
value unchanged. -/
class Appliance (Self : Type) where
  Action : Type
  EventType : Type
  Snapshot : Type
  init : InitConfig → Except Fault Self
  capabilities : Self → Capabilities
  tick : Self → UInt64
  step : Self → Action → Self × Except Fault (Option EventType)
  advanceTick : Self → Self × Except Fault (Event EventType)
  reset : Self → Self × Except Fault Unit
  stateDigest : Self → StateDigest
  snapshot : Self → Except Fault Snapshot :=
    fun _ => .error .unsupportedOperation
  restore : Self → Snapshot → Self × Except Fault Unit :=
    fun s _ => (s, .error .unsupportedOperation)

namespace Appliance

/-- Default snapshot implementation: unsupported operation. -/
def defaultSnapshot {Self : Type} [_inst : Appliance Self] (_s : Self) :
    Except Fault (Appliance.Snapshot Self) :=
  .error .unsupportedOperation

/-- Default restore implementation: unsupported operation, state unchanged. -/
def defaultRestore {Self : Type} [_inst : Appliance Self] (s : Self)
    (_snapshot : Appliance.Snapshot Self) : Self × Except Fault Unit :=
  (s, .error .unsupportedOperation)

theorem defaultSnapshot_eq {Self : Type} [_inst : Appliance Self] (s : Self) :
    defaultSnapshot s = .error .unsupportedOperation := rfl

theorem defaultRestore_eq {Self : Type} [_inst : Appliance Self] (s : Self)
    (snap : Appliance.Snapshot Self) :
    (defaultRestore s snap).1 = s ∧
      (defaultRestore s snap).2 = .error .unsupportedOperation := by
  simp [defaultRestore]

end Appliance

end Brix
