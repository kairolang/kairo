class <T> Cfg {
    var n: usize
    eval fn Cfg(self) {
        self.n = 0
    }
}

class <T> Open {
    pub var n: usize
    eval fn Open(self, n: usize) {
        self.n = n
    }
}

struct <T> Holder {
    pub var c: Cfg<T>
}

class <eval C: Cfg<i32>> W { }

class <eval C: Open<i32>> V { }

class <eval C: Holder<i64>> X { }

class Priv {
    var p: usize
    eval fn Priv(self) {
        self.p = 1
    }
}

class <T> Gen {
    pub var x: T
    eval fn Gen(self) { }
}

class <P> Gen<*const P> {
    pub var y: unsafe *P
    eval fn Gen(self) { }
}

class <eval C: Gen<Priv>> A { }

class <eval C: Gen<*i32>> B { }

class <eval C: Gen<string>> D { }

class <eval C: Gen<*const i32>> E { }

class <eval C: Gen<usize>> F { }

fn main() -> i32 {
    return 0
}

// A generic eval class's instance as the type of a generic value parameter
// is checked for being structural on the class it takes its fields from:
// `Cfg<i32>` has a private field (line 19), and `Holder<i64>` holds a
// `Cfg` (line 23). `Open<i32>` on line 21 is structural.
//
// Each field's type is read through the instance's arguments: Gen's
// `x: T` is a `Priv` with a private field (line 42), a pointer to mutable
// memory (line 44), a `string` (line 46). `Gen<*const i32>` (line 48) takes
// its fields from the partial, whose `y: unsafe *P` points to mutable memory.
// `Gen<usize>` on line 50 is structural.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: value_param_generic_class_structural.k:19:{{[0-9]+}}: error [SC183E]: 'Cfg' cannot be the type of a generic value parameter: its field 'n' is not 'pub'
// CHECK-DAG: value_param_generic_class_structural.k:23:{{[0-9]+}}: error [SC183E]: 'Holder' cannot be the type of a generic value parameter: its field 'c' is a 'Cfg', and its field 'n' is not 'pub'
// CHECK-DAG: value_param_generic_class_structural.k:42:{{[0-9]+}}: error [SC183E]: 'Gen' cannot be the type of a generic value parameter: its field 'x' is a 'Priv', and its field 'p' is not 'pub'
// CHECK-DAG: value_param_generic_class_structural.k:44:{{[0-9]+}}: error [SC183E]: 'Gen' cannot be the type of a generic value parameter: its field 'x' points to mutable memory
// CHECK-DAG: value_param_generic_class_structural.k:46:{{[0-9]+}}: error [SC183E]: 'Gen' cannot be the type of a generic value parameter: its field 'x' is a 'string', and
// CHECK-DAG: value_param_generic_class_structural.k:48:{{[0-9]+}}: error [SC183E]: 'Gen' cannot be the type of a generic value parameter: its field 'y' points to mutable memory

// Exactly those six: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-6: error [
// COUNT-NOT: error [
