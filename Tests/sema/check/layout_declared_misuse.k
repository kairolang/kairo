// `@layout(declared)` keeps the fields of a class, a struct or an enum
// with payloads in declared order, and is refused anywhere else: a union
// has one offset for every field, a plain enum has no fields, and a
// function, a field and a variable have no layout of their own (SC143E).
// It takes one argument, the word `declared` (SC144E). On a record with
// ffi linkage it changes nothing and is warned (SC001W). Written as it
// must be, it is silent.

@layout(declared) union U { var a: u64; var b: u8 }
@layout(declared) enum Plain { A, B }
@layout(declared) fn f() { }
struct S { @layout(declared) var a: u64; var b: u8 }

@layout struct NoArg { var a: u64; var b: u8 }
@layout(packed) struct Other { var a: u64; var b: u8 }
@layout(declared, declared) struct Two { var a: u64; var b: u8 }
@layout("declared") struct Str { var a: u64; var b: u8 }
@layout(16) struct Num { var a: u64; var b: u8 }

@layout(declared) ffi "c" struct CRec { var a: u64; var b: u8 }

fn g() -> i32 {
    @layout(declared) var x = 1
    return x
}

// As it must be written: nothing to report.
@layout(declared) struct Ok { var a: u64; var b: u8 }
@layout(declared) class OkClass { pub var a: u64; pub var b: u8 }

@layout(declared)
enum OkEnum {
    V { y: u8, x: u64 },
    W,
}

@layout(declared) @packed struct OkPacked { var a: u8; var b: u64 }
@layout(declared) struct <T> OkGen { var a: T; var b: u8 }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: layout_declared_misuse.k:9:1: error [SC143E]: '@layout' does not apply to a union: its fields all start at offset 0
// CHECK: layout_declared_misuse.k:9:19: note [I900N]: the attribute is on this declaration
// CHECK: layout_declared_misuse.k:10:1: error [SC143E]: '@layout' applies only to a class, a struct or an enum with payloads
// CHECK: layout_declared_misuse.k:10:19: note [I900N]: the attribute is on this declaration
// CHECK: layout_declared_misuse.k:11:1: error [SC143E]: '@layout' applies only to a class, a struct or an enum with payloads
// CHECK: layout_declared_misuse.k:12:12: error [SC143E]: '@layout' applies only to a class, a struct or an enum with payloads
// CHECK: layout_declared_misuse.k:14:1: error [SC144E]: '@layout' names the layout to keep, and 'declared' is the only one: '@layout(declared)'
// CHECK: layout_declared_misuse.k:15:9: error [SC144E]: '@layout' names the layout to keep, and 'declared' is the only one: '@layout(declared)'
// CHECK: layout_declared_misuse.k:16:1: error [SC144E]: '@layout' names the layout to keep, and 'declared' is the only one: '@layout(declared)'
// CHECK: layout_declared_misuse.k:17:9: error [SC144E]: '@layout' names the layout to keep, and 'declared' is the only one: '@layout(declared)'
// CHECK: layout_declared_misuse.k:18:9: error [SC144E]: '@layout' names the layout to keep, and 'declared' is the only one: '@layout(declared)'
// CHECK: layout_declared_misuse.k:20:1: warning [SC001W]: '@layout' has no effect on a record with ffi linkage: its fields are stored in declared order already
// CHECK: layout_declared_misuse.k:20:{{[0-9]+}}: note [I900N]: the record is declared with ffi linkage
// CHECK: layout_declared_misuse.k:23:5: error [SC143E]: '@layout' applies only to a class, a struct or an enum with payloads

// The attribute is listed with the others.
// RUN: %kairo --explain OPT003W | %FileCheck %s --check-prefix=EXPLAIN
// EXPLAIN: @layout(declared)
