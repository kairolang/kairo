// A --freestanding UEFI link with a sysroot present: the compile reads the
// firmware headers from it, the link nothing (no library dir, no builtins
// archive), and with no --entry and no start code the entry is efi_main.

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    return 0
}

// CHECK: lld-link
// CHECK-SAME: /entry:efi_main
// CHECK-NOT: /libpath:
// CHECK-NOT: libclang_rt.builtins

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: %kairo %s --target=x86_64-unknown-uefi --freestanding --print-ld-args -o %t.efi | %FileCheck %s
