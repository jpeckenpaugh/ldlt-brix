import Brix.CanonicalHash

/-!
# Counter appliance model

Lean model of `CounterAppliance` from the `crates/ldlt-brix-core/src/lib.rs`
tests.  It mirrors the three Rust test properties and the contract:
- `Add(delta)` uses checked `i64` addition; overflow yields `MalformedInput`
  and leaves the appliance unchanged.
- `RejectZero` yields `MalformedInput` without mutation.
- `advanceTick` uses checked `u64` increment; overflow yields `InvalidState`
  and leaves the appliance unchanged.
- `reset` restores `tick = 0` and `value = seed as i64`.
- `stateDigest` folds version prefix, seed (`u64`), tick rate (`u32`), tick
  (`u64`), and value (`i64`) through the canonical hasher.
-/

namespace Brix

/-- Largest `u64` value `2^64 - 1`. -/
def U64_MAX : UInt64 := 18446744073709551615

/-- Checked `u64` addition mirroring `u64::checked_add`. -/
def checkedAddU64 (a b : UInt64) : Option UInt64 :=
  let r := a.toNat + b.toNat
  if r < 2 ^ 64 then some (UInt64.ofNat r) else none

theorem uint64_ofNat_toNat {r : Nat} (h : r < 2 ^ 64) :
    (UInt64.ofNat r).toNat = r := by
  change r % 2 ^ 64 = r
  exact Nat.mod_eq_of_lt h

theorem checkedAddU64_eq_some_of_lt {a b : UInt64}
    (h : a.toNat + b.toNat < 2 ^ 64) :
    checkedAddU64 a b = some (UInt64.ofNat (a.toNat + b.toNat)) := by
  simp [checkedAddU64, h]

theorem checkedAddU64_eq_none_of_ge {a b : UInt64}
    (h : 2 ^ 64 ≤ a.toNat + b.toNat) :
    checkedAddU64 a b = none := by
  have hn : ¬ a.toNat + b.toNat < 2 ^ 64 := by omega
  simp [checkedAddU64, hn]

theorem checkedAddU64_none_iff (a b : UInt64) :
    checkedAddU64 a b = none ↔ 2 ^ 64 ≤ a.toNat + b.toNat := by
  unfold checkedAddU64
  by_cases h : a.toNat + b.toNat < 2 ^ 64
  · rw [ite_eq_left h]
    constructor
    · intro hnone
      cases hnone
    · intro hge
      omega
  · rw [ite_eq_right h]
    constructor
    · intro _
      omega
    · intro _
      rfl

theorem checkedAddU64_some_toNat {a b u : UInt64}
    (h : checkedAddU64 a b = some u) :
    u.toNat = a.toNat + b.toNat := by
  unfold checkedAddU64 at h
  by_cases hr : a.toNat + b.toNat < 2 ^ 64
  · simp [hr] at h
    subst h
    exact uint64_ofNat_toNat hr
  · simp [hr] at h

theorem checkedAddU64_one_none_iff (t : UInt64) :
    checkedAddU64 t 1 = none ↔ t.toNat = 2 ^ 64 - 1 := by
  rw [checkedAddU64_none_iff]
  have h1 : (1 : UInt64).toNat = 1 := by decide
  have hlt := UInt64.toNat_lt t
  rw [h1]
  constructor <;> intro h <;> omega

theorem uint64_eq_max_iff (t : UInt64) :
    t = U64_MAX ↔ t.toNat = 2 ^ 64 - 1 := by
  have hmax : U64_MAX.toNat = 2 ^ 64 - 1 := by decide
  constructor
  · intro h
    rw [h, hmax]
  · intro h
    rw [← UInt64.toNat_inj, h, hmax]

/-- `i64::MIN` as an integer bound `-2^63`. -/
def I64_MIN : Int := -9223372036854775808

/-- `2^63`, the exclusive upper bound of `i64`. -/
def I64_LIMIT : Int := 9223372036854775808

/-- Checked `i64` addition mirroring `i64::checked_add`. -/
def checkedAddI64 (a b : Int64) : Option Int64 :=
  let r : Int := a.toInt + b.toInt
  if I64_MIN ≤ r ∧ r < I64_LIMIT then
    some (Int64.ofInt r)
  else
    none

theorem int64_ofInt_toInt {n : Int}
    (hlo : I64_MIN ≤ n) (hhi : n < I64_LIMIT) :
    (Int64.ofInt n).toInt = n := by
  rw [Int64.toInt_ofInt]
  have hs : Int64.size = 2 ^ 64 := by decide
  rw [hs]
  apply Int.bmod_eq_of_le <;> simp [I64_MIN, I64_LIMIT] at hlo hhi ⊢ <;> omega

theorem int64_toInt_lower (x : Int64) : I64_MIN ≤ x.toInt := by
  rw [← Int64.toInt_toBitVec]
  have h := BitVec.le_toInt x.toBitVec
  simp [I64_MIN] at h ⊢
  exact h

theorem checkedAddI64_eq_some_of_range {a b : Int64}
    (hlo : I64_MIN ≤ a.toInt + b.toInt)
    (hhi : a.toInt + b.toInt < I64_LIMIT) :
    checkedAddI64 a b = some (Int64.ofInt (a.toInt + b.toInt)) := by
  unfold checkedAddI64
  rw [ite_eq_left ⟨hlo, hhi⟩]

theorem checkedAddI64_eq_none_iff (a b : Int64) :
    checkedAddI64 a b = none ↔
      a.toInt + b.toInt < I64_MIN ∨ I64_LIMIT ≤ a.toInt + b.toInt := by
  unfold checkedAddI64
  by_cases hr : I64_MIN ≤ a.toInt + b.toInt ∧ a.toInt + b.toInt < I64_LIMIT
  · rw [ite_eq_left hr]
    constructor
    · intro hnone
      cases hnone
    · intro hor
      omega
  · rw [ite_eq_right hr]
    constructor
    · intro _
      by_cases hlt : a.toInt + b.toInt < I64_MIN
      · exact Or.inl hlt
      · right
        by_cases hge : I64_LIMIT ≤ a.toInt + b.toInt
        · exact hge
        · exfalso
          exact hr ⟨by omega, by omega⟩
    · intro _
      rfl

theorem checkedAddI64_some_toInt {a b v : Int64}
    (h : checkedAddI64 a b = some v) :
    v.toInt = a.toInt + b.toInt := by
  unfold checkedAddI64 at h
  by_cases hr : I64_MIN ≤ a.toInt + b.toInt ∧ a.toInt + b.toInt < I64_LIMIT
  · rw [ite_eq_left hr] at h
    injection h with hv
    rw [← hv]
    exact int64_ofInt_toInt hr.1 hr.2
  · rw [ite_eq_right hr] at h
    cases h

/-- Ordered counter actions. -/
inductive CounterAction where
  | add (delta : Int64)
  | rejectZero
deriving DecidableEq, Repr

/-- Counter-specific observable events. -/
inductive CounterEvent where
  | added (value : Int64)
deriving DecidableEq, Repr

/-- Snapshot payload type from the Rust test appliance. -/
abbrev CounterSnapshot := UInt64 × Int64

/-- Counter appliance state mirroring the Rust test struct. -/
structure CounterAppliance where
  config : InitConfig
  tick : UInt64
  value : Int64
deriving DecidableEq, Repr

namespace CounterAppliance

/-- Initial state before validation, used by `init` and `reset`. -/
def initialState (config : InitConfig) : CounterAppliance :=
  { config := config, tick := 0, value := Int64.ofUInt64 config.seed }

/-- Validates configuration and constructs the initial appliance. -/
def init (config : InitConfig) : Except Fault CounterAppliance :=
  match config.validate with
  | .error e => .error e
  | .ok () => .ok (initialState config)

theorem init_eq_ok_of_validate {config : InitConfig}
    (h : config.validate = .ok ()) :
    init config = .ok (initialState config) := by
  simp [init, h]

theorem init_eq_error_of_validate {config : InitConfig} {e : Fault}
    (h : config.validate = .error e) :
    init config = .error e := by
  simp [init, h]

theorem init_ok_iff (config : InitConfig) (a : CounterAppliance) :
    init config = .ok a ↔
      config.contractVersion = CONTRACT_VERSION ∧ config.tickHz ≠ 0 ∧
        a = initialState config := by
  unfold init
  constructor
  · intro h
    by_cases hv : config.validate = .ok ()
    · have hc := (InitConfig.validate_ok_iff config).1 hv
      have ha : initialState config = a := by
        simp [hv] at h
        exact h
      exact ⟨hc.1, hc.2, ha.symm⟩
    · cases hv' : config.validate with
      | ok u => simp [hv'] at hv
      | error e => simp [hv'] at h
  · intro h
    obtain ⟨hv, hz, ha⟩ := h
    have hval : config.validate = .ok () :=
      (InitConfig.validate_ok_iff config).2 ⟨hv, hz⟩
    simp [hval, ha]

/-- Canonical digest over seed, tick rate, tick, and value. -/
def stateDigest (s : CounterAppliance) : StateDigest :=
  let h := Hasher.new
  let h := h.writeU64 s.config.seed
  let h := h.writeU32 s.config.tickHz
  let h := h.writeU64 s.tick
  (h.writeI64 s.value).finish

theorem init_deterministic (config : InitConfig) {a b : CounterAppliance}
    (ha : init config = .ok a) (hb : init config = .ok b) :
    a = b ∧ a.stateDigest = b.stateDigest := by
  have hEq : Except.ok a = Except.ok b := ha.symm.trans hb
  injection hEq with hab
  subst hab
  exact ⟨rfl, rfl⟩

def capabilities (_s : CounterAppliance) : Capabilities :=
  Capabilities.none

theorem capabilities_eq_none (s : CounterAppliance) :
    capabilities s = Capabilities.none := rfl

/-- Applies one action, returning the updated appliance and Rust-style result. -/
def step (s : CounterAppliance) (action : CounterAction) :
    CounterAppliance × Except Fault (Option CounterEvent) :=
  match action with
  | .add delta =>
      match checkedAddI64 s.value delta with
      | some v => ({ s with value := v }, .ok (some (.added v)))
      | none => (s, .error .malformedInput)
  | .rejectZero => (s, .error .malformedInput)

theorem step_add_some (s : CounterAppliance) (delta : Int64) (v : Int64)
    (h : checkedAddI64 s.value delta = some v) :
    step s (.add delta) =
      ({ s with value := v }, .ok (some (.added v))) := by
  simp [step, h]

theorem step_add_none (s : CounterAppliance) (delta : Int64)
    (h : checkedAddI64 s.value delta = none) :
    step s (.add delta) = (s, .error .malformedInput) := by
  simp [step, h]

theorem step_rejectZero (s : CounterAppliance) :
    step s .rejectZero = (s, .error .malformedInput) := rfl

/-- A failed step always leaves the appliance unchanged. -/
theorem step_error_leaves_state (s : CounterAppliance) (action : CounterAction)
    (e : Fault) (h : (step s action).2 = .error e) :
    (step s action).1 = s := by
  cases action with
  | rejectZero => rfl
  | add delta =>
      cases hv : checkedAddI64 s.value delta with
      | none =>
          rw [step_add_none s delta hv]
      | some v =>
          rw [step_add_some s delta v hv] at h
          simp at h

/-- Failed steps preserve tick and canonical state digest. -/
theorem step_error_preserves_tick_and_digest (s : CounterAppliance)
    (action : CounterAction) (e : Fault)
    (h : (step s action).2 = .error e) :
    (step s action).1.tick = s.tick ∧
      (step s action).1.stateDigest = s.stateDigest := by
  have hs := step_error_leaves_state s action e h
  rw [hs]
  exact ⟨rfl, rfl⟩

/-- Overflowing `Add` yields `MalformedInput` and leaves the state unchanged. -/
theorem step_add_overflow (s : CounterAppliance) (delta : Int64)
    (h : checkedAddI64 s.value delta = none) :
    (step s (.add delta)).1 = s ∧
      (step s (.add delta)).2 = .error .malformedInput := by
  rw [step_add_none s delta h]
  exact ⟨rfl, rfl⟩

/-- Advances the logical tick using checked `u64` increment. -/
def advanceTick (s : CounterAppliance) :
    CounterAppliance × Except Fault (Event CounterEvent) :=
  match checkedAddU64 s.tick 1 with
  | some t => ({ s with tick := t }, .ok (.ticked t))
  | none => (s, .error .invalidState)

theorem advanceTick_some (s : CounterAppliance) (t : UInt64)
    (h : checkedAddU64 s.tick 1 = some t) :
    advanceTick s = ({ s with tick := t }, .ok (.ticked t)) := by
  simp [advanceTick, h]

theorem advanceTick_none (s : CounterAppliance)
    (h : checkedAddU64 s.tick 1 = none) :
    advanceTick s = (s, .error .invalidState) := by
  simp [advanceTick, h]

theorem advanceTick_success (s : CounterAppliance)
    (h : s.tick.toNat + 1 < 2 ^ 64) :
    (advanceTick s).1.tick = UInt64.ofNat (s.tick.toNat + 1) ∧
      (advanceTick s).1.tick.toNat = s.tick.toNat + 1 ∧
      (advanceTick s).2 = .ok (.ticked (UInt64.ofNat (s.tick.toNat + 1))) := by
  have hsome := checkedAddU64_eq_some_of_lt (a := s.tick) (b := 1) (by
    simpa using h)
  have h1 : (1 : UInt64).toNat = 1 := by decide
  rw [h1] at hsome
  rw [advanceTick_some s _ hsome]
  refine ⟨rfl, uint64_ofNat_toNat h, rfl⟩

theorem advanceTick_overflow_iff (s : CounterAppliance) :
    (advanceTick s).2 = .error .invalidState ↔ s.tick = U64_MAX := by
  constructor
  · intro h
    cases hc : checkedAddU64 s.tick 1 with
    | some t =>
        rw [advanceTick_some s t hc] at h
        simp at h
    | none =>
        exact (uint64_eq_max_iff s.tick).2 ((checkedAddU64_one_none_iff s.tick).1 hc)
  · intro h
    have hn : checkedAddU64 s.tick 1 = none :=
      (checkedAddU64_one_none_iff s.tick).2 ((uint64_eq_max_iff s.tick).1 h)
    rw [advanceTick_none s hn]

theorem advanceTick_error_leaves_state (s : CounterAppliance) (e : Fault)
    (h : (advanceTick s).2 = .error e) :
    (advanceTick s).1 = s := by
  cases hc : checkedAddU64 s.tick 1 with
  | none => rw [advanceTick_none s hc]
  | some t =>
      rw [advanceTick_some s t hc] at h
      simp at h

/-- Resets tick and value to the initial state, preserving configuration. -/
def reset (s : CounterAppliance) : CounterAppliance × Except Fault Unit :=
  ({ s with tick := 0, value := Int64.ofUInt64 s.config.seed }, .ok ())

theorem reset_state (s : CounterAppliance) :
    (reset s).1 = initialState s.config := by
  rfl

theorem reset_ok (s : CounterAppliance) :
    (reset s).2 = .ok () := rfl

theorem reset_restores_initial_state (s : CounterAppliance) :
    (reset s).1 = initialState s.config ∧ (reset s).2 = .ok () :=
  ⟨reset_state s, reset_ok s⟩

theorem reset_restores_initial_digest (s : CounterAppliance) :
    (reset s).1.stateDigest = (initialState s.config).stateDigest := by
  rw [reset_state]

theorem stateDigest_eq_of_fields (a b : CounterAppliance)
    (hseed : a.config.seed = b.config.seed)
    (hhz : a.config.tickHz = b.config.tickHz)
    (htick : a.tick = b.tick)
    (hvalue : a.value = b.value) :
    a.stateDigest = b.stateDigest := by
  unfold stateDigest
  rw [hseed, hhz, htick, hvalue]

/-- Deterministic initialization and single action: identical configs and
actions produce identical updated states and canonical digests. -/
theorem deterministic_init_step_digest (config : InitConfig)
    (action : CounterAction) {a b : CounterAppliance}
    (ha : init config = .ok a) (hb : init config = .ok b) :
    (step a action).1 = (step b action).1 ∧
      (step a action).1.stateDigest = (step b action).1.stateDigest := by
  have hab : a = b := (init_deterministic config ha hb).1
  subst hab
  exact ⟨rfl, rfl⟩

/-- Deterministic tick advancement from identical states. -/
theorem deterministic_advance_tick (a b : CounterAppliance) (h : a = b) :
    (advanceTick a).1 = (advanceTick b).1 ∧
      (advanceTick a).1.stateDigest = (advanceTick b).1.stateDigest := by
  subst h
  exact ⟨rfl, rfl⟩


/-! ### Concrete vectors mirroring the Rust counter tests -/

theorem test_initial_digest_42_60 :
    (initialState (InitConfig.new 42 60)).stateDigest =
      { value := 7625309789371745136 } := by decide

theorem test_add_10 :
    step (initialState (InitConfig.new 42 60)) (.add 10) =
      ({ config := InitConfig.new 42 60, tick := 0, value := 52 },
        .ok (some (.added 52))) := by decide

theorem test_add_10_digest :
    (step (initialState (InitConfig.new 42 60)) (.add 10)).1.stateDigest =
      { value := 3160678975436566318 } := by decide

theorem test_advance_tick :
    let s1 := (step (initialState (InitConfig.new 42 60)) (.add 10)).1
    (advanceTick s1).1.tick = 1 ∧
      (advanceTick s1).2 = .ok (.ticked 1) ∧
      (advanceTick s1).1.stateDigest = { value := 13558456447287934767 } := by
  decide

theorem test_bad_version_init :
    init { seed := 1, tickHz := 60, contractVersion := (99, 0, 0) } =
      .error (.incompatibleVersion CONTRACT_VERSION (99, 0, 0)) := by decide

theorem test_bad_hz_init :
    init (InitConfig.new 1 0) = .error .malformedInput := by decide

theorem test_rejectZero_no_mutation :
    step (initialState (InitConfig.new 10 60)) .rejectZero =
      (initialState (InitConfig.new 10 60), .error .malformedInput) := by decide

theorem test_checkedAddI64_overflow :
    checkedAddI64 Int64.maxValue 1 = none := by decide

theorem test_checkedAddI64_underflow :
    checkedAddI64 Int64.minValue (-1) = none := by decide

theorem test_advanceTick_overflow :
    let s := { (initialState (InitConfig.new 1 60)) with tick := U64_MAX }
    (advanceTick s).1 = s ∧
      (advanceTick s).2 = .error .invalidState := by decide

theorem test_reset_restores_initial :
    let s0 := initialState (InitConfig.new 7 60)
    let s1 := (step s0 (.add 5)).1
    let s2 := (advanceTick s1).1
    s0.stateDigest = { value := 6911278524610520576 } ∧
      s2.tick = 1 ∧
      s2.stateDigest = { value := 7327992999443774762 } ∧
      s2.stateDigest ≠ s0.stateDigest ∧
      (reset s2).1.stateDigest = s0.stateDigest := by
  decide

end CounterAppliance

/-- `CounterAppliance` realizes the generic appliance contract, using the
default unsupported snapshot/restore operations. -/
instance counterApplianceContract : Appliance CounterAppliance where
  Action := CounterAction
  EventType := CounterEvent
  Snapshot := CounterSnapshot
  init := CounterAppliance.init
  capabilities := CounterAppliance.capabilities
  tick := fun s => CounterAppliance.tick s
  step := CounterAppliance.step
  advanceTick := CounterAppliance.advanceTick
  reset := CounterAppliance.reset
  stateDigest := CounterAppliance.stateDigest

theorem counter_tick_is_state_tick (s : CounterAppliance) :
    (Appliance.tick s : UInt64) = CounterAppliance.tick s := rfl

theorem counter_capabilities_none (s : CounterAppliance) :
    (Appliance.capabilities s : Capabilities) = Capabilities.none := rfl

theorem counter_snapshot_unsupported (s : CounterAppliance) :
    (Appliance.snapshot s : Except Fault CounterSnapshot) =
      .error .unsupportedOperation := rfl

theorem counter_restore_unsupported (s : CounterAppliance)
    (snap : CounterSnapshot) :
    (Appliance.restore s snap).1 = s ∧
      (Appliance.restore s snap).2 = .error .unsupportedOperation := by
  constructor <;> rfl

/-- The contract's default snapshot helper returns `UnsupportedOperation`. -/
theorem counter_default_snapshot (s : CounterAppliance) :
    (Appliance.defaultSnapshot s : Except Fault CounterSnapshot) =
      .error .unsupportedOperation := rfl

/-- The contract's default restore helper returns `UnsupportedOperation` and
leaves the appliance unchanged. -/
theorem counter_default_restore (s : CounterAppliance) (snap : CounterSnapshot) :
    (Appliance.defaultRestore s snap).1 = s ∧
      (Appliance.defaultRestore s snap).2 = .error .unsupportedOperation := by
  constructor <;> rfl

end Brix
