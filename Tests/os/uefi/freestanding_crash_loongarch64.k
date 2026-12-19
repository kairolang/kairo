// A --freestanding loongarch64 UEFI application that defines no
// @handler(crash) gets the os layer's: the os layer's entry keeps the
// system table, so the message goes to the firmware's console.
// Here efi_main reads a fixed array past its end.

fn pick(i: usize) -> u8 {
    var a: [u8; 2] = [1, 2]
    return a[i]
}

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    return pick(5) as usize
}

// CHECK: index 5 is out of bounds for length 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-loongarch64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %s --target=loongarch64-unknown-uefi --freestanding -o %t.efi
// RUN: %if uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.efi --until "length 2" --timeout 60 | %FileCheck %s %}
