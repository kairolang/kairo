// The record printer renders `@overlap`, written or added by the lowering
// to every field the layout overlaps, as the target's no-unique-address
// attribute on the field's member; a field without it is printed as its
// type. Under the MSVC ABI the attribute is MSVC's own spelling.
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: { %kairo %s --type-check-only --print-cxx 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --type-check-only --print-cxx --target x86_64-windows-msvc 2>&1 || true; } | %FileCheck %s --check-prefix=MSVC

struct Marker { }

// CHECK: struct Written {
// CHECK-NEXT: {{\[\[}}no_unique_address{{\]\]}}::__kairo_zf<{{.*}}::Marker, 0, Written> m;
// CHECK-NEXT: unsigned char x {
// MSVC: struct Written {
// MSVC-NEXT: {{\[\[}}msvc::no_unique_address{{\]\]}}::__kairo_zf<{{.*}}::Marker, 0, Written> m;
struct Written { @overlap var m: Marker; var x: u8 }

// CHECK: struct Stamped {
// CHECK-NEXT: {{\[\[}}no_unique_address{{\]\]}}::__kairo_zf<{{.*}}::Marker, 0, Stamped> m;
// CHECK-NEXT: unsigned char x {
struct Stamped { var m: Marker; var x: u8 }

// CHECK: template<class T> struct G {
// CHECK-NEXT: unsigned char x {
// CHECK-NEXT: };
// CHECK-NEXT: {{\[\[}}no_unique_address{{\]\]}}::__kairo_m<T, 1, G> t {
struct <T> G { var x: u8; var t: T }

fn main() -> i32 {
    var a = Written { m: Marker {}, x: 0 }
    var b = Stamped { m: Marker {}, x: 0 }
    var g = G<u8> { x: 0, t: 0 }
    return (a.x + b.x + g.x) as i32
}
