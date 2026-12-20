import Brix.Contract

/-!
# Canonical FNV-1a 64 hasher model

Lean model of `CanonicalHasher` in `crates/ldlt-brix-core/src/lib.rs`.

The Rust implementation keeps a `u64` state and folds bytes with FNV-1a 64:
`state ^= byte; state = state.wrapping_mul(PRIME)`. Here the state is a `Nat`
reduced modulo `2^64` after every step; `WellFormed` tracks the bound, and
`finish` packages the result as a `Brix.StateDigest`. Byte sequences are
explicit little-endian decompositions of `UInt16`/`UInt32`/`UInt64`/`Int64`
values.
-/

namespace Brix

/-- FNV-1a 64-bit offset basis `0xcbf29ce484222325`. -/
def OFFSET_BASIS : Nat := 0xcbf29ce484222325

/-- FNV-1a 64-bit prime `0x0100000001b3`. -/
def PRIME : Nat := 0x0100000001b3

/-- Modulus of the 64-bit hasher state. -/
def HASH_MOD : Nat := 2 ^ 64

/-- One FNV-1a byte fold step, reduced modulo `2^64`. -/
def fnvStep (state : Nat) (b : UInt8) : Nat :=
  ((state ^^^ b.toNat) * PRIME) % HASH_MOD

/-- `state` stays below `2^64` after a byte step. -/
theorem fnvStep_lt (state : Nat) (b : UInt8) : fnvStep state b < HASH_MOD := by
  unfold fnvStep
  apply Nat.mod_lt
  decide

/-- Byte `k` of a little-endian decomposition (`k * 8` bits from the bottom). -/
def leByte0 (n : Nat) : UInt8 := UInt8.ofNat (n % 256)
def leByte1 (n : Nat) : UInt8 := UInt8.ofNat ((n / 256) % 256)
def leByte2 (n : Nat) : UInt8 := UInt8.ofNat ((n / 65536) % 256)
def leByte3 (n : Nat) : UInt8 := UInt8.ofNat ((n / 16777216) % 256)
def leByte4 (n : Nat) : UInt8 := UInt8.ofNat ((n / 4294967296) % 256)
def leByte5 (n : Nat) : UInt8 := UInt8.ofNat ((n / 1099511627776) % 256)
def leByte6 (n : Nat) : UInt8 := UInt8.ofNat ((n / 281474976710656) % 256)
def leByte7 (n : Nat) : UInt8 := UInt8.ofNat ((n / 72057594037927936) % 256)

/-- Explicit little-endian byte sequence for a `u16`. -/
def u16Bytes (v : UInt16) : List UInt8 :=
  [leByte0 v.toNat, leByte1 v.toNat]

/-- Explicit little-endian byte sequence for a `u32`. -/
def u32Bytes (v : UInt32) : List UInt8 :=
  [leByte0 v.toNat, leByte1 v.toNat, leByte2 v.toNat, leByte3 v.toNat]

/-- Explicit little-endian byte sequence for a natural below `2^64`. -/
def u64BytesNat (n : Nat) : List UInt8 :=
  [leByte0 n, leByte1 n, leByte2 n, leByte3 n,
   leByte4 n, leByte5 n, leByte6 n, leByte7 n]

/-- Explicit little-endian byte sequence for a `u64`. -/
def u64Bytes (v : UInt64) : List UInt8 :=
  u64BytesNat v.toNat

/-- Two's-complement 64-bit pattern of an `i64` as a natural number. -/
def i64Bits (v : Int64) : Nat :=
  v.toBitVec.toNat

/-- Explicit little-endian two's-complement byte sequence for an `i64`. -/
def i64Bytes (v : Int64) : List UInt8 :=
  u64BytesNat (i64Bits v)

/-- FNV-1a 64 hasher mirroring `CanonicalHasher`. -/
structure Hasher where
  state : Nat
deriving DecidableEq, Repr

namespace Hasher

/-- Feeds one byte into the hasher. -/
def writeByte (h : Hasher) (b : UInt8) : Hasher :=
  { state := fnvStep h.state b }

/-- Feeds a byte sequence left-to-right. -/
def writeBytes (h : Hasher) (bytes : List UInt8) : Hasher :=
  bytes.foldl (fun acc b => acc.writeByte b) h

/-- Feeds a `u16` in little-endian order. -/
def writeU16 (h : Hasher) (v : UInt16) : Hasher :=
  h.writeBytes (u16Bytes v)

/-- Feeds a `u32` in little-endian order. -/
def writeU32 (h : Hasher) (v : UInt32) : Hasher :=
  h.writeBytes (u32Bytes v)

/-- Feeds a `u64` in little-endian order. -/
def writeU64 (h : Hasher) (v : UInt64) : Hasher :=
  h.writeBytes (u64Bytes v)

/-- Feeds an `i64` in little-endian two's-complement order. -/
def writeI64 (h : Hasher) (v : Int64) : Hasher :=
  h.writeBytes (i64Bytes v)

/-- Seeds with the FNV offset basis and folds the contract version as three
little-endian `u16` components. -/
def new : Hasher :=
  let h0 : Hasher := { state := OFFSET_BASIS }
  let h1 := h0.writeU16 CONTRACT_VERSION.1
  let h2 := h1.writeU16 CONTRACT_VERSION.2.1
  h2.writeU16 CONTRACT_VERSION.2.2

/-- Finalizes the canonical digest. -/
def finish (h : Hasher) : StateDigest :=
  { value := h.state }

/-- The hasher state is a valid 64-bit unsigned value. -/
def WellFormed (h : Hasher) : Prop :=
  h.state < HASH_MOD

theorem writeByte_wellFormed (h : Hasher) (b : UInt8) :
    h.writeByte b |>.WellFormed := by
  unfold WellFormed writeByte
  exact fnvStep_lt h.state b

theorem new_wellFormed : Hasher.new.WellFormed := by
  show Hasher.new.state < HASH_MOD
  decide

theorem writeBytes_nil (h : Hasher) : h.writeBytes [] = h := rfl

theorem writeByte_state (h : Hasher) (b : UInt8) :
    (h.writeByte b).state = fnvStep h.state b := rfl

theorem writeBytes_cons (h : Hasher) (b : UInt8) (bs : List UInt8) :
    h.writeBytes (b :: bs) = (h.writeByte b).writeBytes bs := rfl

theorem writeBytes_wellFormed (h : Hasher) (bytes : List UInt8)
    (hw : h.WellFormed) : (h.writeBytes bytes).WellFormed := by
  induction bytes generalizing h with
  | nil => exact hw
  | cons b rest ih =>
      rw [writeBytes_cons]
      exact ih (h.writeByte b) (writeByte_wellFormed h b)

/-- Folding appended byte lists is sequential folding. -/
theorem writeBytes_append (h : Hasher) (bs cs : List UInt8) :
    h.writeBytes (bs ++ cs) = (h.writeBytes bs).writeBytes cs := by
  induction bs generalizing h with
  | nil => rfl
  | cons b rest ih =>
      rw [List.cons_append, writeBytes_cons, writeBytes_cons, ih]

theorem writeU16_eq (h : Hasher) (v : UInt16) :
    h.writeU16 v = h.writeBytes (u16Bytes v) := rfl

theorem writeU32_eq (h : Hasher) (v : UInt32) :
    h.writeU32 v = h.writeBytes (u32Bytes v) := rfl

theorem writeU64_eq (h : Hasher) (v : UInt64) :
    h.writeU64 v = h.writeBytes (u64Bytes v) := rfl

theorem writeI64_eq (h : Hasher) (v : Int64) :
    h.writeI64 v = h.writeBytes (i64Bytes v) := rfl

/-- Exact little-endian bytes of a `u16`. -/
theorem u16Bytes_exact (v : UInt16) :
    u16Bytes v =
      [UInt8.ofNat (v.toNat % 256),
       UInt8.ofNat ((v.toNat / 256) % 256)] := rfl

/-- Exact little-endian bytes of a `u32`. -/
theorem u32Bytes_exact (v : UInt32) :
    u32Bytes v =
      [UInt8.ofNat (v.toNat % 256),
       UInt8.ofNat ((v.toNat / 256) % 256),
       UInt8.ofNat ((v.toNat / 65536) % 256),
       UInt8.ofNat ((v.toNat / 16777216) % 256)] := rfl

/-- Exact little-endian bytes of a `u64`. -/
theorem u64Bytes_exact (v : UInt64) :
    u64Bytes v =
      [UInt8.ofNat (v.toNat % 256),
       UInt8.ofNat ((v.toNat / 256) % 256),
       UInt8.ofNat ((v.toNat / 65536) % 256),
       UInt8.ofNat ((v.toNat / 16777216) % 256),
       UInt8.ofNat ((v.toNat / 4294967296) % 256),
       UInt8.ofNat ((v.toNat / 1099511627776) % 256),
       UInt8.ofNat ((v.toNat / 281474976710656) % 256),
       UInt8.ofNat ((v.toNat / 72057594037927936) % 256)] := rfl

/-- Exact little-endian two's-complement bytes of an `i64`. -/
theorem i64Bytes_exact (v : Int64) :
    i64Bytes v =
      [UInt8.ofNat (i64Bits v % 256),
       UInt8.ofNat ((i64Bits v / 256) % 256),
       UInt8.ofNat ((i64Bits v / 65536) % 256),
       UInt8.ofNat ((i64Bits v / 16777216) % 256),
       UInt8.ofNat ((i64Bits v / 4294967296) % 256),
       UInt8.ofNat ((i64Bits v / 1099511627776) % 256),
       UInt8.ofNat ((i64Bits v / 281474976710656) % 256),
       UInt8.ofNat ((i64Bits v / 72057594037927936) % 256)] := rfl

theorem u16Bytes_length (v : UInt16) : (u16Bytes v).length = 2 := rfl
theorem u32Bytes_length (v : UInt32) : (u32Bytes v).length = 4 := rfl
theorem u64Bytes_length (v : UInt64) : (u64Bytes v).length = 8 := rfl
theorem i64Bytes_length (v : Int64) : (i64Bytes v).length = 8 := rfl

/-- Version prefix bytes: three little-endian `u16`s for `(0, 1, 0)`. -/
theorem versionPrefix_bytes :
    u16Bytes CONTRACT_VERSION.1 ++
        u16Bytes CONTRACT_VERSION.2.1 ++
        u16Bytes CONTRACT_VERSION.2.2 =
      [(0 : UInt8), 0, 1, 0, 0, 0] := by
  decide

/-- The initial hasher state is the fold of FNV over the version prefix. -/
theorem new_eq_versionPrefix :
    Hasher.new =
      (Hasher.mk OFFSET_BASIS).writeBytes [0, 0, 1, 0, 0, 0] := by
  decide

/-- Concrete little-endian byte vectors. -/
theorem u16_0102_bytes : u16Bytes 0x0102 = [(2 : UInt8), 1] := by decide
theorem u32_01020304_bytes : u32Bytes 0x01020304 = [(4 : UInt8), 3, 2, 1] := by decide
theorem u64_0102030405060708_bytes :
    u64Bytes 0x0102030405060708 = [(8 : UInt8), 7, 6, 5, 4, 3, 2, 1] := by decide
theorem i64_minus1_bytes :
    i64Bytes (-1) = [(255 : UInt8), 255, 255, 255, 255, 255, 255, 255] := by decide
theorem i64_minus2_bytes :
    i64Bytes (-2) = [(254 : UInt8), 255, 255, 255, 255, 255, 255, 255] := by decide
theorem i64_min_bytes :
    i64Bytes (-9223372036854775808) =
      [(0 : UInt8), 0, 0, 0, 0, 0, 0, 128] := by decide

/-- Byte order matters for FNV-1a folding. -/
theorem byte_order_sensitivity :
    ((Hasher.mk OFFSET_BASIS).writeBytes [(1 : UInt8), 2]).state ≠
      ((Hasher.mk OFFSET_BASIS).writeBytes [(2 : UInt8), 1]).state := by
  decide

/-- Digest of the empty hasher (version prefix only). -/
theorem empty_digest :
    Hasher.new.finish = { value := 4029121816200459436 } := by
  decide

/-- Digest after one byte, one `u32`, one `u64`, and one `i64`. -/
theorem sample_digest :
    ((((Hasher.new.writeByte (0xAB : UInt8)).writeU32 (0x11223344 : UInt32)).writeU64
        (0x0102030405060708 : UInt64)).writeI64 (-2 : Int64)).finish =
      { value := 7497046844489874588 } := by
  decide

end Hasher

end Brix
