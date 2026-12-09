/// --- The Kairo Project -------------------- Lib/sys/standin/clock.k --- ///
///
///   The monotonic clock of a target with no operating system: the
///   processor's own counter, scaled to nanoseconds. x86 reads the
///   time-stamp counter and takes its frequency from CPUID (leaf 15h, then
///   16h); aarch64 reads the virtual counter and its frequency register;
///   RISC-V reads the time CSR. Where the processor does not say how fast
///   its counter runs, the os layer measures it over 10 ms (the firmware's
///   Stall, also at ExitBootServices; PIT channel 2, the HPET, the ACPI PM
///   timer), or the target's code says so with `set_counter_hz` before the
///   first read. This is the one source of the rate: the os layer's
///   scheduler is handed it, never finds its own.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import os::arch::cpu as arch_cpu
import os::arch::thread as arch_thread
import os::arch::x86 as x86

// ticks per second; 0 until known
priv static counter_hz: u64 = 0

/// States how many ticks per second this target's counter makes. Needed
/// only where the processor does not report it.
pub fn set_counter_hz(hz: u64) {
    counter_hz = hz
    eval if arch_thread::PRESENT {
        arch_thread::set_counter_hz(hz)
    }
}

/// The counter's rate in Hz, found on first use; 0 when nothing says it
/// (no CPUID leaf, no timer to measure against, no `set_counter_hz`).
pub fn counter_rate() -> u64 {
    @unlikely
    if counter_hz == 0 {
        const hz = find_hz()
        if hz != 0 {
            set_counter_hz(hz)
        }
    }

    return counter_hz
}

priv fn ticks() -> u64 {
    eval if defined!(__x86_64__) || defined!(__i386__) {
        return arch_cpu::rdtsc()
    } else if defined!(__aarch64__) || defined!(__riscv) {
        return arch_cpu::counter()
    } else if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32) || defined!(__wasi__) {
        // a target with an OS reads the OS's clock and never comes here
        return 0
    } else {
        compile_error!("sys::time needs a counter: this architecture has no stand-in clock")
    }
}

@cold_path @no_inline
priv fn find_hz() -> u64 {
    eval if arch_thread::PRESENT {
        // the os layer's chain: what the processor reports (CPUID, CNTFRQ),
        // then the timers it can measure against
        return arch_thread::measure_hz()
    } else if defined!(__x86_64__) || defined!(__i386__) {
        // no scheduler here (a freestanding build): CPUID alone
        var r: [u32; 4]
        unsafe x86::cpuid(0, 0, unsafe &r[0])
        const top = r[0]
        if top >= 0x15 {
            // leaf 15h: the counter runs at crystal * ebx / eax
            unsafe x86::cpuid(0x15, 0, unsafe &r[0])
            if r[0] != 0 && r[1] != 0 && r[2] != 0 {
                return (r[2] as u64) * (r[1] as u64) / (r[0] as u64)
            }
        }

        if top >= 0x16 {
            // leaf 16h: the base frequency in MHz, which the counter follows
            unsafe x86::cpuid(0x16, 0, unsafe &r[0])
            if (r[0] & 0xFFFF) != 0 {
                return ((r[0] & 0xFFFF) as u64) * 1000000
            }
        }

        return 0
    } else if defined!(__aarch64__) {
        return arch_cpu::counter_hz()
    } else {
        // RISC-V never says
        return 0
    }
}

/// The counter's rate in Hz. A machine where nothing times the counter
/// stops here, with the reason.
pub fn require_rate() -> u64 {
    @unlikely
    if counter_rate() == 0 {
        crash!("sys::time: nothing on this machine times the counter (no CPUID leaf, firmware Stall, PIT, HPET or ACPI PM timer); call sys::standin::clock::set_counter_hz first")
    }

    return counter_hz
}

/// Nanoseconds on this target's counter since an arbitrary start. Never
/// goes backwards.
pub fn counter_ns() -> u64 {
    const hz = require_rate()
    const t  = ticks()
    // whole seconds and the rest apart: t * 1e9 overflows 64 bits within minutes
    return (t / hz) * 1000000000 + ((t % hz) * 1000000000) / hz
}

/// Returns once `counter_ns()` has reached `deadline`. A thread sleeps in
/// the os layer's scheduler once threads exist; before that, or with no
/// scheduler, the call spins: nothing else could use the processor.
pub fn wait_until(deadline: u64) {
    eval if arch_thread::PRESENT {
        if arch_thread::started() {
            loop {
                const now = counter_ns()
                if now >= deadline {
                    return
                }

                arch_thread::sleep_ns(deadline - now)
            }
        }
    }

    while counter_ns() < deadline { }
}
