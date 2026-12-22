// On Darwin size_t is `unsigned long` and u64 is `unsigned long long`, two C++
// types, so `usize` is not folded into `u64` there. The debug info still names
// a `usize` by its Kairo name, wherever the C++ type of it is written: as the
// element of a `[usize]` and as a member type. `[u64]` stays `[u64]`.
fn sizes(n: usize) -> usize {
    var v_sizes: [usize] = [n, n]
    var v_widths: [u64] = [1, 2]
    var v_signed: [isize] = [3, 4]
    return v_sizes.size() + v_widths.size() + v_signed.size()
}

fn main() -> i32 {
    return sizes(2) as i32
}

// --- lit wiring ---
// REQUIRES: sysroot-x86_64-macosx
// REQUIRES: dwarfdump
// RUN: rm -f %t.o
// RUN: %kairo -c -g -O0 %s --target=x86_64-apple-macosx10.15 -o %t.o --cache-dir %t.cache
// RUN: %dwarfdump --regex --name='^v_' %t.o | grep -E 'DW_TAG_variable|DW_AT_(name|type)' | %FileCheck %s --check-prefix=VAR
// VAR:      DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_sizes")
// VAR-NEXT: DW_AT_type{{.*}} "[usize]")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_widths")
// VAR-NEXT: DW_AT_type{{.*}} "[u64]")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_signed")
// VAR-NEXT: DW_AT_type{{.*}} "[isize]")
//
// The base type `unsigned long` carries the Kairo name too.
// RUN: %dwarfdump --name=usize %t.o | %FileCheck %s --check-prefix=BASE
// BASE:      DW_TAG_base_type
// BASE-NEXT: DW_AT_name{{.*}}("usize")
