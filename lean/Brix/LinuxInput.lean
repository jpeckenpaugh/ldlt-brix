/-!
# Linux input-ring protocol model

Lean model of the 16-byte little-endian input records in
`crates/ldlt-brix-linux/src/protocol.rs` (the experimental Brix-on-Linux
subset of Lodolite Brix).

Layout:
- byte 0: kind (`1` key, `2` pointer move, `3` pointer click, `4` leave)
- byte 1: modifier bitmask
- bytes 2..3: signed `i16` key/button code, little endian
- bytes 4..7: signed `i32` x, little endian
- bytes 8..11: signed `i32` y, little endian
- bytes 12..15: reserved (ignored by decoding)

Short buffers, all-zero records, and unknown kinds decode to `none`.
-/

namespace Brix

def KIND_KEY : UInt8 := 1
def KIND_POINTER_MOVE : UInt8 := 2
def KIND_POINTER_CLICK : UInt8 := 3
def KIND_POINTER_LEAVE : UInt8 := 4
def RECORD_LEN : Nat := 16

inductive InputEvent where
  | key (code : Int16) (mods : UInt8)
  | pointerMove (x y : Int32)
  | pointerClick (x y : Int32)
  | pointerLeave
deriving DecidableEq, Repr

/-- Byte access with zero padding beyond the end, used only after the
explicit `RECORD_LEN` length guard in `decodeInputRecord`. -/
def recordByte (bytes : List UInt8) (i : Nat) : UInt8 :=
  bytes.getD i 0

/-- All sixteen record bytes are zero. -/
def allZeroRecord (bytes : List UInt8) : Bool :=
  (recordByte bytes 0 == 0) && (recordByte bytes 1 == 0) &&
  (recordByte bytes 2 == 0) && (recordByte bytes 3 == 0) &&
  (recordByte bytes 4 == 0) && (recordByte bytes 5 == 0) &&
  (recordByte bytes 6 == 0) && (recordByte bytes 7 == 0) &&
  (recordByte bytes 8 == 0) && (recordByte bytes 9 == 0) &&
  (recordByte bytes 10 == 0) && (recordByte bytes 11 == 0) &&
  (recordByte bytes 12 == 0) && (recordByte bytes 13 == 0) &&
  (recordByte bytes 14 == 0) && (recordByte bytes 15 == 0)

/-- Little-endian unsigned 16-bit bit pattern. -/
def decodeU16LE (lo hi : UInt8) : Nat :=
  lo.toNat + 256 * hi.toNat

/-- Little-endian unsigned 32-bit bit pattern. -/
def decodeU32LE (b0 b1 b2 b3 : UInt8) : Nat :=
  b0.toNat + 256 * b1.toNat + 65536 * b2.toNat + 16777216 * b3.toNat

/-- Little-endian signed `i16` from two bytes. -/
def decodeI16LE (lo hi : UInt8) : Int16 :=
  Int16.ofBitVec (BitVec.ofNat 16 (decodeU16LE lo hi))

/-- Little-endian signed `i32` from four bytes. -/
def decodeI32LE (b0 b1 b2 b3 : UInt8) : Int32 :=
  Int32.ofBitVec (BitVec.ofNat 32 (decodeU32LE b0 b1 b2 b3))

theorem decodeU16LE_lt (lo hi : UInt8) : decodeU16LE lo hi < 2 ^ 16 := by
  unfold decodeU16LE
  have hlo := UInt8.toNat_lt lo
  have hhi := UInt8.toNat_lt hi
  omega

theorem decodeU32LE_lt (b0 b1 b2 b3 : UInt8) :
    decodeU32LE b0 b1 b2 b3 < 2 ^ 32 := by
  unfold decodeU32LE
  have h0 := UInt8.toNat_lt b0
  have h1 := UInt8.toNat_lt b1
  have h2 := UInt8.toNat_lt b2
  have h3 := UInt8.toNat_lt b3
  omega

theorem decodeI16LE_toInt (lo hi : UInt8) :
    (decodeI16LE lo hi).toInt =
      if decodeU16LE lo hi < 2 ^ 15 then (decodeU16LE lo hi : Int)
      else (decodeU16LE lo hi : Int) - 2 ^ 16 := by
  unfold decodeI16LE
  rw [Int16.toInt_ofBitVec]
  have hlt := decodeU16LE_lt lo hi
  have hmod : (BitVec.ofNat 16 (decodeU16LE lo hi)).toNat = decodeU16LE lo hi := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt hlt]
  have hred : (BitVec.ofNat 16 (decodeU16LE lo hi)).toInt =
      if 2 * (BitVec.ofNat 16 (decodeU16LE lo hi)).toNat < 2 ^ 16
      then ((BitVec.ofNat 16 (decodeU16LE lo hi)).toNat : Int)
      else ((BitVec.ofNat 16 (decodeU16LE lo hi)).toNat : Int) - 2 ^ 16 := rfl
  rw [hred, hmod]
  by_cases h : decodeU16LE lo hi < 2 ^ 15
  · have h2 : 2 * decodeU16LE lo hi < 2 ^ 16 := by omega
    simp [h, h2]
  · have h2 : ¬ 2 * decodeU16LE lo hi < 2 ^ 16 := by omega
    simp [h, h2]

theorem decodeI32LE_toInt (b0 b1 b2 b3 : UInt8) :
    (decodeI32LE b0 b1 b2 b3).toInt =
      if decodeU32LE b0 b1 b2 b3 < 2 ^ 31 then (decodeU32LE b0 b1 b2 b3 : Int)
      else (decodeU32LE b0 b1 b2 b3 : Int) - 2 ^ 32 := by
  unfold decodeI32LE
  rw [Int32.toInt_ofBitVec]
  have hlt := decodeU32LE_lt b0 b1 b2 b3
  have hmod : (BitVec.ofNat 32 (decodeU32LE b0 b1 b2 b3)).toNat =
      decodeU32LE b0 b1 b2 b3 := by
    rw [BitVec.toNat_ofNat, Nat.mod_eq_of_lt hlt]
  have hred : (BitVec.ofNat 32 (decodeU32LE b0 b1 b2 b3)).toInt =
      if 2 * (BitVec.ofNat 32 (decodeU32LE b0 b1 b2 b3)).toNat < 2 ^ 32
      then ((BitVec.ofNat 32 (decodeU32LE b0 b1 b2 b3)).toNat : Int)
      else ((BitVec.ofNat 32 (decodeU32LE b0 b1 b2 b3)).toNat : Int) - 2 ^ 32 := rfl
  rw [hred, hmod]
  by_cases h : decodeU32LE b0 b1 b2 b3 < 2 ^ 31
  · have h2 : 2 * decodeU32LE b0 b1 b2 b3 < 2 ^ 32 := by omega
    simp [h, h2]
  · have h2 : ¬ 2 * decodeU32LE b0 b1 b2 b3 < 2 ^ 32 := by omega
    simp [h, h2]

/-- Decode one 16-byte little-endian input record. Short buffers, all-zero
"no event" records, and unknown kinds return `none`. -/
def decodeInputRecord (bytes : List UInt8) : Option InputEvent :=
  if bytes.length < RECORD_LEN then
    none
  else if allZeroRecord bytes then
    none
  else
    let kind := recordByte bytes 0
    if kind == KIND_KEY then
      some (.key (decodeI16LE (recordByte bytes 2) (recordByte bytes 3))
        (recordByte bytes 1))
    else if kind == KIND_POINTER_MOVE then
      some (.pointerMove
        (decodeI32LE (recordByte bytes 4) (recordByte bytes 5)
          (recordByte bytes 6) (recordByte bytes 7))
        (decodeI32LE (recordByte bytes 8) (recordByte bytes 9)
          (recordByte bytes 10) (recordByte bytes 11)))
    else if kind == KIND_POINTER_CLICK then
      some (.pointerClick
        (decodeI32LE (recordByte bytes 4) (recordByte bytes 5)
          (recordByte bytes 6) (recordByte bytes 7))
        (decodeI32LE (recordByte bytes 8) (recordByte bytes 9)
          (recordByte bytes 10) (recordByte bytes 11)))
    else if kind == KIND_POINTER_LEAVE then
      some .pointerLeave
    else
      none

theorem allZeroRecord_eq_false_of_byte0_ne_zero (bytes : List UInt8)
    (h : recordByte bytes 0 ≠ 0) : allZeroRecord bytes = false := by
  unfold allZeroRecord
  have hb : (recordByte bytes 0 == 0) = false := by
    simp [h]
  simp [hb]

theorem allZeroRecord_eq_true_iff (bytes : List UInt8) :
    allZeroRecord bytes = true ↔
      recordByte bytes 0 = 0 ∧ recordByte bytes 1 = 0 ∧
      recordByte bytes 2 = 0 ∧ recordByte bytes 3 = 0 ∧
      recordByte bytes 4 = 0 ∧ recordByte bytes 5 = 0 ∧
      recordByte bytes 6 = 0 ∧ recordByte bytes 7 = 0 ∧
      recordByte bytes 8 = 0 ∧ recordByte bytes 9 = 0 ∧
      recordByte bytes 10 = 0 ∧ recordByte bytes 11 = 0 ∧
      recordByte bytes 12 = 0 ∧ recordByte bytes 13 = 0 ∧
      recordByte bytes 14 = 0 ∧ recordByte bytes 15 = 0 := by
  simp [allZeroRecord, and_assoc]

theorem decodeInputRecord_short (bytes : List UInt8)
    (h : bytes.length < RECORD_LEN) : decodeInputRecord bytes = none := by
  simp [decodeInputRecord, h]

theorem decodeInputRecord_allZero (bytes : List UInt8)
    (hlen : ¬ bytes.length < RECORD_LEN) (hz : allZeroRecord bytes = true) :
    decodeInputRecord bytes = none := by
  simp [decodeInputRecord, hlen, hz]

theorem decodeInputRecord_key (bytes : List UInt8)
    (hlen : ¬ bytes.length < RECORD_LEN)
    (hk : recordByte bytes 0 = KIND_KEY) :
    decodeInputRecord bytes =
      some (.key (decodeI16LE (recordByte bytes 2) (recordByte bytes 3))
        (recordByte bytes 1)) := by
  have hnz : allZeroRecord bytes = false := by
    apply allZeroRecord_eq_false_of_byte0_ne_zero
    rw [hk]
    decide
  simp [decodeInputRecord, hlen, hnz, hk]

theorem decodeInputRecord_pointerMove (bytes : List UInt8)
    (hlen : ¬ bytes.length < RECORD_LEN)
    (hk : recordByte bytes 0 = KIND_POINTER_MOVE) :
    decodeInputRecord bytes =
      some (.pointerMove
        (decodeI32LE (recordByte bytes 4) (recordByte bytes 5)
          (recordByte bytes 6) (recordByte bytes 7))
        (decodeI32LE (recordByte bytes 8) (recordByte bytes 9)
          (recordByte bytes 10) (recordByte bytes 11))) := by
  have hnz : allZeroRecord bytes = false := by
    apply allZeroRecord_eq_false_of_byte0_ne_zero
    rw [hk]
    decide
  have h21 : (KIND_POINTER_MOVE == KIND_KEY) = false := by decide
  simp [decodeInputRecord, hlen, hnz, hk, h21]

theorem decodeInputRecord_pointerClick (bytes : List UInt8)
    (hlen : ¬ bytes.length < RECORD_LEN)
    (hk : recordByte bytes 0 = KIND_POINTER_CLICK) :
    decodeInputRecord bytes =
      some (.pointerClick
        (decodeI32LE (recordByte bytes 4) (recordByte bytes 5)
          (recordByte bytes 6) (recordByte bytes 7))
        (decodeI32LE (recordByte bytes 8) (recordByte bytes 9)
          (recordByte bytes 10) (recordByte bytes 11))) := by
  have hnz : allZeroRecord bytes = false := by
    apply allZeroRecord_eq_false_of_byte0_ne_zero
    rw [hk]
    decide
  have h31 : (KIND_POINTER_CLICK == KIND_KEY) = false := by decide
  have h32 : (KIND_POINTER_CLICK == KIND_POINTER_MOVE) = false := by decide
  simp [decodeInputRecord, hlen, hnz, hk, h31, h32]

theorem decodeInputRecord_pointerLeave (bytes : List UInt8)
    (hlen : ¬ bytes.length < RECORD_LEN)
    (hk : recordByte bytes 0 = KIND_POINTER_LEAVE) :
    decodeInputRecord bytes = some .pointerLeave := by
  have hnz : allZeroRecord bytes = false := by
    apply allZeroRecord_eq_false_of_byte0_ne_zero
    rw [hk]
    decide
  have h41 : (KIND_POINTER_LEAVE == KIND_KEY) = false := by decide
  have h42 : (KIND_POINTER_LEAVE == KIND_POINTER_MOVE) = false := by decide
  have h43 : (KIND_POINTER_LEAVE == KIND_POINTER_CLICK) = false := by decide
  simp [decodeInputRecord, hlen, hnz, hk, h41, h42, h43]

theorem decodeInputRecord_unknownKind (bytes : List UInt8)
    (hlen : ¬ bytes.length < RECORD_LEN)
    (hnz : allZeroRecord bytes = false)
    (hk0 : recordByte bytes 0 ≠ KIND_KEY)
    (hk2 : recordByte bytes 0 ≠ KIND_POINTER_MOVE)
    (hk3 : recordByte bytes 0 ≠ KIND_POINTER_CLICK)
    (hk4 : recordByte bytes 0 ≠ KIND_POINTER_LEAVE) :
    decodeInputRecord bytes = none := by
  unfold decodeInputRecord
  simp only [hlen, ite_false]
  simp only [hnz]
  have h0 : (recordByte bytes 0 == KIND_KEY) = false := by simp [hk0]
  have h2 : (recordByte bytes 0 == KIND_POINTER_MOVE) = false := by simp [hk2]
  have h3 : (recordByte bytes 0 == KIND_POINTER_CLICK) = false := by simp [hk3]
  have h4 : (recordByte bytes 0 == KIND_POINTER_LEAVE) = false := by simp [hk4]
  simp only [h0, h2, h3, h4, Bool.false_eq_true, ite_false]

theorem decodeInputRecord_byte0_zero (bytes : List UInt8) :
    recordByte bytes 0 = 0 → decodeInputRecord bytes = none := by
  intro hk
  by_cases hlen : bytes.length < RECORD_LEN
  · exact decodeInputRecord_short bytes hlen
  · by_cases hz : allZeroRecord bytes = true
    · exact decodeInputRecord_allZero bytes hlen hz
    · have hnz : allZeroRecord bytes = false := by
        cases h : allZeroRecord bytes <;> simp_all
      exact decodeInputRecord_unknownKind bytes hlen hnz
        (by rw [hk]; decide) (by rw [hk]; decide)
        (by rw [hk]; decide) (by rw [hk]; decide)

/-- Exact `none` characterization for `decodeInputRecord`. -/
theorem decodeInputRecord_none_iff (bytes : List UInt8) :
    decodeInputRecord bytes = none ↔
      bytes.length < RECORD_LEN ∨
      allZeroRecord bytes = true ∨
      (¬ bytes.length < RECORD_LEN ∧ allZeroRecord bytes = false ∧
        recordByte bytes 0 ≠ KIND_KEY ∧
        recordByte bytes 0 ≠ KIND_POINTER_MOVE ∧
        recordByte bytes 0 ≠ KIND_POINTER_CLICK ∧
        recordByte bytes 0 ≠ KIND_POINTER_LEAVE) := by
  by_cases hlen : bytes.length < RECORD_LEN
  · simp [hlen, decodeInputRecord_short bytes hlen]
  · by_cases hz : allZeroRecord bytes = true
    · simp [hlen, hz, decodeInputRecord_allZero bytes hlen hz]
    · have hnz : allZeroRecord bytes = false := by
        cases h : allZeroRecord bytes <;> simp_all
      by_cases h1 : recordByte bytes 0 = KIND_KEY
      · have hdec := decodeInputRecord_key bytes hlen h1
        simp [hlen, hz, h1, hdec]
      · by_cases h2 : recordByte bytes 0 = KIND_POINTER_MOVE
        · have hdec := decodeInputRecord_pointerMove bytes hlen h2
          simp [hlen, hz, h2, hdec]
        · by_cases h3 : recordByte bytes 0 = KIND_POINTER_CLICK
          · have hdec := decodeInputRecord_pointerClick bytes hlen h3
            simp [hlen, hz, h3, hdec]
          · by_cases h4 : recordByte bytes 0 = KIND_POINTER_LEAVE
            · have hdec := decodeInputRecord_pointerLeave bytes hlen h4
              simp [hlen, hz, h4, hdec]
            · have hdec := decodeInputRecord_unknownKind bytes hlen hnz h1 h2 h3 h4
              simp [hlen, hz, h1, h2, h3, h4, hdec]

/-- Changing only reserved bytes `12..15` (or any bytes after byte 11) does not
change decoding for lists of the same length category. -/
theorem decodeInputRecord_reserved_irrelevant (a b : List UInt8)
    (hlen : (a.length < RECORD_LEN) = (b.length < RECORD_LEN))
    (hbytes : ∀ i, i < 12 → recordByte a i = recordByte b i) :
    decodeInputRecord a = decodeInputRecord b := by
  have hall0 : recordByte a 0 = recordByte b 0 := hbytes 0 (by decide)
  have hlenlt : a.length < RECORD_LEN ↔ b.length < RECORD_LEN := by
    constructor
    · intro h
      rw [← hlen]
      exact h
    · intro h
      rw [hlen]
      exact h
  by_cases hshort : a.length < RECORD_LEN
  · have hshortb : b.length < RECORD_LEN := hlenlt.1 hshort
    rw [decodeInputRecord_short a hshort, decodeInputRecord_short b hshortb]
  · have hshortb : ¬ b.length < RECORD_LEN := fun h => hshort (hlenlt.2 h)
    by_cases hk0 : recordByte a 0 = 0
    · have hk0b : recordByte b 0 = 0 := by rw [← hall0, hk0]
      rw [decodeInputRecord_byte0_zero a hk0, decodeInputRecord_byte0_zero b hk0b]
    · have hnza : allZeroRecord a = false :=
        allZeroRecord_eq_false_of_byte0_ne_zero a hk0
      have hnzb : allZeroRecord b = false := by
        apply allZeroRecord_eq_false_of_byte0_ne_zero b
        rw [← hall0]; exact hk0
      -- Both records are nonzero and decode exactly by their shared first
      -- twelve bytes; reserved bytes are never read by those branches.
      by_cases h1 : recordByte a 0 = KIND_KEY
      · have h1b : recordByte b 0 = KIND_KEY := by rw [← hall0, h1]
        rw [decodeInputRecord_key a hshort h1, decodeInputRecord_key b hshortb h1b]
        congr 2
        · rw [hbytes 2 (by decide), hbytes 3 (by decide)]
        · rw [hbytes 1 (by decide)]
      · by_cases h2 : recordByte a 0 = KIND_POINTER_MOVE
        · have h2b : recordByte b 0 = KIND_POINTER_MOVE := by rw [← hall0, h2]
          rw [decodeInputRecord_pointerMove a hshort h2,
            decodeInputRecord_pointerMove b hshortb h2b]
          congr 2 <;>
            simp only [hbytes 4 (by decide), hbytes 5 (by decide),
              hbytes 6 (by decide), hbytes 7 (by decide),
              hbytes 8 (by decide), hbytes 9 (by decide),
              hbytes 10 (by decide), hbytes 11 (by decide)]
        · by_cases h3 : recordByte a 0 = KIND_POINTER_CLICK
          · have h3b : recordByte b 0 = KIND_POINTER_CLICK := by rw [← hall0, h3]
            rw [decodeInputRecord_pointerClick a hshort h3,
              decodeInputRecord_pointerClick b hshortb h3b]
            congr 2 <;>
              simp only [hbytes 4 (by decide), hbytes 5 (by decide),
                hbytes 6 (by decide), hbytes 7 (by decide),
                hbytes 8 (by decide), hbytes 9 (by decide),
                hbytes 10 (by decide), hbytes 11 (by decide)]
          · by_cases h4 : recordByte a 0 = KIND_POINTER_LEAVE
            · have h4b : recordByte b 0 = KIND_POINTER_LEAVE := by rw [← hall0, h4]
              rw [decodeInputRecord_pointerLeave a hshort h4,
                decodeInputRecord_pointerLeave b hshortb h4b]
            · have h1b : recordByte b 0 ≠ KIND_KEY := by rw [← hall0]; exact h1
              have h2b : recordByte b 0 ≠ KIND_POINTER_MOVE := by rw [← hall0]; exact h2
              have h3b : recordByte b 0 ≠ KIND_POINTER_CLICK := by rw [← hall0]; exact h3
              have h4b : recordByte b 0 ≠ KIND_POINTER_LEAVE := by rw [← hall0]; exact h4
              rw [decodeInputRecord_unknownKind a hshort hnza h1 h2 h3 h4,
                decodeInputRecord_unknownKind b hshortb hnzb h1b h2b h3b h4b]

/-- Sink interface mirroring `InputSink`: methods thread sink state and return
whether the framebuffer changed. -/
class InputSink (S : Type) where
  keyMods : S → Int32 → Int32 → S × Bool
  pointerMove : S → Int32 → Int32 → S × Bool
  pointerClick : S → Int32 → Int32 → S × Bool
  pointerLeave : S → S × Bool

/-- `i16 as i32` sign extension used for key codes before sink dispatch. -/
def int16AsInt32 (x : Int16) : Int32 :=
  Int32.ofInt x.toInt

/-- `u8 as i32` zero extension used for modifier masks before sink dispatch. -/
def uint8AsInt32 (x : UInt8) : Int32 :=
  Int32.ofInt (Int.ofNat x.toNat)

theorem int16_toInt_lower (x : Int16) : -(2 ^ 15 : Int) ≤ x.toInt := by
  rw [← Int16.toInt_toBitVec]
  simpa using BitVec.le_toInt x.toBitVec

theorem int16AsInt32_toInt (x : Int16) :
    (int16AsInt32 x).toInt = x.toInt := by
  unfold int16AsInt32
  rw [Int32.toInt_ofInt]
  have hs : Int32.size = 2 ^ 32 := by decide
  rw [hs]
  apply Int.bmod_eq_of_le
  · have h := int16_toInt_lower x
    omega
  · have h := Int16.toInt_lt x
    omega

theorem uint8AsInt32_toInt (x : UInt8) :
    (uint8AsInt32 x).toInt = (x.toNat : Int) := by
  unfold uint8AsInt32
  rw [Int32.toInt_ofInt]
  have hs : Int32.size = 2 ^ 32 := by decide
  rw [hs]
  apply Int.bmod_eq_of_le
  · have h0 : 0 ≤ Int.ofNat x.toNat := Int.natCast_nonneg x.toNat
    have hL : -(↑(2 ^ 32) / 2 : Int) ≤ 0 := by decide
    exact Int.le_trans hL h0
  · have hpow : ((2 ^ 32 : Nat) : Int) = 4294967296 := by decide
    rw [hpow]
    have hx := UInt8.toNat_lt x
    have hx' : x.toNat < 2147483648 := by omega
    change Int.ofNat x.toNat < 2147483648
    exact Int.ofNat_lt.mpr hx'

/-- Dispatch one decoded event to the matching sink method, returning the
updated sink and its boolean result. -/
def dispatchInput {S : Type} [InputSink S] (event : InputEvent) (sink : S) :
    S × Bool :=
  match event with
  | .key code mods => InputSink.keyMods sink (int16AsInt32 code) (uint8AsInt32 mods)
  | .pointerMove x y => InputSink.pointerMove sink x y
  | .pointerClick x y => InputSink.pointerClick sink x y
  | .pointerLeave => InputSink.pointerLeave sink

theorem dispatchInput_key {S : Type} [InputSink S] (sink : S) (code : Int16)
    (mods : UInt8) :
    dispatchInput (.key code mods) sink =
      InputSink.keyMods sink (int16AsInt32 code) (uint8AsInt32 mods) := rfl

theorem dispatchInput_pointerMove {S : Type} [InputSink S] (sink : S)
    (x y : Int32) :
    dispatchInput (.pointerMove x y) sink =
      InputSink.pointerMove sink x y := rfl

theorem dispatchInput_pointerClick {S : Type} [InputSink S] (sink : S)
    (x y : Int32) :
    dispatchInput (.pointerClick x y) sink =
      InputSink.pointerClick sink x y := rfl

theorem dispatchInput_pointerLeave {S : Type} [InputSink S] (sink : S) :
    dispatchInput .pointerLeave sink = InputSink.pointerLeave sink := rfl

/-- `dispatchInput` returns the boolean result of the sink method selected by
the event constructor. -/
theorem dispatchInput_result_matches_sink {S : Type} [InputSink S]
    (event : InputEvent) (sink : S) :
    (dispatchInput event sink).2 =
      match event with
      | .key code mods =>
          (InputSink.keyMods sink (int16AsInt32 code) (uint8AsInt32 mods)).2
      | .pointerMove x y => (InputSink.pointerMove sink x y).2
      | .pointerClick x y => (InputSink.pointerClick sink x y).2
      | .pointerLeave => (InputSink.pointerLeave sink).2 := by
  cases event <;> rfl

/-- Framebuffer-change contract: `true` exactly for result codes `1, 2, 3, 5`. -/
def resultChanged (rc : Int32) : Bool :=
  rc == 1 || rc == 2 || rc == 3 || rc == 5

theorem int32_eq_of_toInt_eq {a b : Int32} (h : a.toInt = b.toInt) : a = b := by
  rw [← Int32.toInt_inj]
  exact h

theorem resultChanged_true_iff (rc : Int32) :
    resultChanged rc = true ↔
      rc.toInt = 1 ∨ rc.toInt = 2 ∨ rc.toInt = 3 ∨ rc.toInt = 5 := by
  unfold resultChanged
  simp only [Bool.or_eq_true, beq_iff_eq]
  constructor
  · intro h
    rcases h with ((h1 | h2) | h3) | h5
    · exact Or.inl (by rw [h1]; decide)
    · exact Or.inr (Or.inl (by rw [h2]; decide))
    · exact Or.inr (Or.inr (Or.inl (by rw [h3]; decide)))
    · exact Or.inr (Or.inr (Or.inr (by rw [h5]; decide)))
  · intro h
    rcases h with h1 | h2 | h3 | h5
    · left; left; left
      apply int32_eq_of_toInt_eq
      simpa using h1
    · left; left; right
      apply int32_eq_of_toInt_eq
      simpa using h2
    · left; right
      apply int32_eq_of_toInt_eq
      simpa using h3
    · right
      apply int32_eq_of_toInt_eq
      simpa using h5

theorem resultChanged_false_iff (rc : Int32) :
    resultChanged rc = false ↔
      rc.toInt ≠ 1 ∧ rc.toInt ≠ 2 ∧ rc.toInt ≠ 3 ∧ rc.toInt ≠ 5 := by
  have h := resultChanged_true_iff rc
  constructor
  · intro hfalse
    have hnot : ¬ (rc.toInt = 1 ∨ rc.toInt = 2 ∨ rc.toInt = 3 ∨ rc.toInt = 5) := by
      intro ht
      have htrue := h.mpr ht
      rw [htrue] at hfalse
      cases hfalse
    simp only [not_or] at hnot
    exact ⟨hnot.1, hnot.2.1, hnot.2.2.1, hnot.2.2.2⟩
  · intro hconj
    have hnot : resultChanged rc ≠ true := by
      intro htrue
      rcases h.mp htrue with h1 | h2 | h3 | h5
      · exact hconj.1 h1
      · exact hconj.2.1 h2
      · exact hconj.2.2.1 h3
      · exact hconj.2.2.2 h5
    cases hr : resultChanged rc with
    | false => rfl
    | true => exact False.elim (hnot hr)

/-! ## Concrete Rust protocol test vectors -/

/-- Host-side mock sink recording dispatched calls, mirroring `MockSink`. -/
structure MockSink where
  calls : List String
deriving DecidableEq, Repr

def MockSink.empty : MockSink := { calls := [] }

instance : InputSink MockSink where
  keyMods s code mods :=
    ({ calls := s.calls ++ [s!"key {code.toInt} mods {mods.toInt}"] }, true)
  pointerMove s x y :=
    ({ calls := s.calls ++ [s!"move {x.toInt} {y.toInt}"] }, false)
  pointerClick s x y :=
    ({ calls := s.calls ++ [s!"click {x.toInt} {y.toInt}"] }, true)
  pointerLeave s :=
    ({ calls := s.calls ++ ["leave"] }, false)

theorem test_decodes_key_with_mods_and_little_endian_code :
    let r : List UInt8 := [1, 5, 33, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    decodeInputRecord r = some (.key 33 5) ∧
      r[2]! = 33 ∧ r[3]! = 0 := by
  decide

theorem test_decodes_negative_key_code :
    decodeInputRecord [1, 0, 251, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] =
      some (.key (-5) 0) := by
  decide

theorem test_decodes_pointer_events :
    decodeInputRecord [2, 0, 0, 0, 123, 0, 0, 0, 211, 255, 255, 255, 0, 0, 0, 0] =
      some (.pointerMove 123 (-45)) ∧
    decodeInputRecord [3, 2, 0, 0, 31, 3, 0, 0, 87, 2, 0, 0, 0, 0, 0, 0] =
      some (.pointerClick 799 599) ∧
    decodeInputRecord [4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] =
      some .pointerLeave := by
  decide

theorem test_ignores_zero_short_and_unknown_records :
    decodeInputRecord (List.replicate 16 (0 : UInt8)) = none ∧
    decodeInputRecord ([] : List UInt8) = none ∧
    decodeInputRecord (List.replicate 15 (1 : UInt8)) = none ∧
    decodeInputRecord ([99, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) =
      none ∧
    decodeInputRecord ([0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] : List UInt8) =
      none := by
  decide

theorem test_reserved_bytes_ignored :
    decodeInputRecord [2, 0, 0, 0, 123, 0, 0, 0, 211, 255, 255, 255, 222, 173, 190, 239] =
      some (.pointerMove 123 (-45)) ∧
    decodeInputRecord [4, 17, 42, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12] =
      some .pointerLeave := by
  decide

theorem test_signed_boundary_values :
    decodeI16LE 0 128 = -32768 ∧
    decodeI16LE 255 255 = -1 ∧
    decodeI32LE 0 0 0 128 = -2147483648 ∧
    decodeI32LE 255 255 255 255 = -1 := by
  decide

theorem test_dispatches_to_matching_sink_methods :
    let s0 := MockSink.empty
    let r1 := dispatchInput (.key 44 2) s0
    let r2 := dispatchInput (.pointerMove 10 20) r1.1
    let r3 := dispatchInput (.pointerClick 30 40) r2.1
    let r4 := dispatchInput .pointerLeave r3.1
    r1.2 = true ∧ r2.2 = false ∧ r3.2 = true ∧ r4.2 = false ∧
      r4.1.calls = ["key 44 mods 2", "move 10 20", "click 30 40", "leave"] := by
  decide

theorem test_changed_results_match_desktop_contract :
    resultChanged 0 = false ∧ resultChanged 1 = true ∧
      resultChanged 2 = true ∧ resultChanged 3 = true ∧
      resultChanged 4 = false ∧ resultChanged 5 = true := by
  decide


end Brix
