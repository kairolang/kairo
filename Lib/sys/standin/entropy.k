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

import os::arch::cpu as arch_cpu
import module::error::*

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

priv fn word() panic(FsError!) -> u64 {
    var v: u64 = 0
    for var i: usize = 0; i < TRIES; ++i {
        eval if defined!(__x86_64__) || defined!(__i386__) {
            eval if defined!(__RDSEED__) {
                if unsafe arch_cpu::rdseed(unsafe &v) { return v }
            }
            if unsafe arch_cpu::rdrand(unsafe &v) { return v }
        } else if defined!(__aarch64__) {
            if unsafe arch_cpu::rndr(unsafe &v) { return v }
        }
    }
    // the source answered "nothing" every time: it is broken or exhausted now
    panic Unsupported { code: 0 }
}

/// Fills `buf` from the processor's random source; returns its size.
/// Raises `Unsupported` when the source stays empty after a bounded number
/// of tries.
pub fn cpu_random(@inout buf: [u8;]) panic(FsError!) -> usize {
    const n = buf.size()
    var i: usize = 0
    while i < n {
        var w = word()
        for var k: usize = 0; k < 8 && i < n; ++k {
            buf[i] = (w & 0xFF) as u8
            w = w >> 8
            ++i
        }
    }
    return n
}
