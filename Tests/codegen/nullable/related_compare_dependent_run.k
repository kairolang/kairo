// `==` / `!=` between two nullables of different types where an operand's
// type is a generic parameter's: `*T?` and `*const T?`, `T?` and `i64?`, in
// a generic function and in a generic class's method. Null equals null,
// null never equals a value, two values compare as the values do, in every
// instance (one where the two types meet, `T = i64`, included).

fn <T> eq_ptr(x: *T?, y: *const T?) -> bool {
    return x == y
}

fn <T> ne_ptr(x: *const T?, y: *T?) -> bool {
    return x != y
}

fn <T> eq_wide(x: T?, y: i64?) -> bool {
    return x == y
}

class <T> Box {
    pub var p: *T? = null
    fn Box(self) { }
    fn same(self, y: *const T?) -> bool {
        return self.p == y
    }
}

fn main() -> i32 {
    var a               = 1
    var b               = 1
    var na: *i32?       = null
    var cn: *const i32? = null
    var ca: *const i32? = const &a
    var cb: *const i32? = const &b
    var r               = 0

    if eq_ptr<i32>(&a, ca) && !eq_ptr<i32>(&a, cb) {
        r += 1
    }

    if eq_ptr<i32>(na, cn) && !eq_ptr<i32>(&a, cn) && !eq_ptr<i32>(na, ca) {
        r += 2
    }

    if ne_ptr<i32>(cb, &a) && !ne_ptr<i32>(ca, &a) && !ne_ptr<i32>(cn, na) {
        r += 4
    }

    var n:     i32? = null
    var m:     i64? = null
    var seven: i32? = 7
    if eq_wide<i32>(seven, 7) && !eq_wide<i32>(seven, 8) {
        r += 8
    }

    if eq_wide<i32>(n, m) && !eq_wide<i32>(seven, m) && !eq_wide<i32>(n, 7) {
        r += 16
    }

    var big: i64? = 7
    if eq_wide<i64>(big, 7) && !eq_wide<i64>(big, m) {
        r += 32
    }

    var bx = Box<i32>()
    if bx.same(cn) && !bx.same(ca) {
        r += 64
    }

    bx.p = &a
    if bx.same(ca) && !bx.same(cb) && !bx.same(cn) {
        r += 128
    }

    return r // 255
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 255
