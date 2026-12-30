// A tuple has a default only when each element has one. A record that leaves a
// field unset has none there, as in an array: delayed init follows the fields
// of a record a local holds, and none inside a tuple. A tuple local that is
// assigned as a whole before it is used is built by that assignment

struct Part {
    var ok: bool
    var n:  i32  = 2
}

struct Holder {
    var t: (Part, i32)
}

class <T> Box {
    var t: (T, i32)
}

fn read() -> i32 {
    var t: (Part, i32)
    return t.1
}

fn instance() -> i32 {
    var b: Box<Part>
    return b.t.1
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: tuple_unset_field_no_default.k:11:8: error [SC371E]: 'Holder' declares no constructor, so field 't' needs a default, and element 0 of '(Part, i32)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// CHECK-NEXT: fix-it:{{.*}}:{12:23-12:23}:" = ..."
// CHECK: tuple_unset_field_no_default.k:12:5: note [SC371N]: 't' is declared here without an initializer; give it an initializer
// CHECK: tuple_unset_field_no_default.k:21:12: error [SC179E]: 't' is used before it is initialized
// CHECK-NEXT: fix-it:{{.*}}:{20:23-20:23}:" = ..."
// CHECK: tuple_unset_field_no_default.k:20:9: note [SC179N]: 't' is declared here without an initializer, and element 0 of '(Part, i32)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false)); assign it on every path before this use, or initialize it here
// CHECK: tuple_unset_field_no_default.k:26:12: error [SC179E]: 'b' is used before it is initialized
// CHECK-NEXT: fix-it:{{.*}}:{25:21-25:21}:" = ..."
// CHECK: tuple_unset_field_no_default.k:25:9: note [SC179N]: 'b' is declared here without an initializer, and 'Box<Part>' has no default constructor: the implicit one cannot build field 't', which has no initializer (element 0 of '(Part, i32)' has no default ('Part' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))); assign it on every path before this use, or initialize it here
