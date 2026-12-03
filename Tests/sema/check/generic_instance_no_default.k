// An instance of a generic record that declares no constructor is judged by
// its own fields: the pattern's, read through the instance's arguments. A
// field whose type is a generic parameter is not held to a default at the
// generic declaration, so an instance whose argument has none (`bool`, an
// enum with payloads, a record with no default constructor) cannot be
// built from nothing: `var x: Box<bool>`, `Box<bool>()` and a brace
// initializer that leaves the field out are errors naming the field, and
// so is a field or a base of that type that nothing initializes. An
// instance whose argument has a default, and a use that is still generic,
// are accepted.

class <T> Box { pub var v: T }
struct <T> Cell { var v: T  var n: i32 }
enum Pay { A { x: i32 }, B }
class Arg { pub var n: i32
    fn Arg(self, n: i32) { self.n = n } }

struct Holds { var b: Box<bool> }
class Kid derives Box<bool> { }

fn <T> generic() -> i32 {
    var a: Box<T>
    return 0
}

fn main() -> i32 {
    var a: Box<bool>
    var b = Box<bool>{}
    var c = Box<bool>()
    var d: Box<Pay>
    var e: Cell<Arg>
    var f: Box<Box<bool>>
    var g: [Box<bool>; 2]
    var h = Cell<bool>{ n: 1 }
    var ok1: Box<i32>
    var ok2 = Box<i32>{}
    var ok3 = Box<i32>()
    var ok4 = Box<bool>{ v: true }
    var ok5: Box<bool?>
    var ok6 = Cell<bool>{ v: false }
    return generic<bool>()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_instance_no_default.k:18:8: error [SC371E]: 'Holds' declares no constructor, so field 'b' needs a default, and 'Box<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false)
// CHECK: generic_instance_no_default.k:18:{{[0-9]+}}: note [SC371N]: 'b' is declared here without an initializer; give it an initializer
// CHECK: generic_instance_no_default.k:19:7: error [SC181E]: 'Kid' has no constructor, so nothing initializes its base 'Box<bool>', and 'Box<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false)
// CHECK: generic_instance_no_default.k:19:{{[0-9]+}}: note [SC181N]: 'Box<bool>' is a base here and declares no constructor to call; give it one, or make its implicit one possible
// CHECK: generic_instance_no_default.k:27:5: error [SC179E]: 'a' is declared without an initializer, and 'Box<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false); Kairo has no uninitialized variables
// CHECK: generic_instance_no_default.k:28:{{[0-9]+}}: error [SC371E]: this initializer leaves out field 'v' of 'Box<bool>', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK: generic_instance_no_default.k:12:{{[0-9]+}}: note [SC371N]: 'v' is declared here without an initializer; give it a value in the braces
// CHECK: generic_instance_no_default.k:29:{{[0-9]+}}: error [SC250E]: '{{.*}}()' cannot be called: 'Box<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false)
// CHECK: generic_instance_no_default.k:30:5: error [SC179E]: 'd' is declared without an initializer, and 'Box<Pay>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('Pay' is an enum with payloads, so no variant is its default); Kairo has no uninitialized variables
// CHECK: generic_instance_no_default.k:31:5: error [SC179E]: 'e' is declared without an initializer, and 'Cell<Arg>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('Arg' has no default constructor (declare 'fn Arg(self)')); Kairo has no uninitialized variables
// CHECK: generic_instance_no_default.k:32:5: error [SC179E]: 'f' is declared without an initializer, and 'Box<Box<bool>>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('Box<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false)); Kairo has no uninitialized variables
// CHECK: generic_instance_no_default.k:33:5: error [SC179E]: 'g' is declared without an initializer, and 'Box<bool>' has no default constructor: the implicit one cannot build field 'v', which has no initializer ('bool' has no zero state: a default would have to guess true or false); Kairo has no uninitialized variables
// CHECK: generic_instance_no_default.k:34:{{[0-9]+}}: error [SC371E]: this initializer leaves out field 'v' of 'Cell<bool>', which then needs a default, and 'bool' has no zero state: a default would have to guess true or false
// CHECK: generic_instance_no_default.k:13:{{[0-9]+}}: note [SC371N]: 'v' is declared here without an initializer; give it a value in the braces
