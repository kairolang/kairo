// A pointer that an `@implicit op as` makes from a temporary (see
// temp_conv_pointer_errors.k) in a generic body, where the temporary's type
// hangs on a type parameter: its declaration decides, by a destructor written
// or by a field that has one. A generic class with neither is accepted

import builtin::ctypes::c_char

class <T> Written {
    var v: T
    var s: string

    fn Written(self, v: T) {
        self.v = v
        self.s = "abc".copy()
    }

    fn op finally(self) {}

    @implicit fn op as (self) -> unsafe *const c_char {
        return unsafe (self.s.c_ptr() as unsafe *const c_char)
    }
}

class <T> Held {
    var v: T
    var s: string

    fn Held(self, v: T) {
        self.v = v
        self.s = "abc".copy()
    }

    @implicit fn op as (self) -> unsafe *const c_char {
        return unsafe (self.s.c_ptr() as unsafe *const c_char)
    }
}

struct <T> Plain {
    var v: *T
    var p: unsafe *const c_char

    @implicit fn op as (const self) -> unsafe *const c_char {
        return self.p
    }
}

fn <T> written(t: T) -> unsafe *const c_char {
    var p: unsafe *const c_char = Written<T>(t)
    // CHECK: temp_conv_pointer_generic.k:[[@LINE-1]]:35: error [SC491E]:
    return p
}

fn <T> held(t: T) -> unsafe *const c_char {
    return Held<T>(t)
    // CHECK: temp_conv_pointer_generic.k:[[@LINE-1]]:12: error [SC491E]:
}

fn <T> plain(t: *T, s: unsafe *const c_char) -> unsafe *const c_char {
    return Plain<T> { v: t, p: s }
}

fn main() -> i32 {
    var n = 1
    var a = written(1)
    var b = held(2)
    var c = plain(&n, a)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
