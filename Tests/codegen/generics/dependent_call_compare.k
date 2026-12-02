// A comparison of two calls in a duck `<T: type>` body whose argument is
// the instance's (`a` comes from a call through `T`). Each call is bound to
// one member that declares `-> u32`, so whatever T is, both operands are
// u32 and the comparison is the builtin one: bool. The local is typed bool
// in the body, and it goes where a bool is needed (`if`, `&&`, `!`, a bool
// parameter, a `-> bool` return) without reaching code generation untyped.
// Two declared integer types that unify (u32 and u64) compare the same way.
//
// The same shape is the CRTP parser's fix-it code (`var same_open =
// self._line_of(x) == self._line_of(y)`).

class <T: type> Lines {
    pub var base: u32 = 10

    fn dyn(self) -> *T {
        return &self as *T
    }

    fn line_of(self, loc: u32) -> u32 {
        return self.base + loc / 100
    }

    fn wide_of(self, loc: u32) -> u64 {
        return (self.base + loc / 100) as u64
    }

    fn want(self, b: bool) -> i32 {
        return if (b) => (1) else => 0
    }

    fn same(self) -> bool {
        var a         = self.dyn()->start()
        var b         = self.dyn()->end()
        var same_line = self.line_of(a) == self.line_of(b)
        var before    = self.line_of(a) < self.line_of(b)
        var apart     = (self.line_of(a)) != self.line_of(b)
        var both      = same_line && !before
        // one side already u32 (its argument is a plain u32): the CRTP
        // parser's own shape.
        var known = self.line_of(a) == self.line_of(150)
        if same_line {
            return both && known && !apart && self.want(same_line) == 1
        }

        return false
    }

    fn later(self) -> bool {
        var a       = self.dyn()->start()
        var b       = self.dyn()->far()
        var gt      = self.line_of(b) >= self.line_of(a)
        var widened = self.line_of(a) == self.wide_of(a)
        return gt && widened
    }
}

class Src derives Lines<Src> {
    fn start(self) -> u32 {
        return 105
    }

    fn end(self) -> u32 {
        return 190
    }

    fn far(self) -> u32 {
        return 900
    }
}

fn main() -> i32 {
    var s = Src()
    var r = 0
    if s.same() {
        r += 2
    }

    if s.later() {
        r += 3
    }

    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: I011W
// DIAG-NOT: {{error|warning}}
// RUN: %t.exe; test $? -eq 5

// RUN: { %kairo -fduck-generics --type-check-only --print-sema %s 2>&1 || true; } | %FileCheck %s --check-prefix=SEMA
// SEMA-LABEL: SEMA fid {{[0-9]+}}: {{.*}}dependent_call_compare.k
// SEMA-DAG: same_line : bool
// SEMA-DAG: before : bool
// SEMA-DAG: apart : bool
// SEMA-DAG: both : bool
// SEMA-DAG: known : bool
// SEMA-DAG: gt : bool
// SEMA-DAG: widened : bool
