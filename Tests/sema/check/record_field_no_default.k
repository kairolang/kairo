// A class or struct that declares no constructor holds each field with no
// initializer to its type's default: an enum with payloads, a Kairo or C++
// record with no default constructor, or an array of one, is an error at
// the record, once per field, with the initializer as fix-it. A `bool`
// field stays unset until its first read instead. Uses of the record are no
// second error. A constructor, a `const` field, a dependent field and an
// enum payload are not this rule; a nested or local record is.

ffi "c++" import "../../codegen/ctor_cxx_field_no_default.h";

enum Mode { On { level: i32 }, Off }
class Arg { pub var a: i32
    fn Arg(self, a: i32) { self.a = a } }

struct Flag { var on: bool }
class Holds { pub var m: Mode  pub var k: i32 }
struct HoldsArg { var a: Arg }
class HoldsCxx { pub var x: NoDef }
struct Bits { var b: [bool; 2] }
class <T> Gen { pub var t: T  pub var flag: bool }
struct Two { var a: bool  var b: bool }

struct Deep { var f: Flag }
class <T> GenOnly { pub var t: T }
class WithCtor { pub var on: bool
    fn WithCtor(self) { self.on = true } }
struct Fine { var on: bool = false  const k: i32 }
enum Sig { Up { on: bool }, Down }
class Outer2 { pub var n: i32
    struct In { var b: bool } }
fn local() { struct Loc { var b: bool } }

fn main() -> i32 {
    var f: Flag
    var g = Flag{on: true}
    var h = Holds()
    var d: Deep
    var gi: Gen<i32>
    var o: GenOnly<i32>
    var w = WithCtor()
    var x = Fine{k: 1}
    if f.on { return 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: record_field_no_default.k:16:7: error [SC371E]: 'Holds' declares no constructor, so field 'm' needs a default, and 'Mode' is an enum with payloads, so no variant is its default
// CHECK-NEXT: fix-it:"{{.*}}":{16:30-16:30}:" = ..."
// CHECK-NEXT: record_field_no_default.k:16:19: note [SC371N]: 'm' is declared here without an initializer; give it an initializer, or declare a constructor of 'Holds' that sets it
// CHECK: record_field_no_default.k:17:8: error [SC371E]: 'HoldsArg' declares no constructor, so field 'a' needs a default, and 'Arg' has no default constructor (declare 'fn Arg(self)')
// CHECK-NEXT: fix-it:"{{.*}}":{17:29-17:29}:" = ..."
// CHECK-NEXT: record_field_no_default.k:17:19: note [SC371N]: 'a' is declared here without an initializer; give it an initializer
// CHECK: record_field_no_default.k:18:7: error [SC371E]: 'HoldsCxx' declares no constructor, so field 'x' needs a default, and 'NoDef' has no default constructor
// CHECK-NEXT: fix-it:"{{.*}}":{18:34-18:34}:" = ..."
// CHECK-NEXT: record_field_no_default.k:18:22: note [SC371N]: 'x' is declared here without an initializer; give it an initializer, or declare a constructor of 'HoldsCxx' that sets it
// CHECK: record_field_no_default.k:42:8: error [SC179E]: 'f.on' is used before it is set
