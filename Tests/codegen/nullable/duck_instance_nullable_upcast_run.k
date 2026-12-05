// A value whose type only the instance knows (a field or a call reached
// through the CRTP `self.dyn()` in a `: type` body) written where a `*DC?`
// is wanted, with DC a base of what the instance holds: a return, a typed
// local, an assignment to a field, an argument of a function the body
// resolves. The instance may hand a `*TU?` (null kept, the value upcast), a
// `*TU`, a `*DC?` or a `*TU?` holding null. Beside them, in the same body:
// a narrowed `*TU?` passed through `self.dyn()` to a `*TU` and a `*DC`
// parameter, and `==` / `!=` between `*TU?` and `*DC?` there and in a plain
// function.

class DC {
    pub var v: i32 = 5
}

class TU derives DC {
    pub var t: i32 = 7
}

fn take(p: *DC?) -> i32 {
    if p? {
        return p->v
    }

    return 100
}

fn same(a: *DC?, b: *TU?) -> bool {
    return a == b
}

class Box {
    pub var p: *DC? = null
    fn Box(self) { }
}

class <D: type> Mix {
    fn dyn(self) -> *D {
        return &self as *D
    }

    fn ret(self) -> *DC? {
        return self.dyn()->ntu
    }

    fn ret_call(self) -> *DC? {
        return self.dyn()->find()
    }

    fn ret_plain(self) -> *DC? {
        return self.dyn()->plain()
    }

    fn ret_same(self) -> *DC? {
        return self.dyn()->ndc
    }

    fn ret_null(self) -> *DC? {
        return self.dyn()->none
    }

    fn local(self) -> *DC? {
        var r: *DC? = self.dyn()->ntu
        return r
    }

    fn store(self, bx: *Box) {
        bx->p = self.dyn()->ntu
    }

    fn arg(self) -> i32 {
        return take(self.dyn()->ntu) + take(self.dyn()->none)
    }

    fn narrowed(self, x: *TU?) -> i32 {
        if x == &null {
            return 0
        }

        return self.dyn()->by_tu(x) + self.dyn()->by_dc(x)
    }

    fn cmp(self, a: *DC?, b: *TU?) -> i32 {
        var r = 0
        if a == b {
            r += 1
        }

        if b != a {
            r += 2
        }

        return r
    }
}

class Host derives Mix<Host> {
    pub var t:    TU   = TU()
    pub var ntu:  *TU? = null
    pub var ndc:  *DC? = null
    pub var none: *TU? = null
    fn Host(self) { }

    fn find(self) -> *TU? {
        return self.ntu
    }

    fn plain(self) -> *TU {
        return &self.t
    }

    fn by_tu(self, p: *TU) -> i32 {
        return p->t
    }

    fn by_dc(self, p: *DC) -> i32 {
        return p->v
    }
}

fn val(p: *DC?) -> i32 {
    if p? {
        return p->v
    }

    return -1
}

fn main() -> i32 {
    var h = Host()
    h.ntu = &h.t
    h.ndc = &h.t
    var bx = Box()
    h.store(&bx)
    var t2 = TU()
    var r  = 0
    if val(h.ret()) == 5 && val(h.ret_call()) == 5 && val(h.ret_plain()) == 5 {
        r += 1
    }

    if val(h.ret_same()) == 5 && val(h.ret_null()) == -1 && val(h.local()) == 5 {
        r += 2
    }

    if val(bx.p) == 5 && h.arg() == 105 {
        r += 4
    }

    if h.narrowed(&h.t) == 12 && h.narrowed(h.none) == 0 {
        r += 8
    }

    if h.cmp(&h.t, &h.t) == 1 && h.cmp(&h.t, &t2) == 2 && h.cmp(null, h.none) == 1 {
        r += 16
    }

    if same(&h.t, &h.t) && !same(&h.t, &t2) && !same(null, &t2) {
        r += 32
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 63
