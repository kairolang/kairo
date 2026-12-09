// The processor's random words are checked before they are used as bytes:
// affected AMD parts (family 15h/16h after a resume, Zen 2 before its
// microcode fix) answer RDRAND with success and all ones. standin::entropy's
// fill_checked takes the source as a function, so a test feeds it words a
// broken CPU would give. A constant, all-ones, all-zero or never-answering
// source fails the first-use self-test; a source that goes bad afterwards
// has the bad words skipped, or, when it stays bad, ends the call in
// Unsupported. No call ends with bytes taken from a bad word.

import sys::error::*
import sys::standin::entropy

// what the injected sources read and keep
static calls: u64 = 0
static state: u64 = 0x2545F4914F6CDD1D
static last_good: u64 = 0

fn xorshift() -> u64 {
    state = state ^ (state << 13)
    state = state ^ (state >> 7)
    state = state ^ (state << 17)
    return state
}

fn constant(out: unsafe *u64) -> bool {
    unsafe { *out = 0x0123456789ABCDEF }
    return true
}

fn all_ones(out: unsafe *u64) -> bool {
    unsafe { *out = 0xFFFFFFFFFFFFFFFF }
    return true
}

fn zeros(out: unsafe *u64) -> bool {
    unsafe { *out = 0 }
    return true
}

fn silent(out: unsafe *u64) -> bool {
    return false
}

fn healthy(out: unsafe *u64) -> bool {
    calls += 1
    last_good = xorshift()
    unsafe { *out = last_good }
    return true
}

// healthy for the self-test (8 words) and one word more, then all ones and
// zero on every other call in turn
fn flaky(out: unsafe *u64) -> bool {
    calls += 1
    if calls > 9 && (calls & 3) == 0 {
        unsafe { *out = 0xFFFFFFFFFFFFFFFF }
        return true
    }
    if calls > 9 && (calls & 3) == 2 {
        unsafe { *out = 0 }
        return true
    }
    last_good = xorshift()
    unsafe { *out = last_good }
    return true
}

// healthy for the self-test and one word more, then the last word forever
fn stuck(out: unsafe *u64) -> bool {
    calls += 1
    if calls > 9 {
        unsafe { *out = last_good }
        return true
    }
    last_good = xorshift()
    unsafe { *out = last_good }
    return true
}

// healthy for the self-test and one word more, then zeros forever
fn dies(out: unsafe *u64) -> bool {
    calls += 1
    if calls > 9 {
        unsafe { *out = 0 }
        return true
    }
    last_good = xorshift()
    unsafe { *out = last_good }
    return true
}

fn fresh() -> entropy::Health {
    calls = 0
    return entropy::Health { tested: 0, last: 0 }
}

// the call raises Unsupported and leaves `buf` all zero: nothing was taken
// from a bad word
fn rejected(src: fn(unsafe *u64) -> bool) -> bool {
    var h = fresh()
    var raw: [u8; 24]
    var buf: [u8;] = raw[0..24]
    for var i: usize = 0; i < 24; ++i { buf[i] = 0 }
    try {
        entropy::fill_checked(&buf, src, &h)
    } catch e: Unsupported {
        for var i: usize = 0; i < 24; ++i {
            if buf[i] != 0 { return false }
        }
        // a failed source stays failed: the next call raises too
        try {
            entropy::fill_checked(&buf, healthy, &h)
        } catch e: Unsupported {
            return true
        } catch {
            return false
        }
        return h.tested == 2
    } catch {
        return false
    }
    return false
}

fn word_at(buf: [u8;], at: usize) -> u64 {
    var w: u64 = 0
    for var k: usize = 0; k < 8; ++k {
        w = w | ((buf[at + k] as u64) << ((k * 8) as u64))
    }
    return w
}

fn main() -> i32 {
    if !rejected(constant) { return 1 }
    if !rejected(all_ones) { return 2 }
    if !rejected(zeros) { return 3 }
    if !rejected(silent) { return 4 }

    // a healthy source fills, and the same Health serves the next call
    var h = fresh()
    var raw: [u8; 24]
    var buf: [u8;] = raw[0..24]
    try {
        if entropy::fill_checked(&buf, healthy, &h) != 24 { return 10 }
        if h.tested != 1 { return 11 }
        const a = word_at(buf, 0)
        const b = word_at(buf, 8)
        const c = word_at(buf, 16)
        if a == b || b == c || a == 0 || c == 0xFFFFFFFFFFFFFFFF { return 12 }
        // word 9 of the stream is the first after the 8 of the self-test
        if a == last_good { return 13 }
        if entropy::fill_checked(&buf, healthy, &h) != 24 { return 14 }
    } catch {
        return 15
    }

    // bad words in a source that passed its self-test are skipped
    h = fresh()
    try {
        entropy::fill_checked(&buf, flaky, &h)
        for var i: usize = 0; i < 24; i += 8 {
            const w = word_at(buf, i)
            if w == 0xFFFFFFFFFFFFFFFF || w == 0 { return 20 }
        }
    } catch {
        return 21
    }

    // a source that sticks or dies after its self-test fails the call, and
    // the buffer never holds a repeat of the stuck word or a zero word
    h = fresh()
    for var i: usize = 0; i < 24; ++i { buf[i] = 0 }
    try {
        entropy::fill_checked(&buf, stuck, &h)
        return 30
    } catch e: Unsupported {
        var run: u32 = 1
        for var i: usize = 8; i < 24; i += 8 {
            if word_at(buf, i) != 0 && word_at(buf, i) == word_at(buf, i - 8) { run += 1 }
        }
        if run > 1 { return 31 }
    } catch {
        return 32
    }

    h = fresh()
    for var i: usize = 0; i < 24; ++i { buf[i] = 0 }
    try {
        entropy::fill_checked(&buf, dies, &h)
        return 40
    } catch e: Unsupported {
        if word_at(buf, 16) != 0 || word_at(buf, 8) != 0 { return 41 }
    } catch {
        return 42
    }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
