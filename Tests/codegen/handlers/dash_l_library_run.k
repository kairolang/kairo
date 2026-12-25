// The only crash handler is in a static library that `-l` finds: a check that
// fails in that library reaches it, as when the library is given by its path.
// An index out of range and an `assert` with a run-time message; the argument
// count picks the check.

ffi "c" fn lib_at(i: usize) -> i32
ffi "c" fn lib_check(i: usize) -> i32

fn main(argc: i32) -> i32 {
    return if (argc == 1) => (lib_at(5)) else => lib_check(5)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, llvm-ar
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/none %t.d/lib
// RUN: %kairo %S/inputs/dash_l_lib.k -c --emit-scope=inputs -o %t.d/lib.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/lib/libchecks.a %t.d/lib.o
// RUN: %kairo %s -L %t.d/none -L %t.d/lib -l checks -o %t.d/a.exe --cache-dir %t.d/c
// RUN: { %t.d/a.exe 1; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=ASSERT
// ASSERT: handler: {{.*}}assert i < 3: value was 5
// ASSERT-NEXT: status 7
// RUN: { %t.d/a.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=INDEX
// INDEX: handler: index 5 is out of bounds for length 3
// INDEX-NEXT: status 7
// RUN: %kairo %s -L %t.d/lib -l static:checks -o %t.d/s.exe --cache-dir %t.d/c
// RUN: { %t.d/s.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=INDEX
