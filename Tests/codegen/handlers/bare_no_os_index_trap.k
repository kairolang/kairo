// The bare flags with no --freestanding: a target with no OS and no os
// layer links no runtime, so an index the compiler cannot prove in range
// traps and the object leaves no runtime crash entry for a link to find.
// A hosted target under the same flags calls the runtime's index failure.

ffi "c" fn pick(n: u32) -> u32 {
    var table: [u32; 4] = [1, 2, 3, 4]
    return table[n as usize]
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -f %t.bare.o %t.host.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi -c %s -o %t.bare.o 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %nm %t.bare.o | %FileCheck %s --check-prefix=DEF
// RUN: %nm --undefined-only %t.bare.o | %FileCheck %s --check-prefix=BARE --allow-empty
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi -c %s -o %t.bare.ll --emit llvm-ir
// RUN: %FileCheck %s --check-prefix=TRAP --input-file=%t.bare.ll
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-musl -c %s -o %t.host.o
// RUN: %nm %t.host.o | %FileCheck %s --check-prefix=HOST
// QUIET-NOT: error
// DEF: T pick
// BARE-NOT: kairo_rt_
// TRAP: llvm.trap
// HOST: U kairo_rt_index_fail
