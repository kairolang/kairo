// A class method with no body of its own, called only at arguments its
// member specializations cover: each call runs the specialization's body.
// For a generic class's method: every instance (A), one instance for every
// argument list (B), and both fixed (C); for a member template of a class
// that is not generic; and through a generic caller.

class <T> G {
    pub var v: i32 = 7
    fn <U> m(self) -> i32
    static fn <U> s() -> i32
}

extend <T> G<T> {
    fn <> m<i32>(self) -> i32 {
        return 2
    }

    static fn <> s<bool>() -> i32 {
        return 11
    }
}

extend G<u8> {
    fn <U> m(self) -> i32 {
        return 3
    }
}

extend G<u8> {
    fn <> m<i32>(self) -> i32 {
        return 4
    }
}

class C {
    pub var v: i32 = 5
    fn <U> m(self) -> i32
}

extend C {
    fn <> m<i32>(self) -> i32 {
        return self.v + 1
    }

    fn <> m<bool>(self) -> i32 {
        return self.v + 2
    }
}

fn <X> call(g: *G<X>) -> i32 {
    return g->m<i32>()
}

fn main() -> i32 {
    var a = G<i16>()
    var b = G<u8>()
    var c = C()
    if a.m<i32>() != 2 {
        return 1
    }

    if b.m<u16>() != 3 || b.m<i32>() != 4 {
        return 2
    }

    if call<i16>(&a) != 2 || call<u8>(&b) != 4 {
        return 3
    }

    if G<i16>::s<bool>() != 11 {
        return 4
    }

    if c.m<i32>() != 6 || c.m<bool>() != 7 {
        return 5
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
