// The allocator and the handlers of a program are in an object, and the link of
// that object is the first to need the Kairo library: the library it builds
// calls them, as does the one that the next link takes from the cache. The
// failures and the allocations are the library's own code: crash_with is a
// function of it, and so are the functions that grow a string

import builtin::errors::crash::crash_with
import settings::report

fn text(n: i32) -> string {
    var s = "a string that is long enough to need the heap, number "
    s.push_string(f"{n}")
    return s
}

fn main(argc: i32) -> i32 {
    if argc == 1 {
        {
            var s = text(41)
            var t = s.copy()
            t.push_string(s)
        }

        report()
        return 0
    } else if argc == 2 {
        crash_with("from the library")
    }

    var unsafe *p = unsafe ((argc as usize * 0) as unsafe *i32)
    unsafe {
        *p = 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/settings.k -c --emit-scope=inputs -o %t.d/set.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %s --global-allocator-set -c --emit-scope=inputs -o %t.d/main.o --cache-dir %t.d/c
// The first link builds the library, the second one reads it
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/lib %kairo %t.d/main.o %t.d/set.o --kairo-lib -o %t.d/first.exe
// RUN: %t.d/first.exe 2>&1 | %FileCheck %s --check-prefix=ALLOC
// RUN: { %t.d/first.exe 1; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=CRASH
// RUN: { %t.d/first.exe 1 2; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=SIGNAL
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/lib %kairo %t.d/main.o %t.d/set.o --kairo-lib -o %t.d/second.exe
// RUN: %t.d/second.exe 2>&1 | %FileCheck %s --check-prefix=ALLOC
// RUN: { %t.d/second.exe 1; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=CRASH
// RUN: { %t.d/second.exe 1 2; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=SIGNAL
// A define of the command line and the one from the object are the same one
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/lib2 %kairo %t.d/main.o %t.d/set.o --kairo-lib -D__KAIRO_GLOBAL_ALLOCATOR_SET -D__KAIRO_CRASH_HANDLER_SET__=1 -o %t.d/both.exe
// RUN: %t.d/both.exe 2>&1 | %FileCheck %s --check-prefix=ALLOC
// RUN: { %t.d/both.exe 1; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=CRASH
// RUN: { %t.d/both.exe 1 2; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=SIGNAL
// ALLOC: allocator called: 1, still open: 0
// CRASH: crash handler: from the library
// CRASH-NEXT: status 7
// SIGNAL: signal handler: 11
// SIGNAL-NEXT: status 8
