// `@layout(c)` says a struct is plain data as a C header declares it: its
// fields stay in declared order and every field is trivial, copied and
// destroyed as bytes. A field whose type runs code to copy or destroy
// (a string, a vector, a map, a class with `op finally`, a struct or an
// enum holding one, an array or a nullable of one) is SC397E at the
// field, with a note at the attribute, and so is a field of a generic
// parameter's type, as no instance is known where the attribute is written.
// Nested records: layout_c_nested.k. Where it may go: layout_c_misuse.k.

enum Color { Red, Green }
struct Inner { var a: u8; var b: u64 }
struct Holds { var s: string }

class Owner {
    pub var n: i32 = 0
    @move fn Owner(self, other: Self) = default
    fn Owner(self) = default
    fn op finally(self) { }
}

enum Tagged {
    Text { s: string },
    Empty,
}

// Plain data: nothing to report.
@layout(c) struct Timespec { var sec: i64; var nsec: i64 }

@layout(c)
struct Mixed {
    var tag:   u8
    var p:     *i32?
    var arr:   [u16; 3]
    var inner: Inner
    var f:     f64
    var c:     Color
    var o:     i32?
}

@layout(c) struct <T> Gen { var v: T; var n: u8 }

@layout(c) struct S1 { var id: u32; var name: string }
@layout(c) struct S2 { var xs: [i32] }
@layout(c) struct S3 { var m: {i32: i32} }
@layout(c) struct S4 { var o: Owner }
@layout(c) struct S5 { var h: Holds }
@layout(c) struct S6 { var t: Tagged = Tagged::Empty }
@layout(c) struct S7 { var arr: [string; 2] }
@layout(c) struct S8 { var o: Owner? }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: layout_c.k:40:36: error [SC397E]: field 'v' of 'Gen' has a type only an instance knows, and '@layout(c)' asserts plain data where it is written
// CHECK-NEXT: layout_c.k:40:1: note [SC397N]: 'Gen' is marked '@layout(c)' here
// CHECK: layout_c.k:42:47: error [SC397E]: field 'name' of 'S1' is not trivial: copying or destroying its type runs code, and '@layout(c)' keeps only plain data
// CHECK-NEXT: layout_c.k:42:1: note [SC397N]: 'S1' is marked '@layout(c)' here; '@layout(declared)' keeps declared order with any fields
// CHECK: layout_c.k:43:32: error [SC397E]: field 'xs' of 'S2' is not trivial
// CHECK: layout_c.k:43:1: note [SC397N]: 'S2' is marked '@layout(c)' here
// CHECK: layout_c.k:44:31: error [SC397E]: field 'm' of 'S3' is not trivial
// CHECK: layout_c.k:44:1: note [SC397N]
// CHECK: layout_c.k:45:31: error [SC397E]: field 'o' of 'S4' is not trivial
// CHECK: layout_c.k:45:1: note [SC397N]
// CHECK: layout_c.k:46:31: error [SC397E]: field 'h' of 'S5' is not trivial
// CHECK: layout_c.k:46:1: note [SC397N]
// CHECK: layout_c.k:47:31: error [SC397E]: field 't' of 'S6' is not trivial
// CHECK: layout_c.k:47:1: note [SC397N]
// CHECK: layout_c.k:48:33: error [SC397E]: field 'arr' of 'S7' is not trivial
// CHECK: layout_c.k:48:1: note [SC397N]
// CHECK: layout_c.k:49:31: error [SC397E]: field 'o' of 'S8' is not trivial
// CHECK: layout_c.k:49:1: note [SC397N]

// The code is explained.
// RUN: %kairo --explain SC397E | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: a '@layout(c)' struct has a field that is not trivial
