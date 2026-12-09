// A hosted program records argc, argv, envp and auxv (start_record.hh)
// before any global initializer runs: a program global's initializer reads
// them, and main sees the same record. Built at -O0 and -O2 (the optimizer
// must not fold the initializer's load to the record's zero), statically
// against musl, whose init functions get no arguments, and dynamically
// against glibc, whose init functions do.

ffi "c" import "stdio.h"
ffi "c++" import "start_record.hh" as c

fn show(when: i32) -> i32 {
    var n = c::os::start_argc
    if n < 1 {
        printf("%d none\n", when)
        return 0
    }

    unsafe {
        printf(
            "%d argc=%d last=%s env=%s\n",
            when,
            n,
            c::os::start_argv[n - 1],
            c::os::start_envp[0],
        )
    }

    return n
}

var at_init: i32 = show(0)

fn main() -> i32 {
    show(1)
    // AT_PAGESZ (6) is in every Linux process's auxiliary vector.
    var page: usize = 0
    var i:    usize = 0
    unsafe {
        while c::os::start_auxv[i] != 0 {
            if c::os::start_auxv[i] == 6 {
                page = c::os::start_auxv[i + 1]
            }

            i += 2
        }
    }

    if page > 0 {
        printf("auxv pagesz\n")
    }

    return if (at_init == c::os::start_argc) => 0 else => 1
}

// CHECK:      0 argc=3 last=two three env=K=v
// CHECK-NEXT: 1 argc=3 last=two three env=K=v
// CHECK-NEXT: auxv pagesz

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d && rm -f %t.exe %t.o2.exe %t.gnu.exe
// RUN: %kairo %s -O0 --target=x86_64-linux-musl --ffi-include=%S/../../Lib/os/include -o %t.exe --cache-dir %t.d/o0
// RUN: env -i K=v %t.exe one "two three" | %FileCheck %s
// RUN: %kairo %s -O2 --target=x86_64-linux-musl --ffi-include=%S/../../Lib/os/include -o %t.o2.exe --cache-dir %t.d/o2
// RUN: env -i K=v %t.o2.exe one "two three" | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu %{ %kairo %s -O2 --target=x86_64-linux-gnu --ffi-include=%S/../../Lib/os/include -o %t.gnu.exe --cache-dir %t.d/gnu %}
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu %{ env -i K=v %t.gnu.exe one "two three" | %FileCheck %s %}
