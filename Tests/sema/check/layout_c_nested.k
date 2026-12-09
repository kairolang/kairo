// `@layout(c)` keeps the C layout at every depth, and SC394E looks through
// fields the same way: a struct or class held by value, directly, in a
// fixed array or in a `?`, that the compiler stores in another order than
// declared, makes the record that holds it unreadable to C. Each is refused,
// with a fix-it putting `@layout(declared)` on the reordered record and a
// note at it. A pointer field is only an address and is not followed.

struct Inner { var a: u8; var b: u64; var c: u8 }
class PlainC { var a: u8; var b: u64; var c: u8 }
@layout(declared) struct Kept { var a: u8; var b: u64; var c: u8 }

@layout(c) struct Outer { var x: u32; var i: Inner }
@layout(c) struct HasClass { var p: PlainC }
@layout(c) struct InArray { var xs: [Inner; 2] }
@layout(c) struct ByPointer { var p: *Inner; var n: u32 }
@layout(c) struct Fine { var k: Kept; var n: u32 }

struct Wrap { var i: Inner }
struct Deep { var w: Wrap }
struct Pointing { var p: *Inner }

ffi "c" {
    fn take_inner(o: *Inner)
    fn take_wrap(o: *Wrap)
    fn take_deep(o: Deep)
    fn take_pointing(o: *Pointing)
    fn take_fine(o: Fine)
    fn take_outer(o: *Outer)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: layout_c_nested.k:12:46: error [SC397E]: field 'i' of 'Outer' holds 'Inner', which stores its fields in another order than it declares them, and '@layout(c)' keeps the C layout at every depth
// CHECK-NEXT: fix-it:"{{.*}}layout_c_nested.k":{8:1-8:1}:"@layout(declared) "
// CHECK-NEXT: layout_c_nested.k:12:1: note [SC397N]: 'Outer' is marked '@layout(c)' here
// CHECK: layout_c_nested.k:13:37: error [SC397E]: field 'p' of 'HasClass' holds 'PlainC', which stores its fields in another order
// CHECK-NEXT: fix-it:"{{.*}}layout_c_nested.k":{9:1-9:1}:"@layout(declared) "
// CHECK: layout_c_nested.k:14:37: error [SC397E]: field 'xs' of 'InArray' holds 'Inner'
// CHECK: layout_c_nested.k:23:22: error [SC394E]: 'Inner' stores its fields in another order than it declares them, so it cannot cross an 'ffi "c"' signature
// CHECK: layout_c_nested.k:24:21: error [SC394E]: 'Wrap' holds 'Inner', which stores its fields in another order than it declares them, so 'Wrap' cannot cross an 'ffi "c"' signature: C reads them in declared order
// CHECK-NEXT: fix-it:"{{.*}}layout_c_nested.k":{8:1-8:1}:"@layout(declared) "
// CHECK-NEXT: layout_c_nested.k:8:8: note [SC394N]: 'Inner' is declared here, and its fields are reordered to leave less padding
// CHECK: layout_c_nested.k:25:21: error [SC394E]: 'Deep' holds 'Inner'
// CHECK: layout_c_nested.k:28:22: error [SC394E]: 'Outer' holds 'Inner'
