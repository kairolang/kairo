// sys::rand's health state under threads (standin::entropy): four threads
// draw 64 words each from one shared Health. The source is a counter, so every
// word it gives is distinct and carries its own check byte, and the number of
// asks says how often the first-use self-test ran: 8 asks for the test and
// one per word drawn, so 8 + 4 * 64 when the test ran once. The source
// yields inside the test, which lets a second thread in while the first is
// still testing; a health state without the compare and swap runs the test
// twice then. Then a source that is constant from the start (every thread ends
// in Unsupported, the test having run once) and one that is healthy for the
// test and stuck after (every thread ends in Unsupported).

import sys::error::*
import sys::handle
import sys::os_str::*
import sys::osthread
import sys::standin::entropy
import sys::tty

eval THREADS: usize = 4
eval WORDS:   usize = 64

static health: entropy::Health = entropy::Health { tested: 0, last: 0 }
static asks:   u32 = 0
static mode:   u32 = 0
static ended:  u32 = 0
static unsup:  u32 = 0
static words:  [u64; 256]

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn source(out: unsafe *u64) -> bool {
    const n = __builtin_atomic_fetch_add(&asks, 1, MemoryOrder::Relaxed)
    if mode == 1 || (mode == 2 && n >= 8) {
        unsafe { *out = 0x0123456789ABCDEF }
        return true
    }

    if mode == 0 && n < 8 {
        osthread::yield_now()
    }

    unsafe { *out = ((n as u64) << 8) | 0x81 }
    return true
}

fn drawer(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var j: usize = 0; j < WORDS; ++j {
        var raw: [u8; 8]
        var buf: [u8;] = raw[0..8]
        try {
            entropy::fill_checked(&buf, source, &health)
        } catch {
            __builtin_atomic_fetch_add(&unsup, 1, MemoryOrder::Relaxed)
            break
        }

        var w: u64 = 0
        for var b: usize = 0; b < 8; ++b {
            w = w | ((raw[b] as u64) << ((b * 8) as u64))
        }

        words[k * WORDS + j] = w
    }

    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Release)
}

// one phase: all threads draw from a fresh Health and a fresh source
fn phase(m: u32) {
    health.tested = 0
    health.last   = 0
    asks = 0
    mode = m
    unsup = 0
    try {
        var a = unsafe osthread::create(drawer, unsafe (0 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(drawer, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var c = unsafe osthread::create(drawer, unsafe (2 as usize as unsafe *void), osthread::Options {})
        var d = unsafe osthread::create(drawer, unsafe (3 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
        osthread::join(d)
    } catch {
        say("threads failed")
    }
}

fn check() {
    phase(0)
    var torn = 0
    var repeats = 0
    const total = THREADS * WORDS
    for var i: usize = 0; i < total; ++i {
        if (words[i] & 0xFF) != 0x81 {
            ++torn
        }

        for var j: usize = i + 1; j < total; ++j {
            if words[i] == words[j] {
                ++repeats
            }
        }
    }

    say(f"healthy: {unsup} unsupported, {torn} torn words, {repeats} repeats, source asked {asks} times")

    phase(1)
    say(f"constant: {unsup} unsupported, source asked {asks} times")

    phase(2)
    say(f"stuck: {unsup} unsupported")
}

fn main() -> i32 {
    check()
    say("rand threads done")
    return 0
}

// CHECK:      healthy: 0 unsupported, 0 torn words, 0 repeats, source asked 264 times
// CHECK-NEXT: constant: 4 unsupported, source asked 8 times
// CHECK-NEXT: stuck: 4 unsupported
// CHECK-NEXT: rand threads done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.out
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --mfeatures=+rdrnd --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --cpu max --smp 1 --until "rand threads done" --timeout 90 > %t.out
// RUN: FileCheck %s --input-file=%t.out
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --cpu max --smp 2 --until "rand threads done" --timeout 90 > %t.out
// RUN: FileCheck %s --input-file=%t.out
