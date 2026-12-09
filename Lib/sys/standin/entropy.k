/// --- The Kairo Project ------------------ Lib/sys/standin/entropy.k --- ///
///
///   The random source of a target with no operating system: the
///   processor's own (RDSEED then RDRAND on x86, RNDR on aarch64). A target
///   whose processor has none fails the build: a weaker source would break
///   the promise `sys::rand` makes, and there is no way to fail later.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::error::*
import os::arch::cpu as arch_cpu

// how often one word is asked for before the source counts as broken; the
// vendors' guidance for RDRAND is ten
priv eval TRIES: usize = 10

eval if !(defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32) || defined!(__wasi__)) {
    eval if (defined!(__x86_64__) || defined!(__i386__)) && !defined!(__RDRND__) {
        compile_error!("sys::rand needs a hardware random source: build for a CPU that has RDRAND (--mcpu)")
    }

    eval if defined!(__aarch64__) && !defined!(__ARM_FEATURE_RNG) {
        compile_error!("sys::rand needs a hardware random source: build for a CPU that has FEAT_RNG (--mcpu)")
    }

    eval if !(defined!(__x86_64__) || defined!(__i386__) || defined!(__aarch64__)) {
        compile_error!("sys::rand needs a hardware random source: this architecture has none sys knows")
    }
}

// A word no healthy source gives: AMD parts of family 15h/16h after a resume
// and Zen 2 before its microcode fix answer success with all ones, and a
// stuck source repeats one value.
priv eval ALL_ONES: u64 = 0xFFFFFFFFFFFFFFFF

// how many words the first-use self-test draws
priv eval SELF_TEST_WORDS: usize = 8

/// What is known about one source of words: whether its first-use self-test
/// has run (0 not yet, 1 passed, 2 failed for good) and the last word it
/// gave. `sys::rand` has one for the processor; a test makes its own for an
/// injected source. Shared between threads without a lock: a race can at
/// worst reject one good word or accept one repeat.
pub struct Health {
    pub var tested: u8
    pub var last:   u64
}

priv static cpu_health: Health = Health { tested: 0, last: 0 }

// One try at the processor's source; false when it answered "nothing".
priv fn cpu_word(out: unsafe *u64) -> bool {
    eval if defined!(__x86_64__) || defined!(__i386__) {
        eval if defined!(__RDSEED__) {
            if unsafe arch_cpu::rdseed(out) {
                return true
            }
        }

        if unsafe arch_cpu::rdrand(out) {
            return true
        }
    } else if defined!(__aarch64__) {
        if unsafe arch_cpu::rndr(out) {
            return true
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
        if src(unsafe &v) && v != 0 && v != ALL_ONES && v != h.last {
            h.last = v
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

/// Fills `buf` from the words of `src` (a processor's random instruction, or
/// a test's stand-in for one) and returns its size. The first call on `h`
/// runs the self-test; every word is checked as `word` says. Raises
/// `Unsupported`, never a constant output, when the source fails either.
pub fn fill_checked(@inout buf: [u8;], src: fn(unsafe *u64) -> bool, @inout h: Health) panic(FsError!) -> usize {
    const n = buf.size()
    if h.tested == 0 {
        h.tested = if self_test(src) => 1 else => 2
    }

    if h.tested != 1 {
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

/// Fills `buf` from the processor's random source; returns its size.
/// Raises `Unsupported` when the source fails its self-test or answers
/// only with unusable words: the machine's state (the AMD parts above,
/// before their microcode update), not the build's.
pub fn cpu_random(@inout buf: [u8;]) panic(FsError!) -> usize {
    return fill_checked(&buf, cpu_word, &cpu_health)
}
