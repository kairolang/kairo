// --freestanding takes no library out of the build: string, vectors, the
// prelude and std stay, and the target supplies what an OS would. With no
// OS the os layer's start code (free_start.c) is the entry, beside the heap,
// the scheduler and compiler-rt's helpers; on Linux the C startup and the C
// library still link unless --no-crt and --no-default-libs take them out.

import std::ctypes

fn main() -> i32 {
    var s: string = "hi"
    var v: [i32]
    v.push(3)
    s.push('x')
    var c: ctypes::int = 1
    return v[0] + (s.size() as i32) + c - 1
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

@handler(oom)
fn on_oom(size: usize, align: usize) -> ! {
    while true { }
}

// TC-NOT: error
// TC: exit 0

// NONE: -e os_free_start
// NONE-SAME: /builtin/string.o
// NONE-SAME: /kairo/free_start.o
// NONE-SAME: /kairo/thread_rt.o

// I686: /kairo/free_start.o
// I686-SAME: /kairo/thread_rt.o

// LINUX: crt1.o
// LINUX-NOT: -e os_free_start
// LINUX-SAME: -lc
// RUN-L: status 6

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.l
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-none-elf --freestanding 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=TC
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --print-ld-args -o %t.x64 | %FileCheck %s --check-prefix=NONE
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding --print-ld-args -o %t.x86 | %FileCheck %s --check-prefix=I686
// RUN: %kairo %s --target=aarch64-unknown-none-elf --freestanding -o %t.a64
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl --freestanding --print-ld-args -o %t.l | %FileCheck %s --check-prefix=LINUX %}
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl --freestanding -o %t.l %}
// RUN: %if run-x86_64-linux-musl %{ { %t.l; echo "status $?"; } | %FileCheck %s --check-prefix=RUN-L %}
