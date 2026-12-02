// The comparisons of a duck `<T: type>` body that stay the instance's.
// Values read through T compare with T's own `==`, and an imported C++
// `operator==` may return something other than bool (here a `Diff`), so
// Sema gives the result no type in the body; the local is deduced from the
// instance. Neither shape is reported, at the definition or in code
// generation:
//
// - two locals read through T (`a == b`);
// - two calls through T (`self.dyn()->pos() == self.dyn()->other()`),
//   which evaluation order binds one at a time before comparing.

ffi "c++" import "inputs/dependent_compare_proxy.h"

class <T: type> Probe {
    fn dyn(self) -> *T {
        return &self as *T
    }

    fn run(self) -> i32 {
        var a = self.dyn()->pos()
        var b = self.dyn()->other()
        var d = a == b
        var e = self.dyn()->pos() == self.dyn()->other()
        return d.d + e.d
    }
}

class Host derives Probe<Host> {
    fn pos(self) -> Pos {
        return Pos { v: 9 }
    }

    fn other(self) -> Pos {
        return Pos { v: 2 }
    }
}

fn main() -> i32 {
    var h = Host()
    return h.run()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: I011W
// DIAG-NOT: {{error|warning}}
// RUN: %t.exe; test $? -eq 14

// RUN: { %kairo -fduck-generics --type-check-only --print-sema %s 2>&1 || true; } | %FileCheck %s --check-prefix=SEMA
// SEMA-LABEL: SEMA fid {{[0-9]+}}: {{.*}}dependent_call_compare_deferred.k
// SEMA: -- inferred decls --
// SEMA-NOT: {{ [de] : }}
// SEMA: -- interface composition --
