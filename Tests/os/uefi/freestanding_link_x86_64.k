// A --freestanding UEFI link with a sysroot present: the compile reads the
// firmware headers from it, the link its builtins archive (the builtin
// library and the os runtime stay in), and with no --entry the entry is the
// os layer's start code, which calls efi_main.

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    return 0
}

// CHECK: lld-link
// CHECK-SAME: /entry:os_free_start
// CHECK-SAME: /libpath:
// CHECK-SAME: libclang_rt.builtins.a

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: %kairo %s --target=x86_64-unknown-uefi --freestanding --print-ld-args -o %t.efi | %FileCheck %s
