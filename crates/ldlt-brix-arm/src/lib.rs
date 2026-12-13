#![no_std]
#![forbid(unsafe_code)]
#![deny(missing_docs)]

//! Instruction-budget [`Appliance`] prototype for Lodolite Brix.
//!
//! Models an execution step as an explicit instruction/cycle budget with a
//! documented observation boundary (cycle count, program counter, and UART input digest),
//! without live host-share side effects. This prototype is not yet connected to
//! `ldlt-arm-core` CPU execution.

use ldlt_brix_core::{
    Appliance, CanonicalHasher, Capabilities, Event, Fault, InitConfig, StateDigest,
};

/// Default instruction/cycle budget per logical tick.
pub const DEFAULT_INSTRUCTION_BUDGET: u32 = 1024;

/// Ordered input actions accepted by [`ArmAppliance`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ArmAction {
    /// Updates the per-tick instruction/cycle budget (must be non-zero).
    SetInstructionBudget(u32),
    /// Executes an explicit cycle budget immediately (must be non-zero).
    RunCycles(u32),
    /// Feeds one byte into the guest UART observation boundary.
    SendInputByte(u8),
}

/// Observable events emitted by [`ArmAppliance`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ArmEvent {
    /// Per-tick instruction budget was updated.
    BudgetUpdated(u32),
    /// A cycle budget was executed, advancing the guest program counter.
    CyclesExecuted {
        /// Total cycles executed since initialization or reset.
        cycles: u64,
        /// Current guest program counter.
        pc: u32,
    },
    /// A UART input byte was accepted at the observation boundary.
    UartByteAccepted(u8),
}

/// Deterministic snapshot of [`ArmAppliance`] state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ArmSnapshot {
    /// Logical simulation tick.
    pub tick: u64,
    /// Per-tick instruction/cycle budget.
    pub instruction_budget: u32,
    /// Guest program counter.
    pub pc: u32,
    /// Total executed cycles.
    pub total_cycles: u64,
    /// Digest of UART input bytes observed at the boundary.
    pub uart_digest: u64,
}

/// Deterministic ARM instruction/cycle budget appliance.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArmAppliance {
    config: InitConfig,
    tick: u64,
    instruction_budget: u32,
    pc: u32,
    total_cycles: u64,
    uart_digest: u64,
}

impl ArmAppliance {
    fn initial_pc(seed: u64) -> u32 {
        (seed as u32) & !0x3
    }

    fn execute_cycles(&mut self, cycles: u32) {
        self.total_cycles = self.total_cycles.wrapping_add(u64::from(cycles));
        // Advance PC deterministically by 4-byte ARM instructions.
        self.pc = self.pc.wrapping_add(cycles.wrapping_mul(4));
    }
}

impl Appliance for ArmAppliance {
    type Action = ArmAction;
    type Event = ArmEvent;
    type Snapshot = ArmSnapshot;

    fn init(config: InitConfig) -> Result<Self, Fault> {
        config.validate()?;
        Ok(Self {
            config,
            tick: 0,
            instruction_budget: DEFAULT_INSTRUCTION_BUDGET,
            pc: Self::initial_pc(config.seed),
            total_cycles: 0,
            uart_digest: 0,
        })
    }

    fn capabilities(&self) -> Capabilities {
        Capabilities {
            presentation: false,
            snapshots: true,
            inspection: true,
        }
    }

    fn tick(&self) -> u64 {
        self.tick
    }

    fn step(&mut self, action: Self::Action) -> Result<Option<Self::Event>, Fault> {
        match action {
            ArmAction::SetInstructionBudget(budget) => {
                if budget == 0 {
                    return Err(Fault::MalformedInput);
                }
                self.instruction_budget = budget;
                Ok(Some(ArmEvent::BudgetUpdated(budget)))
            }
            ArmAction::RunCycles(cycles) => {
                if cycles == 0 {
                    return Err(Fault::MalformedInput);
                }
                self.execute_cycles(cycles);
                Ok(Some(ArmEvent::CyclesExecuted {
                    cycles: self.total_cycles,
                    pc: self.pc,
                }))
            }
            ArmAction::SendInputByte(byte) => {
                let mut hasher = CanonicalHasher::new();
                hasher.write_u64(self.uart_digest);
                hasher.write_u32(u32::from(byte));
                self.uart_digest = hasher.finish().0;
                Ok(Some(ArmEvent::UartByteAccepted(byte)))
            }
        }
    }

    fn advance_tick(&mut self) -> Result<Event<Self::Event>, Fault> {
        self.tick = self.tick.wrapping_add(1);
        self.execute_cycles(self.instruction_budget);
        Ok(Event::Custom(ArmEvent::CyclesExecuted {
            cycles: self.total_cycles,
            pc: self.pc,
        }))
    }

    fn reset(&mut self) -> Result<(), Fault> {
        self.tick = 0;
        self.instruction_budget = DEFAULT_INSTRUCTION_BUDGET;
        self.pc = Self::initial_pc(self.config.seed);
        self.total_cycles = 0;
        self.uart_digest = 0;
        Ok(())
    }

    fn state_digest(&self) -> StateDigest {
        let mut hasher = CanonicalHasher::new();
        hasher.write_u64(self.config.seed);
        hasher.write_u32(self.config.tick_hz);
        hasher.write_u64(self.tick);
        hasher.write_u32(self.instruction_budget);
        hasher.write_u32(self.pc);
        hasher.write_u64(self.total_cycles);
        hasher.write_u64(self.uart_digest);
        hasher.finish()
    }

    fn snapshot(&self) -> Result<Self::Snapshot, Fault> {
        Ok(ArmSnapshot {
            tick: self.tick,
            instruction_budget: self.instruction_budget,
            pc: self.pc,
            total_cycles: self.total_cycles,
            uart_digest: self.uart_digest,
        })
    }

    fn restore(&mut self, snapshot: Self::Snapshot) -> Result<(), Fault> {
        if snapshot.instruction_budget == 0 {
            return Err(Fault::MalformedInput);
        }
        self.tick = snapshot.tick;
        self.instruction_budget = snapshot.instruction_budget;
        self.pc = snapshot.pc;
        self.total_cycles = snapshot.total_cycles;
        self.uart_digest = snapshot.uart_digest;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deterministic_instruction_budget_stepping() {
        let cfg = InitConfig::new(0x1000, 60);
        let mut a = ArmAppliance::init(cfg).unwrap();
        let mut b = ArmAppliance::init(cfg).unwrap();

        a.step(ArmAction::SetInstructionBudget(256)).unwrap();
        b.step(ArmAction::SetInstructionBudget(256)).unwrap();

        a.step(ArmAction::SendInputByte(b'A')).unwrap();
        b.step(ArmAction::SendInputByte(b'A')).unwrap();

        let ev_a = a.advance_tick().unwrap();
        let ev_b = b.advance_tick().unwrap();
        assert_eq!(ev_a, ev_b);
        assert_eq!(a.state_digest(), b.state_digest());
        assert_eq!(a.tick(), 1);
    }

    #[test]
    fn invalid_budget_does_not_mutate_state() {
        let mut arm = ArmAppliance::init(InitConfig::new(0x2000, 60)).unwrap();
        let before = arm.state_digest();
        assert_eq!(
            arm.step(ArmAction::SetInstructionBudget(0)),
            Err(Fault::MalformedInput)
        );
        assert_eq!(
            arm.step(ArmAction::RunCycles(0)),
            Err(Fault::MalformedInput)
        );
        assert_eq!(arm.state_digest(), before);
    }

    #[test]
    fn reset_and_snapshot_restore() {
        let mut arm = ArmAppliance::init(InitConfig::new(0x4000, 60)).unwrap();
        let initial = arm.state_digest();

        arm.step(ArmAction::RunCycles(128)).unwrap();
        arm.advance_tick().unwrap();
        let checkpoint = arm.snapshot().unwrap();
        let checkpoint_digest = arm.state_digest();
        assert_ne!(checkpoint_digest, initial);

        arm.reset().unwrap();
        assert_eq!(arm.state_digest(), initial);
        assert_eq!(arm.tick(), 0);

        arm.restore(checkpoint).unwrap();
        assert_eq!(arm.state_digest(), checkpoint_digest);
    }
}
