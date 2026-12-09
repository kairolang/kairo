// `@layout(c)` applies to a struct only: on a class or an enum it is
// SC143E, and on a union it is SC143E as `@layout(declared)` is there,
// since a union's fields are trivial already and all start at offset 0.
// Any word but `declared` or `c` is SC144E. A plain `@layout(c)` struct,
// an ffi one included, is silent.

@layout(c) class C { pub var a: u8 }
@layout(c) enum E { V { a: u8, b: u64 }, W }
@layout(c) union U { var a: u64; var b: u8 }
@layout(cpp) struct Bad { var a: u8 }

@layout(c) struct Ok { var a: u8; var b: u64 }
@layout(c) ffi "c" struct OkC { var a: u8; var b: u64 }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: layout_c_misuse.k:7:1: error [SC143E]: '@layout(c)' applies only to a struct: a class or an enum has no C layout
// CHECK-NEXT: fix-it:"{{.*}}layout_c_misuse.k":{7:1-7:11}:""
// CHECK-NEXT: layout_c_misuse.k:7:12: note [I900N]: the attribute is on this declaration
// CHECK: layout_c_misuse.k:8:1: error [SC143E]: '@layout(c)' applies only to a struct: a class or an enum has no C layout
// CHECK: layout_c_misuse.k:8:12: note [I900N]: the attribute is on this declaration
// CHECK: layout_c_misuse.k:9:1: error [SC143E]: '@layout' does not apply to a union: its fields all start at offset 0
// CHECK: layout_c_misuse.k:9:12: note [I900N]: the attribute is on this declaration
// CHECK: layout_c_misuse.k:10:9: error [SC144E]: '@layout' names the layout to keep, 'declared' or 'c': '@layout(declared)'
