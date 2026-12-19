// A --freestanding UEFI application that defines no @handler(crash) gets the
// os layer's: with no start code it has no system table, so the message
// goes to the first serial port and the processor stops. Here efi_main
// reads a fixed array past its end.

fn pick(i: usize) -> u8 {
    var a: [u8; 2] = [1, 2]
    return a[i]
}

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    return pick(5) as usize
}

// CHECK: index 5 is out of bounds for length 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -f %t.efi
// RUN: %kairo %s --target=x86_64-unknown-uefi --freestanding -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "length 2" | %FileCheck %s %}
