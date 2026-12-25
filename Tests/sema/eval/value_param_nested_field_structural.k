// An element of an array field and the value of a nullable field are part of
// the field, so they must be structural as a field of that type is. A class
// whose elements are structural is accepted.

class Priv {
    var p: usize
    eval fn Priv(self) {
        self.p = 1
    }
}

struct Arr {
    pub var a: [Priv; 2]
}

struct Deep {
    pub var a: [[Priv; 2]; 2]
}

struct Opt {
    pub var o: Priv?
}

struct Fine {
    pub var a: [i32; 2]
    pub var o: i32?
    pub var s: [string; 2]
}

class <eval C: Arr> A { }

class <eval C: Deep> B { }

class <eval C: Opt> D { }

class <eval C: Fine> E { }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: value_param_nested_field_structural.k:32:16: error [SC183E]: 'Arr' cannot be the type of a generic value parameter: its field 'a' is a 'Priv', and its field 'p' is not 'pub'
// CHECK: value_param_nested_field_structural.k:34:16: error [SC183E]: 'Deep' cannot be the type of a generic value parameter: its field 'a' is a 'Priv', and its field 'p' is not 'pub'
// CHECK: value_param_nested_field_structural.k:36:16: error [SC183E]: 'Opt' cannot be the type of a generic value parameter: its field 'o' is a 'Priv', and its field 'p' is not 'pub'
