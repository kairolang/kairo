/// --- The Kairo Project -------------------- Lib/sys/standin/clock.k --- ///
///
///   The monotonic clock of a target with no operating system: the
///   processor's own counter, scaled to nanoseconds. x86 reads the
///   time-stamp counter and takes its frequency from CPUID (leaf 15h, then
///   16h); aarch64 reads the virtual counter and its frequency register;
///   RISC-V reads the time CSR, whose rate comes from the device tree (the
///   firmware's on UEFI, the loader's on QEMU's virt board), loongarch64 the
///   stable counter. Where nothing says how fast the counter runs, the os
///   layer measures it over 10 ms (the firmware's Stall, also at
///   ExitBootServices; PIT channel 2, the HPET, the ACPI PM timer), or the
///   target's code says so with `set_counter_hz` before the
///   first read. This is the one source of the rate: the os layer's
///   scheduler is handed it, never finds its own.
///
///   The wall clock is the machine's own clock read once, at the first use,
///   and the counter from then on: UEFI's GetTime, on a PC with no UEFI the
///   CMOS clock. A board with neither, or one whose clock is wrong, is told
///   the time with `set_wall_ns`.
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

eval if backend!(uefi, legacy16, legacy, freestanding) {
    import module::standin::calendar
    import module::standin::calendar::Civil
}

eval if backend!(uefi) {
    import module::cold
    import os::uefi::image as efi_image
    import os::uefi::uefibasetype as efi_base
}

eval if backend!(legacy16, legacy) {
    import os::legacy::cmos
}

// ticks per second; 0 until known
priv static counter_hz: u64 = 0

/// States how many ticks per second this target's counter makes. Needed
/// only where the processor does not report it. Called after the clocks were
/// read, it leaves the wall clock where it is; no other thread may read a
/// clock during the call
pub fn set_counter_hz(hz: u64) {
    const was = counter_hz
    put_hz(hz)
    eval if backend!(uefi, legacy16, legacy, freestanding) {
        if was != 0 && hz != 0 {
            const t = ticks()
            move_offset((ns_of(t, was) - ns_of(t, hz)) as i64, true)
        }
    }
}

priv fn put_hz(hz: u64) {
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
            put_hz(hz)
        }
    }

    return counter_hz
}

priv fn ticks() -> u64 {
    eval if defined!(__x86_64__) || defined!(__i386__) {
        return arch_cpu::rdtsc()
    } else if defined!(__aarch64__) || defined!(__riscv) || defined!(__loongarch64) {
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
    eval if arch_thread::MEASURES_HZ {
        // the os layer's chain: what the processor reports (CPUID, CNTFRQ),
        // then the timers it can measure against
        return arch_thread::measure_hz()
    } else if defined!(__aarch64__) {
        return arch_cpu::counter_hz()
    } else {
        // RISC-V's rate comes from the device tree, which the start code
        // hands the os layer; with no tree nothing says it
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
    return ns_of(ticks(), hz)
}

priv fn ns_of(t: u64, hz: u64) -> u64 {
    // Whole seconds and the rest apart: t * 1e9 overflows 64 bits within
    // minutes. Signed, as the calendar's divisions are: a 32-bit target then
    // links one 64-bit division. Right for any counter under 9.2 GHz
    const n = hz as i64
    const s = t as i64 / n
    return (s * 1000000000 + ((t as i64 - s * n) * 1000000000) / n) as u64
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

// --- the wall clock ---------------------------------------------------------

eval if backend!(uefi, legacy16, legacy, freestanding) {
    // 2026-12-27, the day this check was written. No right clock can show an
    // earlier date, so the check never refuses a right one, however old it
    // gets; a clock that lost its battery starts years before it
    priv eval OLDEST_RIGHT_NS: i64 = 1798329600000000000

    // The wall clock less the counter, in nanoseconds, or UNKNOWN. A change
    // goes to the slot not in use and then counts wall_turn up, whose low bit
    // names the slot in use: a reader takes no lock and never sees half a
    // value, so an interrupt handler may read. 64 bits are two words on a
    // 32-bit target. 0 turns: the machine's clock was not asked
    priv static wall_slots: [i64; 2]
    priv static wall_turn:  u32      = 0
    // held for a change only, never across a call that waits
    priv static wall_lock: u32 = 0
    // the date is not known, a value no offset has
    priv eval UNKNOWN: i64 = -9223372036854775808

    // The zone the clock itself states, or NO_ZONE: it keeps local time, and
    // the offset has stated_zone, which the program said, taken off
    priv static clock_zone:  i32 = NO_ZONE
    priv eval   NO_ZONE:     i32 = 0x7FFFFFFF
    priv static stated_zone: i32 = 0
    // the program stated the time, in UTC
    priv static stated: bool = false

    /// States the time: `ns` nanoseconds since 1970-01-01 UTC, now. Needed
    /// where the board has no clock sys reads, or has a wrong one
    pub fn set_wall_ns(ns: i64) {
        // the clock's own zone still dates the files its firmware writes
        offset()
        const next = ns - (counter_ns() as i64)
        while !try_lock() {
            arch_cpu::pause()
        }

        stated = true
        change_and_unlock(next)
    }

    /// States the zone of a machine's clock that keeps local time and does
    /// not say which: minutes east of UTC, so -300 for New York in winter
    /// and 60 for Berlin, at most a day (1440) either way. File times that
    /// come without a zone (FAT's) are read and written in it too. Without
    /// this call such a clock counts as UTC. A firmware that states its zone
    /// is believed over this
    pub fn set_wall_zone(minutes_east: i32) {
        if !calendar::is_zone(minutes_east) {
            crash!("sys::standin::clock::set_wall_zone: a zone is at most 1440 minutes east (positive) or west (negative) of UTC")
        }

        // asked first, so that no answer in the old zone comes after this
        offset()
        const was = __builtin_atomic_exchange(
            &stated_zone,
            minutes_east,
            MemoryOrder::AcqRel,
        )

        if __builtin_atomic_load(&clock_zone, MemoryOrder::Relaxed) == NO_ZONE {
            move_offset((was - minutes_east) as i64 * 60000000000, false)
        }
    }

    /// Nanoseconds since 1970-01-01 UTC; null when the date is not known:
    /// the machine has no clock, or its clock lost the time, and the
    /// program did not state it. It takes no lock, and once it has
    /// answered an interrupt handler may call it
    pub fn wall_clock_ns() -> i64? {
        const at = offset()
        if at == UNKNOWN {
            return null
        }

        return at + (counter_ns() as i64)
    }

    /// The zone of a file time that comes without one, in minutes east of
    /// UTC: that of the machine's clock, which dates the files
    pub fn file_zone() -> i32 {
        offset()
        const own = __builtin_atomic_load(&clock_zone, MemoryOrder::Relaxed)
        return if own != NO_ZONE => own
               else => __builtin_atomic_load(&stated_zone, MemoryOrder::Relaxed)
    }

    // the offset in use, after the machine's clock was asked
    priv fn offset() -> i64 {
        loop {
            const turn = __builtin_atomic_load(&wall_turn, MemoryOrder::Acquire)
            if turn == 0 {
                return read_clock()
            }

            const at = wall_slots[(turn & 1) as usize]
            __builtin_atomic_fence(MemoryOrder::Acquire)
            // a slot is written again only after another turn
            if __builtin_atomic_load(&wall_turn, MemoryOrder::Relaxed) == turn {
                return at
            }
        }
    }

    priv fn try_lock() -> bool {
        return __builtin_atomic_exchange(&wall_lock, 1, MemoryOrder::Acquire) == 0
    }

    priv fn change_and_unlock(next: i64) {
        const turn = __builtin_atomic_load(&wall_turn, MemoryOrder::Relaxed) + 1
        wall_slots[(turn & 1) as usize] = next
        __builtin_atomic_store(&wall_turn, turn, MemoryOrder::Release)
        __builtin_atomic_store(&wall_lock, 0, MemoryOrder::Release)
    }

    // Moves a known time by `by` nanoseconds; one the program stated only
    // with `any`
    priv fn move_offset(by: i64, any: bool) {
        while !try_lock() {
            arch_cpu::pause()
        }

        const turn = __builtin_atomic_load(&wall_turn, MemoryOrder::Relaxed)
        const at   = wall_slots[(turn & 1) as usize]
        if turn != 0 && at != UNKNOWN && (any || !stated) {
            change_and_unlock(at + by)
        } else {
            __builtin_atomic_store(&wall_lock, 0, MemoryOrder::Release)
        }
    }

    // Asks the machine's clock. Threads that come first together may each
    // ask, and all go on from the answer that is stored first. Where nothing
    // times the counter the reading could not go on, so the date is not
    // known; the clock is asked again once the program stated the counter's
    // rate
    @cold_path @no_inline
    priv fn read_clock() -> i64 {
        if counter_rate() == 0 {
            return UNKNOWN
        }

        var next = UNKNOWN
        var c    = Civil()
        if clock_civil(&c) {
            const ns? = calendar::civil_ns(
                c,
                __builtin_atomic_load(&stated_zone, MemoryOrder::Relaxed),
            )

            if ns != null {
                __builtin_atomic_store(
                    &clock_zone,
                    c.zone ?? NO_ZONE,
                    MemoryOrder::Relaxed,
                )

                if ns >= OLDEST_RIGHT_NS {
                    next = ns - (counter_ns() as i64)
                }
            }
        }

        // Another thread is storing its answer, a second away at most: this
        // one does not wait, as it may be an interrupt handler on top of it
        if !try_lock() {
            return next
        }

        if __builtin_atomic_load(&wall_turn, MemoryOrder::Relaxed) == 0 {
            change_and_unlock(next)
            return next
        }

        __builtin_atomic_store(&wall_lock, 0, MemoryOrder::Release)
        return offset()
    }

    eval if backend!(uefi) {
        // GetTime is a runtime service: it answers after ExitBootServices too
        priv fn clock_civil(@inout c: Civil) -> bool {
            const unsafe *st = efi_image::system_table()
            if st == &null {
                return false
            }

            var          t   = efi_base::EFI_TIME()
            var          ok  = false
            const unsafe *tp = unsafe &t
            cold::firmware(
                fn ()|st, tp, *ok| {
                    *ok = unsafe st->RuntimeServices->GetTime(tp, &null) == 0
                },
            )

            if ok {
                calendar::civil_of_efi(t, &c)
            }

            return ok
        }
    } else if backend!(legacy16, legacy) {
        priv eval RTC_REGS: [u8; 7] = [
            cmos::REG_SECONDS, cmos::REG_MINUTES, cmos::REG_HOURS, cmos::REG_DAY, cmos::REG_MONTH,
            cmos::REG_YEAR,    cmos::REG_CENTURY,
        ]

        // The registers are read until two readings agree, so no update
        // lands in the middle (OSDev "CMOS")
        priv fn clock_civil(@inout c: Civil) -> bool {
            var r: [u8; 7]
            for var tries: u32 = 0; tries < 8; ++tries {
                for var spin: u32 = 0; spin < 100000 && (cmos::read(cmos::REG_STATUS_A) & cmos::STATUS_A_UPDATING) != 0; ++spin { }
                var same = true
                for var k: usize = 0; k < 7; ++k {
                    const v = cmos::read(RTC_REGS[k])
                    same = same && r[k] == v
                    r[k] = v
                }

                if same && tries != 0 {
                    return rtc_civil(
                        r,
                        cmos::read(cmos::REG_STATUS_B),
                        cmos::read(cmos::REG_STATUS_D),
                        &c,
                    )
                }
            }

            return false
        }

        /// What the CMOS clock's registers say, in `c`: `r` holds seconds,
        /// minutes, hours, day, month, year and century, `status_b` how they
        /// are written, `status_d` whether the battery kept them. False when
        /// it did not, or for an hour the 12-hour clock does not have; the
        /// other ranges are `civil_ns`'s to check
        pub fn rtc_civil(const r: [u8; 7], status_b: u8, status_d: u8, @inout c: Civil) -> bool {
            const half          = (status_b & cmos::STATUS_B_24HOUR) == 0
            var   v:   [u32; 7]
            for var k: usize = 0; k < 7; ++k {
                const x = (if half && k == 2 => r[k] & ~cmos::HOUR_PM else => r[k]) as u32
                v[k] = if (status_b & cmos::STATUS_B_BINARY) != 0 => x
                       else if x >> 4 > 9 || (x & 15) > 9 => 255 // no field takes it
                       else => (x >> 4) * 10 + (x & 15)
            }

            if half {
                if v[2] < 1 || v[2] > 12 {
                    return false
                }

                v[2] = v[2] % 12 + (if (r[2] & cmos::HOUR_PM) != 0 => 12 else => 0)
            }

            c.second = v[0]
            c.minute = v[1]
            c.hour   = v[2]
            c.day    = v[3]
            c.month  = v[4]
            // 19, 20 or 21; a board with no century register has anything there
            c.year = (if v[6] == 19 || v[6] == 21 => v[6] else => 20) * 100 + v[5]
            return v[5] <= 99 && (status_d & cmos::STATUS_D_VALID) != 0
        }
    } else {
        // a bare board: no clock sys knows
        priv fn clock_civil(@inout c: Civil) -> bool {
            return false
        }
    }
}
