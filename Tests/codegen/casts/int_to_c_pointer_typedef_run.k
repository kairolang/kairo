ffi "c++" import "int_to_c_pointer_typedef_run.h" as c

type Raw = unsafe *void

fn to_handle(v: isize) -> c::HANDLE {
    return unsafe (v as usize as c::HANDLE)
}

fn to_handle2(v: usize) -> c::HANDLE2 {
    return unsafe (v as c::HANDLE2)
}

fn to_raw(v: usize) -> Raw {
    return unsafe (v as Raw)
}

fn to_bptr(p: unsafe *c::A) -> c::BPTR {
    return unsafe (p as c::BPTR)
}

fn main() -> i32 {
    var r = 0
    var unsafe *h = to_handle(4)
    if (h as usize) == 4 { r += 1 }
    if (to_handle2(8) as usize) == 8 { r += 2 }
    if (to_raw(16) as usize) == 16 { r += 4 }
    var a = c::A()
    var unsafe *pa = unsafe (&a as unsafe *c::A)
    if (to_bptr(pa) as usize) == (pa as usize) { r += 8 }
    return r
}

// --- lit wiring -----------------------------------------------------------
// A cast whose target is an unsafe pointer reinterprets however the target
// is spelled: a C pointer typedef, a typedef of one, a Kairo alias. Each
// reaches the backend as the reinterpretation `as unsafe *T` gets.
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|warning}}
// RUN: %t.exe; test $? -eq 15
