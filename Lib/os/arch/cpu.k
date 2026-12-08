/// --- The Kairo Project -------------------------- Lib/os/arch/cpu.k --- ///
///
///   os::arch::cpu: the counters, CPUID and the hardware random sources, as
///   the processor gives them. Each function exists only on the
///   architectures that have the instruction. Nothing here checks that the
///   running CPU has a feature: the caller reads CPUID or the build's
///   baseline first.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "../include/arch.hh" as c

eval if defined!(__x86_64__) || defined!(__i386__) {
    /// The time-stamp counter.
    pub inline fn rdtsc() -> u64 {
        return c::os::arch::rdtsc()
    }

    /// CPUID leaf `leaf`, subleaf `sub`: eax, ebx, ecx and edx into the four
    /// words at `out`.
    pub inline fn cpuid(leaf: u32, sub: u32, out: unsafe *u32) unsafe {
        c::os::arch::cpuid(leaf, sub, out)
    }

    /// One RDRAND step into `out`. False: the source had nothing this time.
    /// Unsafe: the CPU must have RDRAND (CPUID leaf 1, ecx bit 30).
    pub inline fn rdrand(out: unsafe *u64) unsafe -> bool {
        return c::os::arch::rdrand(out)
    }

    /// One RDSEED step into `out`. False: the source had nothing this time.
    /// Unsafe: the CPU must have RDSEED (CPUID leaf 7, ebx bit 18).
    pub inline fn rdseed(out: unsafe *u64) unsafe -> bool {
        return c::os::arch::rdseed(out)
    }
} else if defined!(__aarch64__) {
    /// The virtual counter (CNTVCT_EL0).
    pub inline fn counter() -> u64 {
        return c::os::arch::counter()
    }

    /// The counter's frequency in Hz (CNTFRQ_EL0).
    pub inline fn counter_hz() -> u64 {
        return c::os::arch::counter_hz()
    }

    /// One RNDR read into `out`. False: the source had nothing this time.
    /// Unsafe: the CPU must have FEAT_RNG.
    pub inline fn rndr(out: unsafe *u64) unsafe -> bool {
        return c::os::arch::rndr(out)
    }
} else if defined!(__riscv) {
    /// The time CSR, in ticks of the platform's timebase.
    pub inline fn counter() -> u64 {
        return c::os::arch::counter()
    }
} else if defined!(__wasm__) {
    /// Grows linear memory by `pages` pages of 64 KiB. The page count before
    /// the call, or all ones when the memory cannot grow.
    pub inline fn memory_grow(pages: usize) -> usize {
        return c::os::arch::memory_grow(pages as u32) as usize
    }
}
