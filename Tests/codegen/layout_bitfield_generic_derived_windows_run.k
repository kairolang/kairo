// The records of layout_bitfield_generic_derived_run.k on both Windows
// targets, run under Wine: the Microsoft bit-field layout, MinGW included.
// The plain u8 after the bit-fields starts after their whole u32 unit, where
// Itanium lets it into the unit's free bytes. The stored values are the same.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: wine, sysroot-x86_64-windows-gnu, sysroot-x86_64-windows-msvc
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/layout_bitfield_generic_derived_run.k --target=x86_64-windows-gnu -o %t/gnu.exe --cache-dir %t/g
// RUN: %wine %t/gnu.exe | %FileCheck %s
// RUN: %kairo %S/layout_bitfield_generic_derived_run.k --target=x86_64-windows-msvc -o %t/msvc.exe --cache-dir %t/m
// RUN: %wine %t/msvc.exe | %FileCheck %s
// CHECK: Gen<u8> 16 8 b=4
// CHECK-NEXT: Gen<u64> 16 8 b=4
// CHECK-NEXT: Derived 12 4 b=8
// CHECK-NEXT: Virt 16 8 b=12
// CHECK-NEXT: Opt 24
// CHECK-NEXT: values 1 100 3 1 2 200 1 1 3 6 5
