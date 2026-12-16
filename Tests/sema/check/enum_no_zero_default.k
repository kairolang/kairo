// A closed enum with no variant of value 0 has no default value: zero is no
// variant's. A local of one, or of an array or a tuple of them, may be
// declared without an initializer and is an error to read before an
// assignment; a field of one stays unset until it is set; a constructor
// has to set it; a global and a static need an initializer. `E()`, `E{}`
// and a constructor requirement have nothing to build, wherever the enum is
// declared. An enum with a variant of value 0, wherever it stands, and an
// `@open` one keep their default.

enum Col { R = 1, G = 5, B = 7, W = 9 }
enum Neg derives i8 { Low = -1, High = 1 }
enum Zero { N, A, B }
enum Mid derives i8 { M = -1, Z = 0, P = 1 }
@open enum Open { A = 1, B = 2 }

struct Rec { var c: Col  var n: i32 }
struct Outer { var r: Rec  var k: i32 }
class <T> Box { pub var v: T }
class Empty { pub var c: Col
    fn Empty(self) { } }
class Half { pub var c: Col
    fn Half(self, n: i32) { if n > 0 { self.c = .R } } }
class Stat { static count: Col }
interface Dflt { fn Dflt(self) }

var g_col: Col
var g_rec: Rec
var g_zero: Zero

fn take(c: Col) { }
fn neg(n: Neg) { }
fn <T impl Dflt> fresh() -> T { return T() }

fn local() -> Col {
    var c: Col
    return c
}

fn matched() -> i32 {
    var c: Col
    match c {
        case .R { return 1 }
        case .G { return 2 }
        case .B { return 3 }
        case .W { return 4 }
    }
}

fn one_path(b: bool) {
    var n: Neg
    if b { n = .High }
    neg(n)
}

fn element() {
    var a: [Col; 3]
    take(a[0])
}

fn runtime(n: usize) {
    var a: [Col; n]
    take(a[0])
}

fn tuple() {
    var t: (Col, i32)
    take(t.0)
}

fn field() {
    var r: Rec
    take(r.c)
}

fn braces() {
    var r = Rec{}
    take(r.c)
}

fn whole() -> Rec {
    return Rec{}
}

fn nested() {
    var o: Outer
    take(o.r.c)
}

fn instance() {
    var b: Box<Col>
    take(b.v)
}

eval fn folded() -> i32 {
    var c: Col
    c = .R
    return 1
}

fn called() {
    var a = Col()
    var b = Late()
    var c = Col{}
    var d = Late{}
}

fn required() {
    var a = fresh<Col>()
    var b = fresh<Zero>()
}

fn fine(b: bool) {
    var c: Col
    if b { c = .R } else { c = .W }
    take(c)
    var r: Rec
    r.c = .G
    take(r.c)
    var never: Col
    var z: Zero
    var m: Mid
    var o: Open
    var n: Col?
    var zs: [Zero; 2]
    var t: (Mid, Open)
    var bz = Box<Zero>{}
    var z2 = Zero()
    var z3 = Zero{}
    if z == Zero::N && m == Mid::Z && zs[1] == Zero::N && n == null { z = bz.v }
    if (o as u32) == 0 && t.0 == Mid::Z { z = z2 }
    z = z3
}

enum Late derives u8 { A = 3, B = 4 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: enum_no_zero_default.k:20:8: error [SC173E]: constructor of 'Empty' does not initialize field 'c', and 'Col' is an enum with no variant of value 0, so no variant is its default
// CHECK: enum_no_zero_default.k:22:8: error [SC173E]: field 'c' is not initialized on every path through the constructor of 'Half', and 'Col' is an enum with no variant of value 0, so no variant is its default
// CHECK: enum_no_zero_default.k:23:14: error [SC179E]: static field 'count' is declared without an initializer, and 'Col' is an enum with no variant of value 0, so no variant is its default; Kairo has no uninitialized variables
// CHECK: enum_no_zero_default.k:26:1: error [SC179E]: 'g_col' is declared without an initializer, and 'Col' is an enum with no variant of value 0, so no variant is its default; Kairo has no uninitialized variables
// CHECK: enum_no_zero_default.k:27:1: error [SC179E]: 'g_rec' is declared without an initializer, and 'Rec' has no default constructor: the implicit one cannot build field 'c', which has no initializer ('Col' is an enum with no variant of value 0, so no variant is its default); Kairo has no uninitialized variables
// CHECK: enum_no_zero_default.k:36:12: error [SC179E]: 'c' is used before it is initialized
// CHECK: enum_no_zero_default.k:35:9: note [SC179N]: 'c' is declared here without an initializer, and 'Col' is an enum with no variant of value 0, so no variant is its default; assign it on every path before this use, or initialize it here
// CHECK: enum_no_zero_default.k:41:11: error [SC179E]: 'c' is used before it is initialized
// CHECK: enum_no_zero_default.k:52:9: error [SC179E]: 'n' is used before it is initialized on every path
// CHECK: enum_no_zero_default.k:50:9: note [SC179N]: 'n' is declared here without an initializer, and 'Neg' is an enum with no variant of value 0, so no variant is its default; assign it on every path before this use, or initialize it here
// CHECK: enum_no_zero_default.k:57:10: error [SC179E]: 'a' is used before it is initialized
// CHECK: enum_no_zero_default.k:62:10: error [SC179E]: 'a' is used before it is initialized
// CHECK: enum_no_zero_default.k:67:10: error [SC179E]: 't' is used before it is initialized
// CHECK: enum_no_zero_default.k:66:9: note [SC179N]: 't' is declared here without an initializer, and element 0 of '(Col, i32)' has no default ('Col' is an enum with no variant of value 0, so no variant is its default); assign it on every path before this use, or initialize it here
// CHECK: enum_no_zero_default.k:72:10: error [SC179E]: 'r.c' is used before it is set
// CHECK: enum_no_zero_default.k:71:9: note [SC179N]: 'r.c' is left unset here, and 'Col' is an enum with no variant of value 0, so no variant is its default; set it on every path before this use
// CHECK: enum_no_zero_default.k:77:10: error [SC179E]: 'r.c' is used before it is set
// CHECK: enum_no_zero_default.k:81:12: error [SC179E]: this 'Rec' is used before its field 'c' is set, and 'Col' is an enum with no variant of value 0, so no variant is its default; give 'c' a value here, or build the value in a local and set 'c' before using it
// CHECK: enum_no_zero_default.k:86:10: error [SC179E]: 'o.r.c' is used before it is set
// CHECK: enum_no_zero_default.k:91:10: error [SC179E]: 'b.v' is used before it is set
// CHECK: enum_no_zero_default.k:95:5: error [SC179E]: 'c' is declared without an initializer, and 'Col' is an enum with no variant of value 0, so no variant is its default; Kairo has no uninitialized variables
// CHECK: enum_no_zero_default.k:101:13: error [SC250E]: 'Col()' cannot be called: 'Col' is an enum with no variant of value 0, so no variant is its default
// CHECK: enum_no_zero_default.k:102:13: error [SC250E]: 'Late()' cannot be called: 'Late' is an enum with no variant of value 0, so no variant is its default
// CHECK: enum_no_zero_default.k:103:13: error [SC088E]: 'Col' cannot be built from empty braces, and 'Col' is an enum with no variant of value 0, so no variant is its default
// CHECK: enum_no_zero_default.k:104:13: error [SC088E]: 'Late' cannot be built from empty braces, and 'Late' is an enum with no variant of value 0, so no variant is its default
// CHECK: enum_no_zero_default.k:108:13: error [SC162E]: 'Col' does not conform to 'Dflt': no constructor 'Col()'
