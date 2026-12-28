// A Kairo overload set is compared argument by argument once the worst argument
// ties: the overload that takes every argument at least as well and one better is
// called, before a non-generic one beats a generic one. Each failing check
// returns its number.
//
//   - `T` exact beside `i32?`, with a second argument both convert, as a free
//     function, a method, a constructor, `op ()` and an extension's method
//   - the same with two non-generic overloads
//   - named arguments out of order, a default, a pack
//   - inside a generic body, where the `T` parameter is exact for the type
//     parameter: the same overload as for the type written out
//   - the best worst argument still comes first
//   - `1.5` is better served by `f64` than by `f32`: a set where one overload
//     has that and the other an exact argument is decided by the tiebreaks

fn <T> g(x: T, y: i32?) -> i32 {
    return 1
}

fn g(x: i32?, y: i32?) -> i32 {
    return 2
}

fn h(x: i32, y: i32?) -> i32 {
    return 1
}

fn h(x: i32?, y: i32?) -> i32 {
    return 2
}

fn d(x: i32?, y: i32?, z: i32 = 4) -> i32 {
    return 2
}

fn d(x: i32, y: i32?) -> i32 {
    return 1
}

fn <T> pk(x: i32?, y: i32?, ...rest: T) -> i32 {
    return 2
}

fn <T> pk(x: i32, y: i32?, ...rest: T) -> i32 {
    return 1
}

fn worst(x: i32, y: i32, z: i32?) -> i32 {
    return 1
}

fn <T> worst(x: i32?, y: T, z: T) -> i32 {
    return 2
}

fn <A, B, C> worst(x: A, y: B, z: C) -> i32 {
    return 3
}

class Obj {
    pub var tag: i32 = 0
    fn <T> Obj(self, x: T, y: i32?) {
        self.tag = 1
    }

    fn Obj(self, x: i32?, y: i32?) {
        self.tag = 2
    }

    fn <T> g(self, x: T, y: i32?) -> i32 {
        return 1
    }

    fn g(self, x: i32?, y: i32?) -> i32 {
        return 2
    }

    fn h(self, x: i32, y: i32?) -> i32 {
        return 1
    }

    fn h(self, x: i32?, y: i32?) -> i32 {
        return 2
    }

    fn <T> op () (self, x: T, y: i32?) -> i32 {
        return 1
    }

    fn op () (self, x: i32?, y: i32?) -> i32 {
        return 2
    }
}

extend Obj {
    fn e(self, x: i32, y: i32?) -> i32 {
        return 1
    }

    fn e(self, x: i32?, y: i32?) -> i32 {
        return 2
    }
}

fn <T> body(t: T, n: i32) -> i32 {
    return g(t, n)
}

fn real(x: i32, y: f32, z: i32?) -> i32 {
    return 1
}

fn real(x: i32?, y: f64, z: i32?) -> i32 {
    return 2
}

fn main() -> i32 {
    var n: i32 = 1
    if g(n, n) != 1 {
        return 1
    }

    if h(n, n) != 1 {
        return 2
    }

    if h(y: n, x: n) != 1 {
        return 3
    }

    if d(n, n) != 1 {
        return 4
    }

    if pk(n, n, 1u8, 2u8) != 1 {
        return 5
    }

    var o = Obj(n, n)
    if o.tag != 1 {
        return 6
    }

    if o.g(n, n) != 1 || o.h(n, n) != 1 || o.e(n, n) != 1 {
        return 7
    }

    if o(n, n) != 1 {
        return 8
    }

    if body(n, n) != g(n, n) {
        return 9
    }

    if worst(n, n, n) != 3 {
        return 12
    }

    if real(n, 1.5, n) != 2 {
        return 14
    }

    var m: i32? = 1
    if g(m, m) != 2 || h(m, n) != 2 {
        return 13
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
