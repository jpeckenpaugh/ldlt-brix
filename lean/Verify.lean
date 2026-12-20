import Brix

/-!
# Runtime verification executable

Runs finite, compiled checks over the Brix core contract, canonical FNV-1a
hasher, counter appliance model, and Linux input-ring protocol model. The
universal claims are proved in the modules; this executable re-exercises the
concrete constants, vectors, and contract laws at runtime and exits nonzero on
any failure.
-/

open Brix

structure Check where
  name : String
  passed : Bool

def ck (name : String) (passed : Bool) : Check :=
  { name := name, passed := passed }

def validState : CounterAppliance :=
  CounterAppliance.initialState (InitConfig.new 42 60)

def afterAdd10 : CounterAppliance :=
  (CounterAppliance.step validState (.add 10)).1

def afterTick : CounterAppliance :=
  (CounterAppliance.advanceTick afterAdd10).1

def resetTestInitial : CounterAppliance :=
  CounterAppliance.initialState (InitConfig.new 7 60)

def resetTestAdvanced : CounterAppliance :=
  (CounterAppliance.advanceTick
    (CounterAppliance.step resetTestInitial (.add 5)).1).1

def mockSinkRun : MockSink × Bool :=
  let s0 := MockSink.empty
  let r1 := dispatchInput (.key 44 2) s0
  let r2 := dispatchInput (.pointerMove 10 20) r1.1
  let r3 := dispatchInput (.pointerClick 30 40) r2.1
  let r4 := dispatchInput .pointerLeave r3.1
  (r4.1, r1.2 && !r2.2 && r3.2 && !r4.2)

def counterSnapshotResult : Except Fault CounterSnapshot :=
  Appliance.snapshot validState

def counterDefaultSnapshotResult : Except Fault CounterSnapshot :=
  Appliance.defaultSnapshot validState

def counterDefaultRestoreResult : CounterAppliance × Except Fault Unit :=
  Appliance.defaultRestore validState (7, 9)

def checks : List Check :=
  [ -- Core contract constants and validation
    ck "contract.version" (decide (CONTRACT_VERSION = (0, 1, 0))),
    ck "contract.validate.ok" (decide ((InitConfig.new 42 60).validate = .ok ())),
    ck "contract.validate.newVersion"
      (decide ((InitConfig.new 42 60).contractVersion = CONTRACT_VERSION)),
    ck "contract.validate.badVersionWins"
      (decide ((InitConfig.mk 1 0 (99, 0, 0)).validate =
        .error (.incompatibleVersion CONTRACT_VERSION (99, 0, 0)))),
    ck "contract.validate.badVersionWinsOverZeroTick"
      (decide ((InitConfig.mk 0 0 (0, 2, 0)).validate =
        .error (.incompatibleVersion CONTRACT_VERSION (0, 2, 0)))),
    ck "contract.validate.zeroTick"
      (decide ((InitConfig.new 1 0).validate = .error .malformedInput)),
    ck "contract.validate.okIff"
      (decide (((InitConfig.new 7 1).validate = .ok ()) ↔ (1 : UInt32) ≠ 0)),
    ck "contract.capabilities.none"
      (decide (Capabilities.none =
        ({ presentation := false, snapshots := false, inspection := false } :
          Capabilities))),
    ck "contract.capabilities.all"
      (decide (Capabilities.all =
        ({ presentation := true, snapshots := true, inspection := true } :
          Capabilities))),
    ck "contract.capabilities.noneNeAll"
      (decide (Capabilities.none ≠ Capabilities.all)),
    ck "contract.tick.matchesState" (decide ((Appliance.tick validState : UInt64) = 0)),
    ck "contract.capabilities.counterNone"
      (decide ((Appliance.capabilities validState : Capabilities) = Capabilities.none)),
    ck "contract.snapshot.unsupported"
      (decide (counterSnapshotResult = .error .unsupportedOperation)),
    ck "contract.defaultSnapshot.unsupported"
      (decide (counterDefaultSnapshotResult = .error .unsupportedOperation)),
    ck "contract.defaultRestore.unsupported"
      (decide (counterDefaultRestoreResult.1 = validState ∧
        counterDefaultRestoreResult.2 = .error .unsupportedOperation)),

    -- Canonical FNV-1a 64 hasher
    ck "hash.offsetBasis" (decide (OFFSET_BASIS = 0xcbf29ce484222325)),
    ck "hash.prime" (decide (PRIME = 0x0100000001b3)),
    ck "hash.versionPrefix"
      (decide (u16Bytes CONTRACT_VERSION.1 ++
          u16Bytes CONTRACT_VERSION.2.1 ++
          u16Bytes CONTRACT_VERSION.2.2 = [0, 0, 1, 0, 0, 0])),
    ck "hash.newFold"
      (decide (Hasher.new =
        (Hasher.mk OFFSET_BASIS).writeBytes [0, 0, 1, 0, 0, 0])),
    ck "hash.emptyDigest"
      (decide (Hasher.new.finish = { value := 4029121816200459436 })),
    ck "hash.sampleDigest"
      (decide (((((Hasher.new.writeByte (0xAB : UInt8)).writeU32
          (0x11223344 : UInt32)).writeU64 (0x0102030405060708 : UInt64)).writeI64
          (-2 : Int64)).finish = { value := 7497046844489874588 })),
    ck "hash.u16Bytes"
      (decide (u16Bytes (0x0102 : UInt16) = [(2 : UInt8), 1])),
    ck "hash.u32Bytes"
      (decide (u32Bytes (0x01020304 : UInt32) = [(4 : UInt8), 3, 2, 1])),
    ck "hash.u64Bytes"
      (decide (u64Bytes (0x0102030405060708 : UInt64) =
        [(8 : UInt8), 7, 6, 5, 4, 3, 2, 1])),
    ck "hash.i64Minus1Bytes"
      (decide (i64Bytes (-1 : Int64) =
        [(255 : UInt8), 255, 255, 255, 255, 255, 255, 255])),
    ck "hash.i64Minus2Bytes"
      (decide (i64Bytes (-2 : Int64) =
        [(254 : UInt8), 255, 255, 255, 255, 255, 255, 255])),
    ck "hash.i64MinBytes"
      (decide (i64Bytes (-9223372036854775808 : Int64) =
        [(0 : UInt8), 0, 0, 0, 0, 0, 0, 128])),
    ck "hash.byteOrderSensitive"
      (decide (((Hasher.mk OFFSET_BASIS).writeBytes [(1 : UInt8), 2]).state ≠
        ((Hasher.mk OFFSET_BASIS).writeBytes [(2 : UInt8), 1]).state)),
    ck "hash.append"
      (decide (((Hasher.mk 12345).writeBytes [1, 2, 3]).state =
        (((Hasher.mk 12345).writeBytes [1, 2]).writeBytes [3]).state)),

    -- Counter appliance
    ck "counter.init.ok"
      (decide (CounterAppliance.init (InitConfig.new 42 60) = .ok validState)),
    ck "counter.init.digest"
      (decide (validState.stateDigest = { value := 7625309789371745136 })),
    ck "counter.init.badVersion"
      (decide (CounterAppliance.init
          { seed := 1, tickHz := 60, contractVersion := (99, 0, 0) } =
        .error (.incompatibleVersion CONTRACT_VERSION (99, 0, 0)))),
    ck "counter.init.badTick"
      (decide (CounterAppliance.init (InitConfig.new 1 0) =
        .error .malformedInput)),
    ck "counter.add10.result"
      (decide (CounterAppliance.step validState (.add 10) =
        ({ config := InitConfig.new 42 60, tick := 0, value := 52 },
         .ok (some (.added 52))))),
    ck "counter.add10.digest"
      (decide (afterAdd10.stateDigest = { value := 3160678975436566318 })),
    ck "counter.advanceTick.result"
      (decide ((CounterAppliance.advanceTick afterAdd10).1 = afterTick ∧
        afterTick.tick = 1 ∧
        (CounterAppliance.advanceTick afterAdd10).2 = .ok (.ticked 1))),
    ck "counter.advanceTick.digest"
      (decide (afterTick.stateDigest = { value := 13558456447287934767 })),
    ck "counter.rejectZero.error"
      (decide (CounterAppliance.step validState .rejectZero =
        (validState, .error .malformedInput))),
    ck "counter.rejectZero.noMutation"
      (decide ((CounterAppliance.step validState .rejectZero).1.tick = validState.tick ∧
        (CounterAppliance.step validState .rejectZero).1.stateDigest =
          validState.stateDigest)),
    ck "counter.addOverflow.error"
      (decide (CounterAppliance.step
          { validState with value := Int64.maxValue } (.add 1) =
        ({ validState with value := Int64.maxValue }, .error .malformedInput))),
    ck "counter.checkedAddI64.overflow"
      (decide (checkedAddI64 Int64.maxValue 1 = none)),
    ck "counter.checkedAddI64.underflow"
      (decide (checkedAddI64 Int64.minValue (-1) = none)),
    ck "counter.tickOverflow.error"
      (decide (CounterAppliance.advanceTick { validState with tick := U64_MAX } =
        ({ validState with tick := U64_MAX }, .error .invalidState))),
    ck "counter.tickOverflow.iff"
      (decide (((CounterAppliance.advanceTick
          { validState with tick := U64_MAX }).2 = .error .invalidState) ↔
        U64_MAX = U64_MAX)),
    ck "counter.reset.initialDigest"
      (decide (resetTestInitial.stateDigest = { value := 6911278524610520576 })),
    ck "counter.reset.advancedDigest"
      (decide (resetTestAdvanced.tick = 1 ∧
        resetTestAdvanced.stateDigest = { value := 7327992999443774762 } ∧
        resetTestAdvanced.stateDigest ≠ resetTestInitial.stateDigest)),
    ck "counter.reset.restores"
      (decide ((CounterAppliance.reset resetTestAdvanced).1 = resetTestInitial ∧
        (CounterAppliance.reset resetTestAdvanced).2 = .ok () ∧
        (CounterAppliance.reset resetTestAdvanced).1.stateDigest =
          resetTestInitial.stateDigest)),

    -- Linux input-ring protocol
    ck "input.KIND_KEY" (decide (KIND_KEY = 1)),
    ck "input.KIND_POINTER_MOVE" (decide (KIND_POINTER_MOVE = 2)),
    ck "input.KIND_POINTER_CLICK" (decide (KIND_POINTER_CLICK = 3)),
    ck "input.KIND_POINTER_LEAVE" (decide (KIND_POINTER_LEAVE = 4)),
    ck "input.RECORD_LEN" (decide (RECORD_LEN = 16)),
    ck "input.allZeroRecord"
      (decide (allZeroRecord (List.replicate 16 (0 : UInt8)) = true)),
    ck "input.short.empty"
      (decide (decodeInputRecord ([] : List UInt8) = none)),
    ck "input.short.15"
      (decide (decodeInputRecord (List.replicate 15 (1 : UInt8)) = none)),
    ck "input.allZero.none"
      (decide (decodeInputRecord (List.replicate 16 (0 : UInt8)) = none)),
    ck "input.key33"
      (decide (decodeInputRecord
          ([1, 5, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) =
        some (.key 33 5))),
    ck "input.key33.bytes"
      (decide (([1, 5, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8)[2]! = 33 ∧
        ([1, 5, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8)[3]! = 0)),
    ck "input.key.negative"
      (decide (decodeInputRecord
          ([1, 0, 251, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) =
        some (.key (-5) 0))),
    ck "input.pointerMove"
      (decide (decodeInputRecord
          ([2, 0, 0, 0, 123, 0, 0, 0, 211, 255, 255, 255, 0, 0, 0, 0] : List UInt8) =
        some (.pointerMove 123 (-45)))),
    ck "input.pointerClick"
      (decide (decodeInputRecord
          ([3, 2, 0, 0, 31, 3, 0, 0, 87, 2, 0, 0, 0, 0, 0, 0] : List UInt8) =
        some (.pointerClick 799 599))),
    ck "input.pointerLeave"
      (decide (decodeInputRecord
          ([4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) =
        some .pointerLeave)),
    ck "input.unknownKind"
      (decide (decodeInputRecord
          ([99, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) = none)),
    ck "input.kindZeroNonzero"
      (decide (decodeInputRecord
          ([0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) = none)),
    ck "input.reservedIgnored"
      (decide (decodeInputRecord
          ([2, 0, 0, 0, 123, 0, 0, 0, 211, 255, 255, 255, 222, 173, 190, 239] :
            List UInt8) = some (.pointerMove 123 (-45)))),
    ck "input.signedBoundaries"
      (decide (decodeI16LE 0 128 = -32768 ∧ decodeI16LE 255 255 = -1 ∧
        decodeI32LE 0 0 0 128 = -2147483648 ∧
        decodeI32LE 255 255 255 255 = -1)),
    ck "input.decodeI16LE.signedFormula"
      (decide ((decodeI16LE 211 255).toInt = -45)),
    ck "input.decodeI32LE.signedFormula"
      (decide ((decodeI32LE 211 255 255 255).toInt = -45)),
    ck "input.dispatch.key"
      (decide ((dispatchInput (.key 44 2) MockSink.empty).1.calls =
        ["key 44 mods 2"] ∧ (dispatchInput (.key 44 2) MockSink.empty).2 = true)),
    ck "input.dispatch.move"
      (decide ((dispatchInput (.pointerMove 10 20) MockSink.empty).1.calls =
        ["move 10 20"] ∧ (dispatchInput (.pointerMove 10 20) MockSink.empty).2 = false)),
    ck "input.dispatch.click"
      (decide ((dispatchInput (.pointerClick 30 40) MockSink.empty).1.calls =
        ["click 30 40"] ∧ (dispatchInput (.pointerClick 30 40) MockSink.empty).2 = true)),
    ck "input.dispatch.leave"
      (decide ((dispatchInput .pointerLeave MockSink.empty).1.calls =
        ["leave"] ∧ (dispatchInput .pointerLeave MockSink.empty).2 = false)),
    ck "input.dispatch.sequence"
      (decide (mockSinkRun.1.calls =
        ["key 44 mods 2", "move 10 20", "click 30 40", "leave"] ∧
        mockSinkRun.2 = true)),
    ck "input.resultChanged.0" (decide (resultChanged 0 = false)),
    ck "input.resultChanged.1" (decide (resultChanged 1 = true)),
    ck "input.resultChanged.2" (decide (resultChanged 2 = true)),
    ck "input.resultChanged.3" (decide (resultChanged 3 = true)),
    ck "input.resultChanged.4" (decide (resultChanged 4 = false)),
    ck "input.resultChanged.5" (decide (resultChanged 5 = true)),
    ck "input.resultChanged.other" (decide (resultChanged 6 = false ∧
      resultChanged (-1) = false ∧ resultChanged 999 = false)) ]

def main : IO UInt32 := do
  let failed := checks.filter (fun c => !c.passed)
  if failed.isEmpty then
    IO.println s!"verify: all {checks.length} runtime checks passed"
    pure 0
  else
    for c in failed do
      IO.eprintln s!"verify: FAILED {c.name}"
    IO.eprintln s!"verify: {failed.length} of {checks.length} runtime checks failed"
    pure 1
