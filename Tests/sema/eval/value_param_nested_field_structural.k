// An element of an array field and the value of a nullable field are part of
// the field, so they must be structural as a field of that type is. A string
// held in a nullable is refused too: a nullable of a type with a destructor is
// no compile-time value. A string or an array of strings is accepted.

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
    pub var t: string
}

struct OptStr {
    pub var s: string?
}

struct OptStrs {
    pub var s: [string?; 2]
}

struct Named {
    pub var n: string?
}

struct Nest {
    pub var inner: Named
}

struct Text {
    pub var s: string
}

struct OptText {
    pub var t: Text?
}

class <eval C: Arr> A { }

class <eval C: Deep> B { }

class <eval C: Opt> D { }

class <eval C: Fine> E { }

class <eval C: OptStr> F { }

class <eval C: OptStrs> G { }

class <eval C: Nest> H { }

class <eval C: OptText> I { }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: value_param_nested_field_structural.k:56:16: error [SC183E]: 'Arr' cannot be the type of a generic value parameter: its field 'a' is a 'Priv', and its field 'p' is not 'pub'
// CHECK: value_param_nested_field_structural.k:58:16: error [SC183E]: 'Deep' cannot be the type of a generic value parameter: its field 'a' is a 'Priv', and its field 'p' is not 'pub'
// CHECK: value_param_nested_field_structural.k:60:16: error [SC183E]: 'Opt' cannot be the type of a generic value parameter: its field 'o' is a 'Priv', and its field 'p' is not 'pub'
// CHECK: value_param_nested_field_structural.k:64:16: error [SC183E]: 'OptStr' cannot be the type of a generic value parameter: its field 's' is a 'string' held in a nullable, and a nullable of a type with a destructor is no compile-time value
// CHECK: value_param_nested_field_structural.k:66:16: error [SC183E]: 'OptStrs' cannot be the type of a generic value parameter: its field 's' is a 'string' held in a nullable, and a nullable of a type with a destructor is no compile-time value
// CHECK: value_param_nested_field_structural.k:68:16: error [SC183E]: 'Nest' cannot be the type of a generic value parameter: its field 'inner' is a 'Named', and its field 'n' is a 'string' held in a nullable, and a nullable of a type with a destructor is no compile-time value
// CHECK: value_param_nested_field_structural.k:70:16: error [SC183E]: 'OptText' cannot be the type of a generic value parameter: its field 't' is a 'Text', and its field 's' is a 'string' held in a nullable, and a nullable of a type with a destructor is no compile-time value
