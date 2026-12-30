// Nothing can set a `const` field after the braces that build its record, so
// braces that leave one out are SC371E when its type has no default or no
// value to assume: a safe pointer, a `bool`, a mask, a closed enum with no
// variant of value 0, an enum with payloads, a record with no default
// constructor, or an array of one. A `var` field of such a type may stay
// unset instead, up to its first read. A struct's own constructor does not
// run for braces, and a generic struct is judged at each instance.

ffi "c++" import "const_field_left_out_of_braces.h";

enum Level { Low = 1, High = 2 }
enum Plain { None, Some }
enum Mode { On { level: i32 }, Off }
class Arg {
    pub var a: i32
    fn Arg(self, a: i32) { self.a = a }
}
struct Inner { var on: bool }
class Ready {
    pub var a: i32
    fn Ready(self) { self.a = 4 }
}

struct Safe { const f: *i32  var x: i32 }
struct Flag { const f: bool  var x: i32 }
struct Lanes { const f: __builtin_m32x4  var x: i32 }
struct Closed { const f: Level  var x: i32 }
struct Payload { const f: Mode  var x: i32 }
struct Record { const f: Arg  var x: i32 }
struct Foreign { const f: NoDef  var x: i32 }
struct Nested { const f: Inner  var x: i32 }
struct Flags { const f: [bool; 2]  var x: i32 }
struct Pointers { const f: [*i32; 2]  var x: i32 }
struct Modes { const f: [Mode; 2]  var x: i32 }
struct <T> Box { const f: T  var x: i32 }
struct Built {
    const f: bool
    var x: i32
    fn Built(self) { self.f = true }
}
struct Free { const p: *i32?  const r: Ready  const e: Plain  var on: bool  var x: i32 }

fn refused() {
    var v0 = Safe { x: 1 }
    var v1 = Flag { x: 1 }
    var v2 = Lanes { x: 1 }
    var v3 = Closed { x: 1 }
    var v4 = Payload { x: 1 }
    var v5 = Record { x: 1 }
    var v6 = Foreign { x: 1 }
    var v7 = Nested { x: 1 }
    var v8 = Flags { x: 1 }
    var v9 = Pointers { x: 1 }
    var v10 = Modes { x: 1 }
    var b1 = Box<bool> { x: 1 }
    var b2 = Built { x: 1 }
    var b3 = Flag {}
    var b4: Flag = { .x: 1 }
}

fn accepted(p: *i32) -> i32 {
    var a = Safe { f: p, x: 1 }
    var b = Free { x: 1 }
    var c = Box<i32?> { x: 1 }
    var d = Box<Ready> { x: 1 }
    return a.x + b.x + c.x + d.x
}

fn main() -> i32 { return 0 }

// A `const` number may be left out of the braces, and so may a `const` record
// whose fields are such numbers. A part with no default is refused at any depth.
struct Number { const n: i32  var x: i32 }
struct Version { const major: i32  const minor: i32 }
struct Release { const v: Version  var x: i32 }
struct Outer { const r: Release  var x: i32 }
struct Leaf { const n: i32  const p: *i32 }
struct Middle { const n: i32  const q: Leaf }
struct Deep { const f: Middle  var x: i32 }
struct Moded { const n: i32  const m: Mode }
struct Row { const f: [Moded; 2]  var x: i32 }
struct <T> In { const v: T }
struct <T> Out { const f: In<T>  var x: i32 }

fn numbers() -> i32 {
    var a = Number { x: 1 }
    var b = Release { x: 1 }
    var c = Outer { x: 1 }
    var d = Out<i32> { x: 1 }
    return a.x + b.x + c.x + d.x
}

fn nested() {
    var a = Deep { x: 1 }
    var b = Row { x: 1 }
    var c = Out<bool> { x: 1 }
}

struct Pair { const b: bool  const c: bool }

// Each fix-it of empty braces is right alone, and so are both together.
fn empty() {
    var a = Pair {}
}

// A C++ record inside a left-out `const` field is C++'s to judge: `{}` builds
// an aggregate of `const` numbers, whose default constructor is deleted, at
// any depth, and none with a reference or a part whose constructor is private.
struct CxxIn { const c: CxxNumber  var z: i32 }
struct A0 { const f: CxxNumber  var x: i32 }
struct A1 { const f: CxxOuter  var x: i32 }
struct A2 { const f: CxxIn  var x: i32 }
struct A3 { const f: [CxxNumber; 2]  var x: i32 }
struct A4 { const f: CxxRow  var x: i32 }
struct A5 { const f: CxxDerived  var x: i32 }
struct A6 { const f: CxxBox<i32>  var x: i32 }
struct R0 { const f: CxxHidden  var x: i32 }
struct R1 { const f: CxxHolds  var x: i32 }
struct R2 { const f: CxxBound  var x: i32 }

fn foreign() -> i32 {
    var a0 = A0 { x: 1 }
    var a1 = A1 { x: 1 }
    var a2 = A2 { x: 1 }
    var a3 = A3 { x: 1 }
    var a4 = A4 { x: 1 }
    var a5 = A5 { x: 1 }
    var a6 = A6 { x: 1 }
    return a0.x + a1.x + a2.x + a3.x + a4.x + a5.x + a6.x
}

fn foreign_refused() {
    var r0 = R0 { x: 1 }
    var r1 = R1 { x: 1 }
    var r2 = R2 { x: 1 }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=100 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: const_field_left_out_of_braces.k:44:14: error [SC371E]: this initializer leaves out field 'f' of 'Safe', which then needs a default, and '*i32' is a safe pointer, which is never null, so it has no default
// CHECK-NEXT: fix-it:"{{.*}}":{44:25-44:25}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:24:15: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:45:14: error [SC371E]: this initializer leaves out field 'f' of 'Flag', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{45:25-45:25}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:25:15: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:46:14: error [SC371E]: this initializer leaves out field 'f' of 'Lanes', which then needs a default, and '__builtin_m32x4' has no zero state: each lane is true or false, as a 'bool' is
// CHECK-NEXT: fix-it:"{{.*}}":{46:26-46:26}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:26:16: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:47:14: error [SC371E]: this initializer leaves out field 'f' of 'Closed', which then needs a default, and 'Level' is an enum with no variant of value 0, so no variant is its default
// CHECK-NEXT: fix-it:"{{.*}}":{47:27-47:27}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:27:17: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:48:14: error [SC371E]: this initializer leaves out field 'f' of 'Payload', which then needs a default, and 'Mode' is an enum with payloads, so no variant is its default
// CHECK-NEXT: fix-it:"{{.*}}":{48:28-48:28}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:28:18: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:49:14: error [SC371E]: this initializer leaves out field 'f' of 'Record', which then needs a default, and 'Arg' has no default constructor (declare 'fn Arg(self)')
// CHECK-NEXT: fix-it:"{{.*}}":{49:27-49:27}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:29:17: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:50:14: error [SC371E]: this initializer leaves out field 'f' of 'Foreign', which then needs a default, and 'NoDef' has no default constructor
// CHECK-NEXT: fix-it:"{{.*}}":{50:28-50:28}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:30:18: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:51:14: error [SC371E]: this initializer leaves out field 'f' of 'Nested', which then needs a default, and 'Inner' has no default constructor: the implicit one cannot build field 'on', which has no initializer ('bool' has no zero state: a default would have to guess true or false)
// CHECK-NEXT: fix-it:"{{.*}}":{51:27-51:27}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:31:17: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:52:14: error [SC371E]: this initializer leaves out field 'f' of 'Flags', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{52:26-52:26}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:32:16: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:53:14: error [SC371E]: this initializer leaves out field 'f' of 'Pointers', which then needs a default, and '*i32' is a safe pointer, which is never null, so it has no default
// CHECK-NEXT: fix-it:"{{.*}}":{53:29-53:29}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:33:19: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:54:15: error [SC371E]: this initializer leaves out field 'f' of 'Modes', which then needs a default, and 'Mode' is an enum with payloads, so no variant is its default
// CHECK-NEXT: fix-it:"{{.*}}":{54:27-54:27}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:34:16: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:55:14: error [SC371E]: this initializer leaves out field 'f' of 'Box<bool>', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{55:30-55:30}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:35:18: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:56:14: error [SC371E]: this initializer leaves out field 'f' of 'Built', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{56:26-56:26}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:37:5: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:57:14: error [SC371E]: this initializer leaves out field 'f' of 'Flag', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{57:20-57:20}:"f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:25:15: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:58:20: error [SC371E]: this initializer leaves out field 'f' of 'Flag', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{58:27-58:27}:", .f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:25:15: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:94:13: error [SC371E]: this initializer leaves out field 'f' of 'Deep', which then needs a default, and 'Middle' has no default constructor: the implicit one cannot build field 'q', which has no initializer ('Leaf' has no default constructor: the implicit one cannot build field 'p', which has no initializer ('*i32' is a safe pointer, which is never null, so it has no default))
// CHECK-NEXT: fix-it:"{{.*}}":{94:24-94:24}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:79:15: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:95:13: error [SC371E]: this initializer leaves out field 'f' of 'Row', which then needs a default, and 'Moded' has no default constructor: the implicit one cannot build field 'm', which has no initializer ('Mode' is an enum with payloads, so no variant is its default)
// CHECK-NEXT: fix-it:"{{.*}}":{95:23-95:23}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:81:14: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:96:13: error [SC371E]: this initializer leaves out field 'f' of 'Out<bool>', which then needs a default, and 'In<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false)
// CHECK-NEXT: fix-it:"{{.*}}":{96:29-96:29}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:83:18: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:103:13: error [SC371E]: this initializer leaves out field 'b' of 'Pair', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{103:19-103:19}:"b: ..., "
// CHECK-NEXT: const_field_left_out_of_braces.k:99:15: note [SC371N]: 'b' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:103:13: error [SC371E]: this initializer leaves out field 'c' of 'Pair', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK-NEXT: fix-it:"{{.*}}":{103:19-103:19}:"c: ..., "
// CHECK-NEXT: const_field_left_out_of_braces.k:99:30: note [SC371N]: 'c' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:133:14: error [SC371E]: this initializer leaves out field 'f' of 'R0', which then needs a default, and 'CxxHidden' has no default constructor
// CHECK-NEXT: fix-it:"{{.*}}":{133:23-133:23}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:117:13: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:134:14: error [SC371E]: this initializer leaves out field 'f' of 'R1', which then needs a default, and 'CxxHolds' has no default constructor
// CHECK-NEXT: fix-it:"{{.*}}":{134:23-134:23}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:118:13: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
// CHECK: const_field_left_out_of_braces.k:135:14: error [SC371E]: this initializer leaves out field 'f' of 'R2', which then needs a default, and 'CxxBound' has no default constructor
// CHECK-NEXT: fix-it:"{{.*}}":{135:23-135:23}:", f: ..."
// CHECK-NEXT: const_field_left_out_of_braces.k:119:13: note [SC371N]: 'f' is declared here without an initializer; give it a value in the braces
