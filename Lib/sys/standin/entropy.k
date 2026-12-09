/// --- The Kairo Project ------------------ Lib/sys/standin/entropy.k --- ///
///
///   The random source of a target with no operating system. On UEFI the
///   firmware's EFI_RNG_PROTOCOL first, then the processor's own; the
///   processor's is RDSEED then RDRAND on x86 and RNDR on aarch64, each
///   used where the running CPU has it. An architecture with no such source
///   and no firmware to ask (riscv64 and the rest, bare) fails the build: a
///   weaker source would break the promise `sys::rand` makes.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::cpu as sys_cpu
import module::error::*
import os::arch::cpu as arch_cpu
import module::sync

eval if defined!(__UEFI__) {
    import module::handle as sys_handle
    import os::uefi::misc as efi_misc
    import os::uefi::uefispec as efi_spec
}

// how often one word is asked for before the source counts as broken; the
// vendors' guidance for RDRAND is ten
priv eval TRIES: usize = 10

eval if !(defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32) || defined!(__wasi__)) {
    // UEFI has the firmware to ask whatever the architecture is
    eval if !(defined!(__UEFI__) || defined!(__x86_64__) || defined!(__i386__) || defined!(__aarch64__)) {
        compile_error!("sys::rand needs a hardware random source: this architecture has none sys knows")
    }
}

// A word no healthy source gives: AMD parts of family 15h/16h after a resume
// and Zen 2 before its microcode fix answer success with all ones, and a
// stuck source repeats one value.
priv eval ALL_ONES: u64 = 0xFFFFFFFFFFFFFFFF

// how many words the first-use self-test draws
priv eval SELF_TEST_WORDS: usize = 8

// the states of Health.tested
priv eval UNTESTED: u32 = 0
priv eval OK:       u32 = 1
priv eval FAILED:   u32 = 2
priv eval TESTING:  u32 = 3

/// What is known about one source of words: where its first-use self-test
/// stands (0 not yet, 1 passed, 2 failed for good, 3 running; moved only by
/// compare and swap, so exactly one thread runs it) and the last word it
/// gave. `sys::rand` has one for the processor; a test makes its own for an
/// injected source. Threads share it without a lock: `last` is atomic, and
/// two threads may compare against the same previous word, which at worst
/// accepts one repeat; the check is best effort across threads, and exact
/// for one.
pub struct Health {
    pub var tested: u32
    pub var last:   u64
}

priv static cpu_health: Health = Health { tested: 0, last: 0 }

// Whether the running CPU has a random source: a constant where the build's
// CPU does (--mcpu), else one load of what sys::cpu read before main.
priv inline fn cpu_has_source() -> bool {
    eval if defined!(__x86_64__) || defined!(__i386__) {
        return sys_cpu::has(.Rdrand) || sys_cpu::has(.Rdseed)
    } else if defined!(__aarch64__) {
        return sys_cpu::has(.Rndr)
    } else {
        return false
    }
}

// `last` as an atomic. i386 has no 64-bit atomic access for a u64 (it is
// 4-aligned there and the compiler answers with a library call that is not
// linked): two relaxed halves, and a pair torn between two threads is one
// more word the best-effort repeat check may mix up.
priv inline fn load_last(@inout h: Health) -> u64 {
    eval if defined!(__i386__) {
        const lo   = unsafe (&h.last as unsafe *u32 as *u32)
        const hi   = unsafe (((&h.last as unsafe *u32) + 1) as *u32)
        const low  = __builtin_atomic_load(lo, MemoryOrder::Relaxed) as u64
        const high = __builtin_atomic_load(hi, MemoryOrder::Relaxed) as u64
        return low | (high << 32)
    } else {
        return __builtin_atomic_load(&h.last, MemoryOrder::Relaxed)
    }
}

priv inline fn store_last(@inout h: Health, v: u64) {
    eval if defined!(__i386__) {
        const lo = unsafe (&h.last as unsafe *u32 as *u32)
        const hi = unsafe (((&h.last as unsafe *u32) + 1) as *u32)
        __builtin_atomic_store(
            lo,
            (v & 0xFFFFFFFF) as u32,
            MemoryOrder::Relaxed,
        )

        __builtin_atomic_store(hi, (v >> 32) as u32, MemoryOrder::Relaxed)
    } else {
        __builtin_atomic_store(&h.last, v, MemoryOrder::Relaxed)
    }
}

// One try at the processor's source; false when it answered "nothing".
priv fn cpu_word(out: unsafe *u64) -> bool {
    eval if defined!(__x86_64__) || defined!(__i386__) {
        // the instruction runs only after the has() test: arch_cpu names it
        // whatever the build's baseline is
        if sys_cpu::has(.Rdseed) {
            if unsafe arch_cpu::rdseed(out) {
                return true
            }
        }

        if sys_cpu::has(.Rdrand) {
            if unsafe arch_cpu::rdrand(out) {
                return true
            }
        }
    } else if defined!(__aarch64__) {
        if sys_cpu::has(.Rndr) {
            if unsafe arch_cpu::rndr(out) {
                return true
            }
        }
    }

    return false
}

// The next word `src` gives that is not 0, all ones or the one before it,
// within TRIES asks; Unsupported after that: a source that only answers
// with such words is broken, and a broken source fails the call rather
// than keying anything.
priv fn word(src: fn(unsafe *u64) -> bool, @inout h: Health) panic(FsError!) -> u64 {
    var v: u64 = 0
    for var i: usize = 0; i < TRIES; ++i {
        if src(unsafe &v) && v != 0 && v != ALL_ONES && v != load_last(&h) {
            store_last(&h, v)
            return v
        }
    }

    // the source answered "nothing", or only unusable words, every time
    panic Unsupported { code: 0 }
}

// The first-use self-test, after Linux's RDRAND check: SELF_TEST_WORDS words
// that the source answers for, none 0 or all ones, not all the same.
priv fn self_test(src: fn(unsafe *u64) -> bool) -> bool {
    var first: u64 = 0
    var differ     = false
    for var n: usize = 0; n < SELF_TEST_WORDS; ++n {
        var v: u64 = 0
        var ok     = false
        for var i: usize = 0; i < TRIES && !ok; ++i {
            ok = src(unsafe &v)
        }

        if !ok || v == 0 || v == ALL_ONES {
            return false
        }

        if n == 0 {
            first = v
        }

        if v != first {
            differ = true
        }
    }

    return differ
}

// The self-test's verdict: its winner runs it, every other thread sleeps on
// the state (the scheduler's wait once threads run, else sync's spin) until
// it is OK or FAILED. FAILED is final.
priv fn settle(src: fn(unsafe *u64) -> bool, @inout h: Health) -> u32 {
    var idle = UNTESTED
    if __builtin_atomic_cas(
        &h.tested,
        &idle,
        TESTING,
        false,
        MemoryOrder::Acquire,
        MemoryOrder::Acquire,
    ) {
        const verdict = if self_test(src) => OK else => FAILED
        __builtin_atomic_store(&h.tested, verdict, MemoryOrder::Release)
        sync::wake_all(&h.tested)
        return verdict
    }

    var state = idle
    while state == TESTING {
        sync::wait(&h.tested, TESTING, null)
        state = __builtin_atomic_load(&h.tested, MemoryOrder::Acquire)
    }

    return state
}

/// Fills `buf` from the words of `src` (a processor's random instruction, or
/// a test's stand-in for one) and returns its size. The first call on `h`
/// runs the self-test; every word is checked as `word` says. Raises
/// `Unsupported`, never a constant output, when the source fails either.
pub fn fill_checked(@inout buf: [u8;], src: fn(unsafe *u64) -> bool, @inout h: Health) panic(FsError!) -> usize {
    const n     = buf.size()
    var   state = __builtin_atomic_load(&h.tested, MemoryOrder::Acquire)
    if state != OK {
        state = settle(src, &h)
    }

    if state != OK {
        panic Unsupported { code: 0 }
    }

    var i: usize = 0
    while i < n {
        var w = word(src, &h)
        for var k: usize = 0; k < 8 && i < n; ++k {
            buf[i] = (w & 0xFF) as u8
            w      = w >> 8
            ++i
        }
    }

    return n
}

eval if defined!(__UEFI__) {
    // EFI_RNG_PROTOCOL is looked for once: its address when the firmware has
    // one, 0 when it has none
    priv static rng_looked: bool  = false
    priv static rng_at:     usize = 0

    priv fn firmware_rng(bs: unsafe *efi_spec::EFI_BOOT_SERVICES) -> unsafe *efi_misc::EFI_RNG_PROTOCOL {
        if !rng_looked {
            rng_looked = true
            var guid                                    = efi_misc::EFI_RNG_PROTOCOL_GUID
            var p:   unsafe *efi_misc::EFI_RNG_PROTOCOL = &null
            unsafe {
                if (bs->LocateProtocol(
                    unsafe &guid,
                    &null,
                    (unsafe &p) as unsafe *unsafe *void,
                ) as isize) >= 0 {
                    rng_at = p as usize
                }
            }
        }

        return unsafe (rng_at as unsafe *efi_misc::EFI_RNG_PROTOCOL)
    }

    // `buf` filled by the firmware's default algorithm: its size, or 0 when
    // the firmware has no RNG, has left boot services (its protocol code may
    // be gone) or the call failed
    priv fn firmware_random(@inout buf: [u8;]) -> usize {
        const unsafe *bs = sys_handle::efi_boot()
        if bs == &null {
            return 0
        }

        const unsafe *rng = firmware_rng(bs)
        if rng == &null {
            return 0
        }

        const n = cold::clamp_max(buf.size(), 0x7FFFFFFF)
        unsafe {
            if (rng->GetRNG(rng, &null, n as cold::EfiUintn, unsafe &buf[0]) as isize) < 0 {
                return 0
            }
        }

        return n
    }
}

/// Fills `buf` from the machine's random source and returns its size. On
/// UEFI the source is the firmware's EFI_RNG_PROTOCOL, and the processor's
/// where the firmware has none (or has left boot services); elsewhere the
/// processor's alone. Raises `Unsupported` when the machine has no source
/// (a CPU without RDRAND, RDSEED or FEAT_RNG and no firmware RNG; riscv64
/// has only the firmware's) or the processor's stays empty after a bounded
/// number of tries: that is the hardware's state, not the build's.
pub fn machine_random(@inout buf: [u8;]) panic(FsError!) -> usize {
    const n = buf.size()
    if n == 0 {
        return 0
    }

    eval if defined!(__UEFI__) {
        const got = firmware_random(&buf)
        if got != 0 {
            return got
        }
    }

    if !cpu_has_source() {
        panic Unsupported { code: 0 }
    }

    return fill_checked(&buf, cpu_word, &cpu_health)
}
