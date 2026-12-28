// A check that fails in this file reaches the program's crash handler when the
// handler's file was compiled apart and the link is given its object: an index
// out of range, a runtime array's length below zero and an `assert` with a
// run-time message. The checks are compiled with no sign of the handler, so
// the runtime's failure functions are what calls it. The argument count picks
// the failure.

@no_inline
fn at(x: i32) -> i32 {
    return x
}

fn total(n: i32) -> i32 {
    var a: [i32; n]
    return a.size() as i32
}

fn main(argc: i32) -> i32 {
    if argc == 1 {
        var a: [i32; 4] = [1, 2, 3, 4]
        return a[at(9)]
    } else if argc == 2 {
        return total(at(-5))
    }

    assert at(3) == 4, f"value was {at(3)}"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d %t.h.o %t.m.o %t.exe
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/object_split/handler.k -c --emit-scope=inputs -o %t.h.o --cache-dir %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.m.o --cache-dir %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.m.o %t.h.o --kairo-lib -o %t.exe --cache-dir %t.d
// RUN: { %t.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=INDEX
// INDEX: handler: index 9 is out of bounds for length 4
// INDEX-NEXT: status 7
// RUN: { %t.exe 1; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=ARRAY
// ARRAY: handler: array length -5 is negative
// ARRAY-NEXT: status 7
// RUN: { %t.exe 1 2; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=ASSERT
// ASSERT: handler: {{.*}}assert at(3) == 4: value was 3
// ASSERT-NEXT: status 7
