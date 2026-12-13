#![no_std]
#![forbid(unsafe_code)]
#![deny(missing_docs)]

//! Minimum `#![no_std]` contract for deterministic Lodolite Brix computational appliances.
//!
//! This crate defines lifecycle, explicit ordered actions, logical tick advancement,
//! observable events, typed faults, optional capabilities, and canonical state digests
//! without any target-specific bindings or heap allocation.

/// Semantic version of the `ldlt-brix-core` contract `(major, minor, patch)`.
pub const CONTRACT_VERSION: (u16, u16, u16) = (0, 1, 0);

/// Explicit initialization configuration for a deterministic appliance.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct InitConfig {
    /// Explicit deterministic seed supplied by the host.
    pub seed: u64,
    /// Logical simulation tick rate in Hz (must be non-zero).
    pub tick_hz: u32,
    /// Expected contract version `(major, minor, patch)`.
    pub contract_version: (u16, u16, u16),
}

impl InitConfig {
    /// Creates a new [`InitConfig`] targeting [`CONTRACT_VERSION`].
    pub const fn new(seed: u64, tick_hz: u32) -> Self {
        Self {
            seed,
            tick_hz,
            contract_version: CONTRACT_VERSION,
        }
    }

    /// Validates that `contract_version` matches [`CONTRACT_VERSION`] and `tick_hz > 0`.
    pub const fn validate(&self) -> Result<(), Fault> {
        if self.contract_version.0 != CONTRACT_VERSION.0
            || self.contract_version.1 != CONTRACT_VERSION.1
            || self.contract_version.2 != CONTRACT_VERSION.2
        {
            return Err(Fault::IncompatibleVersion {
                expected: CONTRACT_VERSION,
                found: self.contract_version,
            });
        }
        if self.tick_hz == 0 {
            return Err(Fault::MalformedInput);
        }
        Ok(())
    }
}

/// Optional capabilities declared by an appliance.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Capabilities {
    /// Whether the appliance supports presentation/rendering.
    pub presentation: bool,
    /// Whether the appliance supports deterministic snapshot/restore.
    pub snapshots: bool,
    /// Whether the appliance supports state inspection.
    pub inspection: bool,
}

impl Capabilities {
    /// No optional capabilities enabled.
    pub const fn none() -> Self {
        Self {
            presentation: false,
            snapshots: false,
            inspection: false,
        }
    }

    /// All optional capabilities enabled.
    pub const fn all() -> Self {
        Self {
            presentation: true,
            snapshots: true,
            inspection: true,
        }
    }
}

/// Typed faults distinguishing unsupported operations, malformed inputs, and version mismatches.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fault {
    /// The requested optional capability or operation is not supported.
    UnsupportedOperation,
    /// An input action or configuration parameter is invalid.
    MalformedInput,
    /// The caller's contract version is incompatible with this appliance.
    IncompatibleVersion {
        /// Expected `(major, minor, patch)` version.
        expected: (u16, u16, u16),
        /// Found `(major, minor, patch)` version.
        found: (u16, u16, u16),
    },
    /// The appliance is in an invalid state for the requested operation.
    InvalidState,
}

/// Observable lifecycle and appliance-specific events.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Event<E> {
    /// Appliance was initialized.
    Initialized,
    /// Logical simulation tick advanced.
    Ticked {
        /// New logical tick counter.
        tick: u64,
    },
    /// Appliance was reset to its initial state.
    Reset,
    /// Appliance-specific event.
    Custom(E),
}

/// Canonical 64-bit digest of an appliance's serialized state.
///
/// Computed over explicit canonical byte order with semantic version tags,
/// never over raw Rust struct memory.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StateDigest(pub u64);

/// Deterministic FNV-1a 64-bit hasher for canonical state serialization.
#[derive(Debug, Clone, Copy)]
pub struct CanonicalHasher {
    state: u64,
}

impl CanonicalHasher {
    const OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
    const PRIME: u64 = 0x0100_0000_01b3;

    /// Creates a new [`CanonicalHasher`] seeded with [`CONTRACT_VERSION`].
    pub const fn new() -> Self {
        let mut h = Self {
            state: Self::OFFSET_BASIS,
        };
        h = h.with_u16(CONTRACT_VERSION.0);
        h = h.with_u16(CONTRACT_VERSION.1);
        h = h.with_u16(CONTRACT_VERSION.2);
        h
    }

    const fn with_u16(mut self, v: u16) -> Self {
        let bytes = v.to_le_bytes();
        self.write_byte(bytes[0]);
        self.write_byte(bytes[1]);
        self
    }

    const fn write_byte(&mut self, b: u8) {
        self.state ^= b as u64;
        self.state = self.state.wrapping_mul(Self::PRIME);
    }

    /// Feeds a byte slice into the canonical digest.
    pub fn write_bytes(&mut self, bytes: &[u8]) {
        for &b in bytes {
            self.write_byte(b);
        }
    }

    /// Feeds a `u32` in canonical little-endian byte order.
    pub fn write_u32(&mut self, v: u32) {
        self.write_bytes(&v.to_le_bytes());
    }

    /// Feeds a `u64` in canonical little-endian byte order.
    pub fn write_u64(&mut self, v: u64) {
        self.write_bytes(&v.to_le_bytes());
    }

    /// Feeds an `i64` in canonical little-endian byte order.
    pub fn write_i64(&mut self, v: i64) {
        self.write_bytes(&v.to_le_bytes());
    }

    /// Finalizes and returns the [`StateDigest`].
    pub const fn finish(self) -> StateDigest {
        StateDigest(self.state)
    }
}

impl Default for CanonicalHasher {
    fn default() -> Self {
        Self::new()
    }
}

/// Minimum common contract for a deterministic Lodolite Brix appliance.
pub trait Appliance {
    /// Ordered input action type.
    type Action;
    /// Appliance-specific observable event type.
    type Event;
    /// Optional snapshot payload type.
    type Snapshot;

    /// Initializes a new appliance instance from `config`.
    fn init(config: InitConfig) -> Result<Self, Fault>
    where
        Self: Sized;

    /// Returns the optional capabilities supported by this appliance.
    fn capabilities(&self) -> Capabilities;

    /// Returns the current logical simulation tick.
    fn tick(&self) -> u64;

    /// Applies one ordered action.
    ///
    /// A failed step (`Err(Fault)`) must not mutate observable state.
    fn step(&mut self, action: Self::Action) -> Result<Option<Self::Event>, Fault>;

    /// Advances the logical simulation by one tick.
    fn advance_tick(&mut self) -> Result<Event<Self::Event>, Fault>;

    /// Resets the appliance to its initial state.
    fn reset(&mut self) -> Result<(), Fault>;

    /// Computes the canonical [`StateDigest`] of the current state.
    fn state_digest(&self) -> StateDigest;

    /// Captures a deterministic snapshot if [`Capabilities::snapshots`] is `true`.
    fn snapshot(&self) -> Result<Self::Snapshot, Fault> {
        Err(Fault::UnsupportedOperation)
    }

    /// Restores a deterministic snapshot if [`Capabilities::snapshots`] is `true`.
    fn restore(&mut self, _snapshot: Self::Snapshot) -> Result<(), Fault> {
        Err(Fault::UnsupportedOperation)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    enum CounterAction {
        Add(i64),
        RejectZero,
    }

    #[derive(Debug, Clone, Copy, PartialEq, Eq)]
    enum CounterEvent {
        Added(i64),
    }

    struct CounterAppliance {
        config: InitConfig,
        tick: u64,
        value: i64,
    }

    impl Appliance for CounterAppliance {
        type Action = CounterAction;
        type Event = CounterEvent;
        type Snapshot = (u64, i64);

        fn init(config: InitConfig) -> Result<Self, Fault> {
            config.validate()?;
            Ok(Self {
                config,
                tick: 0,
                value: config.seed as i64,
            })
        }

        fn capabilities(&self) -> Capabilities {
            Capabilities::none()
        }

        fn tick(&self) -> u64 {
            self.tick
        }

        fn step(&mut self, action: Self::Action) -> Result<Option<Self::Event>, Fault> {
            match action {
                CounterAction::Add(delta) => {
                    self.value = self.value.checked_add(delta).ok_or(Fault::MalformedInput)?;
                    Ok(Some(CounterEvent::Added(self.value)))
                }
                CounterAction::RejectZero => Err(Fault::MalformedInput),
            }
        }

        fn advance_tick(&mut self) -> Result<Event<Self::Event>, Fault> {
            self.tick = self.tick.checked_add(1).ok_or(Fault::InvalidState)?;
            Ok(Event::Ticked { tick: self.tick })
        }

        fn reset(&mut self) -> Result<(), Fault> {
            self.tick = 0;
            self.value = self.config.seed as i64;
            Ok(())
        }

        fn state_digest(&self) -> StateDigest {
            let mut h = CanonicalHasher::new();
            h.write_u64(self.config.seed);
            h.write_u32(self.config.tick_hz);
            h.write_u64(self.tick);
            h.write_i64(self.value);
            h.finish()
        }
    }

    #[test]
    fn deterministic_step_and_digest() {
        let cfg = InitConfig::new(42, 60);
        let mut a = CounterAppliance::init(cfg).unwrap();
        let mut b = CounterAppliance::init(cfg).unwrap();

        assert_eq!(a.state_digest(), b.state_digest());

        assert_eq!(
            a.step(CounterAction::Add(10)),
            Ok(Some(CounterEvent::Added(52)))
        );
        assert_eq!(
            b.step(CounterAction::Add(10)),
            Ok(Some(CounterEvent::Added(52)))
        );
        assert_eq!(a.advance_tick(), Ok(Event::Ticked { tick: 1 }));
        assert_eq!(b.advance_tick(), Ok(Event::Ticked { tick: 1 }));

        assert_eq!(a.tick(), 1);
        assert_eq!(a.state_digest(), b.state_digest());
        assert_eq!(a.snapshot(), Err(Fault::UnsupportedOperation));
    }

    #[test]
    fn invalid_input_does_not_mutate_state() {
        let bad_ver = InitConfig {
            seed: 1,
            tick_hz: 60,
            contract_version: (99, 0, 0),
        };
        assert!(matches!(
            CounterAppliance::init(bad_ver),
            Err(Fault::IncompatibleVersion { .. })
        ));

        let bad_hz = InitConfig::new(1, 0);
        assert_eq!(
            CounterAppliance::init(bad_hz).err(),
            Some(Fault::MalformedInput)
        );

        let mut app = CounterAppliance::init(InitConfig::new(10, 60)).unwrap();
        let before_digest = app.state_digest();
        let before_tick = app.tick();

        assert_eq!(
            app.step(CounterAction::RejectZero),
            Err(Fault::MalformedInput)
        );
        assert_eq!(app.state_digest(), before_digest);
        assert_eq!(app.tick(), before_tick);
    }

    #[test]
    fn reset_restores_initial_state() {
        let mut app = CounterAppliance::init(InitConfig::new(7, 60)).unwrap();
        let initial_digest = app.state_digest();

        app.step(CounterAction::Add(5)).unwrap();
        app.advance_tick().unwrap();
        assert_ne!(app.state_digest(), initial_digest);
        assert_eq!(app.tick(), 1);

        app.reset().unwrap();
        assert_eq!(app.tick(), 0);
        assert_eq!(app.state_digest(), initial_digest);
    }
}
