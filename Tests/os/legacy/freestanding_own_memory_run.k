// A --freestanding BIOS program that brings its own memcpy and memset keeps
// them: the os layer's are weak, so its runtime object still joins the link
// for the division check, with no duplicate symbol, and the division by zero
// writes the default message.

ffi "c" fn memcpy(dst: unsafe *u8, src: unsafe *const u8, n: usize) -> unsafe *u8 {
    for var i: usize = 0; i < n; ++i {
        unsafe dst[i] = src[i]
    }

    return dst
}

ffi "c" fn memset(dst: unsafe *u8, c: i32, n: usize) -> unsafe *u8 {
    for var i: usize = 0; i < n; ++i {
        unsafe dst[i] = c as u8
    }

    return dst
}

fn div(a: i32, b: i32) -> i32 {
    return a / b
}

fn main() -> i32 {
    return div(7, 0)
}

// LINK-NOT: error
// CHECK: kairo: division by zero

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=flat -o %t.s2 2>&1 | %FileCheck %s --check-prefix=LINK --allow-empty
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "division by zero" | %FileCheck %s
