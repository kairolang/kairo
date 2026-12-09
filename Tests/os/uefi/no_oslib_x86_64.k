// --no-oslib takes the os modules out of a UEFI build, not the C library
// stand-in the builtin library compiles against there, nor the os layer's
// runtime: a program that uses the builtin library still links.

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    var v: [i32] = [1, 2, 3]
    return (v[1] - 2) as usize
}

// LINK-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %s --target=x86_64-unknown-uefi --no-oslib --no-syslib --no-stdlib -o %t.efi 2>&1 | %FileCheck %s --check-prefix=LINK --allow-empty
// RUN: test -f %t.efi
