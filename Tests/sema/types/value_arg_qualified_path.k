// A `::` path written as a generic value argument parses as a type. When its
// last name is a value, the argument is that value: an eval constant of a
// record, of an alias's record or of a generic record's instance is
// accepted; a member that is not eval is reported as one, never as "does
// not name a type". A generic argument list on a record that takes none is
// R032E wherever the record qualifies a path, and the argument never reaches
// code generation unresolved.
class <eval N: usize> Arr { }

struct Plain {
    pub eval K: usize = 3
    pub static spare: usize = 3
    struct In { var a: i32 }
}

class <T> Box {
    pub eval K: usize = 7
    pub eval Z: usize = sizeof(T)
}

type B2 = Box<i16>

fn fine() {
    var a: Arr<Plain::K> = Arr<Plain::K>()
    var b: Arr<(Box<i8>::K)> = Arr<Box<i16>::K>()
    var c = Arr<B2::Z>()
    var d: Arr<Box<u8>::Z>
}

fn not_eval() {
    var e: Arr<Plain::spare>
}

fn no_list() {
    var f: Plain<i8>::In
    var g: Arr<Plain<i8>::K>
    var h = Arr<(Plain<i8>::K)>()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: value_arg_qualified_path.k:31:{{[0-9]+}}: error [SC192E]: a generic value argument must be
// CHECK: value_arg_qualified_path.k:35:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK: value_arg_qualified_path.k:36:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK: value_arg_qualified_path.k:37:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
