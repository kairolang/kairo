// A linked object can turn on a macro the whole program is compiled with: a
// handler's, or the global allocator's. The command line names only the
// object's path, so the record keys the macros too: a rebuilt object that gains
// or loses one is a miss, and one that changes neither is a hit.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void other(void) {}' > %t.d/other.c
// RUN: echo 'void another(void) {}' > %t.d/another.c
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/other.c -o %t.d/x.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=FIRST
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/another.c -o %t.d/x.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/def.c -o %t.d/x.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=MISS
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/other.c -o %t.d/x.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=MISS
// The record an object that sets the global allocator holds.
// RUN: printf '__attribute__((used, section("__kairo_abi"))) const char note[] = "\\177KABI\\002\\002";\n' > %t.d/set.c
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/set.c -o %t.d/x.o
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=MISS
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s x.o --type-check-only --cache-dir c --incremental-sema --print-incr-status | %FileCheck %s --check-prefix=HIT
// FIRST: incremental: miss: no record
// HIT: incremental: hit, {{[1-9][0-9]*}} modules
// MISS: incremental: miss: the program's handlers or global allocator changed
