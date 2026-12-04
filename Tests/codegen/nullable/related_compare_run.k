// `==` / `!=` between two nullables whose concrete inner types differ and
// convert: `*D?` and `*B?` with B a base of D, `*B?` and `*const B?`,
// `i32?` and `i64?`. Both are compared as the type one of them converts
// to, either operand order, in plain functions and inside a generic body
// whose operands do not depend on its parameter: null equals null, null
// never equals a value, two values compare as the converted values do.
// related_compare_dependent_run.k has the dependent operands.

class B { pub var a: i32 = 0 }
class D derives B { pub var b: i32 = 0 }

fn eq_db(x: *D?, y: *B?) -> bool {
    return x == y
}

fn ne_bd(x: *B?, y: *D?) -> bool {
    return x != y
}

fn eq_const(x: *B?, y: *const B?) -> bool {
    return x == y
}

fn eq_wide(x: i32?, y: i64?) -> bool {
    return y == x
}

fn <T> pick(t: T, x: *D?, y: *B?) -> bool {
    return x == y
}

class <T> Box {
    pub var d: *D? = null
    fn Box(self) { }
    fn same(self, y: *B?) -> bool {
        return self.d == y
    }
}

fn main() -> i32 {
    var d  = D()
    var d2 = D()
    var nd: *D? = null
    var nb: *B? = null
    var r  = 0

    if eq_db(&d, &d) { r += 1 }                 // same object through its base
    if !eq_db(&d, &d2) { r += 2 }               // different objects
    if eq_db(nd, nb) { r += 4 }                 // null and null
    if !eq_db(&d, nb) && !eq_db(nd, &d) { r += 8 }
    if ne_bd(&d2, &d) && !ne_bd(&d, &d) { r += 16 }

    var cb: *const B? = const &d
    if eq_const(&d, cb) && !eq_const(nb, cb) { r += 32 }

    var n: i32? = null
    var m: i64? = null
    if eq_wide(7, 7) && !eq_wide(7, 8) && eq_wide(n, m) && !eq_wide(7, m) { r += 64 }

    var bx = Box<i32>()
    bx.d = &d
    if pick(1, &d, &d) && bx.same(&d) && !bx.same(nb) { r += 128 }

    return r                                    // 255
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 255
