// A shift whose count is a range loop's binder keeps its mask when the body
// can change the binder, or when the range's last value plus one is past
// u64, so no count is taken as below the width.

import std::io::println

extend i32 {
    fn bump(self) { self = 100 }
}

interface Up {
    fn up(self)
}

extend i32 impl Up {
    fn up(self) { self += 90 }
}

@no_inline
fn method(x: u32) -> u32 {
    var s: u32 = 0
    for i in 0..32 {
        i.bump()
        s ^= x << i
        s += 1
    }

    return s
}

@no_inline
fn requirement(x: u32) -> u32 {
    var s: u32 = 0
    for i in 0..32 {
        i.up()
        s ^= x << i
        s += 1
    }

    return s
}

/// The counts past the width that shift 1 to 1: `i` 64 alone, the count
/// taken modulo 64.
@no_inline
fn last_u64(x: u64) -> u32 {
    var n: u32 = 0
    for i in 0u64..=0xFFFF_FFFF_FFFF_FFFFu64 {
        if i > 70u64 { break }
        if x << i == 1u64 && i >= 64u64 { n += 1 }
    }

    return n
}

@no_inline
fn last_u128(x: u128) -> u32 {
    var n: u32 = 0
    for i in 0u128..=0xFFFF_FFFF_FFFF_FFFFu128 {
        if i > 140u128 { break }
        if x << i == 1u128 && i >= 128u128 { n += 1 }
    }

    return n
}

fn main() -> i32 {
    println(f"method {method(3u32)}")
    println(f"requirement {requirement(3u32)}")
    println(f"u64 {last_u64(1u64)}")
    println(f"u128 {last_u128(1u128)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.ll
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: method 32
// CHECK-NEXT: requirement 29
// CHECK-NEXT: u64 1
// CHECK-NEXT: u128 1
//
// An x86 or AArch64 shift applies the mask itself, so the instruction is
// checked too.
// RUN: %kairo %s -O0 --emit=llvm-ir -o %t.ll --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=IR < %t.ll
// IR-LABEL: define {{.*}}method{{.*}}(
// IR: and i32 {{.*}}, 31
// IR-LABEL: define {{.*}}requirement{{.*}}(
// IR: and i32 {{.*}}, 31
// IR-LABEL: define {{.*}}last_u64{{.*}}(
// IR: and i64 {{.*}}, 63
// IR-LABEL: define {{.*}}last_u128{{.*}}(
// IR: and i128 {{.*}}, 127
