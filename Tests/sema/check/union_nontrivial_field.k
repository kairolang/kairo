// A union field must be trivially copyable: a union does not track which
// field is live, so nothing could copy or destroy one that runs code. A
// field whose type owns memory or has a destructor is an error at the
// declaration, whether or not a value of the union is ever made.

struct Named { var s: string }
struct Plain { var a: i32; var b: f64 }
enum Color { Red, Green }

union Bad {
    var n: i32
    var text: string
    var list: [i32]
    var named: Named
}

union Good {
    var a: i64
    var f: f32
    var flag: bool
    var c: char
    var p: *i32
    var q: *i32?
    var bytes: [u8; 8]
    var plain: Plain
    var color: Color
}

union Outer {
    var g: Good
    var raw: u64
}

fn main() -> i32 {
    var o = Outer { raw: 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: union_nontrivial_field.k:12:15: error [SC001E]: field 'text' of union 'Bad' has type 'string', which is not trivially copyable: copying or destroying it runs code, and a union does not track which field is live; an enum with payloads does
// CHECK-DAG: union_nontrivial_field.k:13:15: error [SC001E]: field 'list' of union 'Bad' has type '[i32]', which is not trivially copyable
// CHECK-DAG: union_nontrivial_field.k:14:16: error [SC001E]: field 'named' of union 'Bad' has type 'Named', which is not trivially copyable
// CHECK-DAG: union_nontrivial_field.k:6:1: note [I900N]: 'Named' is declared here
