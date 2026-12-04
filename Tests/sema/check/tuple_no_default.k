// A tuple has a default only when every element has one, and it is judged
// as any other instance of a record that declares no constructor: by its
// elements. `(bool, i32)`, `(Arg, i32)` (Arg has no default constructor)
// and `((bool, i32), i32)` have none, and the error names the element. A
// field, a static, an array element, a generic argument or a base of such
// a type that nothing initializes is an error, as for `bool`. A local of
// such a type is built by its first whole assignment (delayed
// initialization): assigned on every path it is accepted, and a read on a
// path that has not assigned it is an error at the read. A tuple whose
// elements all have a default (numbers, nullables) needs no initializer.

class <T> Box { pub var v: T }
class Arg { pub var n: i32
    fn Arg(self, n: i32) { self.n = n } }

struct Pair { var t: (bool, i32) }
struct HoldsArg { var u: (Arg, i32) }
struct Nested { var n: ((bool, i32), i32) }
struct Arr { var a: [(bool, i32); 2] }
struct HoldsBox { var b: Box<(bool, i32)> }
class Kid derives Box<(bool, i32)> { }
class Stat { pub static s: (bool, i32) }
struct Fine { var t: (i32, f64)  var o: (bool?, i32)  var b: Box<(i32, i32)> }

fn both(c: bool) -> i32 {
    var t: (bool, i32)
    if c { t = (true, 1) } else { t = (false, 2) }
    return t.1
}

fn others() -> i32 {
    var u: (Arg, i32)
    u = (Arg(1), 2)
    var n: ((bool, i32), i32)
    n = ((true, 1), 2)
    var b: Box<(bool, i32)>
    b = Box<(bool, i32)>{ v: (false, 3) }
    return u.1 + n.1 + b.v.1
}

fn one_branch(c: bool) -> i32 {
    var t: (bool, i32)
    if c { t = (true, 1) }
    return t.1
}

fn defaults() -> i32 {
    var t: (i32, f64)
    var o: (bool?, i32)
    return t.0 + o.1
}

fn main() -> i32 { return both(true) + others() + one_branch(true) + defaults() }

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: tuple_no_default.k:16:8: error [SC371E]: 'Pair' declares no constructor, so field 't' needs a default, and element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false)
// CHECK: tuple_no_default.k:16:{{[0-9]+}}: note [SC371N]: 't' is declared here without an initializer; give it an initializer
// CHECK: tuple_no_default.k:17:8: error [SC371E]: 'HoldsArg' declares no constructor, so field 'u' needs a default, and element 0 of '(Arg, i32)' has no default ('Arg' has no default constructor (declare 'fn Arg(self)'))
// CHECK: tuple_no_default.k:18:8: error [SC371E]: 'Nested' declares no constructor, so field 'n' needs a default, and element 0 of '((bool, i32), i32)' has no default (element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false))
// CHECK: tuple_no_default.k:19:8: error [SC371E]: 'Arr' declares no constructor, so field 'a' needs a default, and element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false)
// CHECK: tuple_no_default.k:20:8: error [SC371E]: 'HoldsBox' declares no constructor, so field 'b' needs a default, and 'Box<(bool, i32)>' has no default constructor: the implicit one cannot build field 'v', which has no initializer (element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false))
// CHECK: tuple_no_default.k:21:7: error [SC181E]: 'Kid' has no constructor, so nothing initializes its base 'Box<(bool, i32)>', and 'Box<(bool, i32)>' has no default constructor: the implicit one cannot build field 'v', which has no initializer (element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false))
// CHECK: tuple_no_default.k:22:{{[0-9]+}}: error [SC179E]: static field 's' is declared without an initializer, and element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false); Kairo has no uninitialized variables
// CHECK: tuple_no_default.k:44:12: error [SC179E]: 't' is used before it is initialized on every path
// CHECK: tuple_no_default.k:42:9: note [SC179N]: 't' is declared here without an initializer, and element 0 of '(bool, i32)' has no default ('bool' has no zero state: a default would have to guess true or false); assign it on every path before this use, or initialize it here
