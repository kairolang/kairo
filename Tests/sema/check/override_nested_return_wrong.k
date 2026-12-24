// A return that differs from the one the base's instance declares is an error
// at the override: a type nested in the base, a `typename` type, a function
// pointer. An open base answers for the types its template spells out.

ffi "c++" import "override_template_types.h"

class <T> Sink {
    pub enum Mode { A, B }

    pub virtual fn mode(self, x: T) -> Self::Mode {
        return Self::Mode::A
    }

    pub virtual fn keep(self, m: Self::Mode) -> i32 {
        return 1
    }
}

class First derives Sink<f64> {
    pub fn mode(self, x: f64) -> i32 {
        return 1
    }
}

// CHECK-DAG: :[[#@LINE-5]]:34: error [SC297E]: 'mode' returns 'i32', but the virtual it overrides returns '{{.*}}Mode'

class Second derives Sink<i32>, Sink<f64> {
    pub fn mode(self, x: f64) -> Sink<i32>::Mode {
        return Sink<i32>::Mode::A
    }
}

// CHECK-DAG: :[[#@LINE-5]]:34: error [SC297E]: 'mode' returns 'Sink<i32>::Mode', but the virtual it overrides returns '{{.*}}Mode'

class Strange derives Sink<f64> {
    pub override fn keep(self, m: Sink<i32>::Mode) -> i32 {
        return 1
    }
}

// CHECK-DAG: :[[#@LINE-5]]:9: error [SC150E]: 'keep' is marked 'override' but overrides nothing: parameter 'm' is 'Sink<i32>::Mode'

class Kept derives Sink<f64> {
    pub override fn keep(self, m: Sink<f64>::Mode) -> i64 {
        return 1
    }
}

// CHECK-DAG: :[[#@LINE-5]]:55: error [SC297E]: 'keep' returns 'i64', but the virtual it overrides returns 'i32'

class CxxFirst derives Plain<f64> {
    pub override fn mode(self, x: f64) -> i32 {
        return 1
    }

    pub override fn get(self, x: f64) -> f32 {
        return 1.0
    }
}

// CHECK-DAG: :[[#@LINE-9]]:43: error [SC294E]: 'mode' returns 'i32', but the C++ virtual it overrides returns '{{.*}}Mode'
// CHECK-DAG: :[[#@LINE-6]]:42: error [SC294E]: 'get' returns 'f32', but the C++ virtual it overrides returns 'f64'

class CxxSecond derives Plain<i32>, Plain<f64> {
    pub fn get(self, x: f64) -> i32 {
        return 1
    }
}

// CHECK-DAG: :[[#@LINE-5]]:33: error [SC294E]: 'get' returns 'i32', but the C++ virtual it overrides returns 'f64'

fn give(x: *i32) -> i32 {
    return 1
}

class CxxCall derives Plain<i32> {
    pub override fn call(self, x: i32) -> fn(*i32) -> i32 {
        return give
    }
}

// CHECK-DAG: :[[#@LINE-5]]:43: error [SC294E]: 'call' returns 'fn(*i32) -> i32', but the C++ virtual it overrides returns

class <T> CxxOpen derives Plain<T> {
    pub override fn count(self, x: T) -> i32 {
        return 1
    }
}

// CHECK-DAG: :[[#@LINE-5]]:42: error [SC294E]: 'count' returns 'i32', but the C++ virtual it overrides returns

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
