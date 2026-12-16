// A field initializer reaches codegen only after FieldInitLowering has
// folded it or made thunks of it (an array's element by element); one still
// on the field is an internal error. These are the owners whose fields are
// reached through an instance or a nested scope rather than a plain class:
// every default is lowered and the program runs.

class <T impl Default> G {
    pub var a: [T; 2] = [T::make_default(), T::make_default()]
}

class <eval N: usize> V {
    pub var a: [i32; N] = [1, 2]
}

class <T> O {
    class I {
        pub var a: [i32; 2] = [5, 6]
    }

    pub var i: Self::I
}

enum E { A, B }

class P {
    pub var e: [E; 2]     = [.A, .B]
    pub var p: [*i32?; 2] = [&null, &null]
}

fn <T> local() -> i32 {
    class L {
        pub var a: [i32; 2] = [1, 2]
        pub var b: i32      = 3 + 4
    }

    var l = L()
    return l.a[1] + l.b // 2 + 7
}

fn main() -> i32 {
    var g = G<i32>()
    var v = V<2>()
    var o = O<i32>()
    var p = P()
    var r = g.a[0] + v.a[1] + o.i.a[1] + local<i32>() // 0 + 2 + 6 + 9
    if p.e[1] == .B && p.p[0] == &null {
        r += 4
    }

    return r // 21
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|InterfaceEmitter}}
// RUN: %t.exe; test $? -eq 21
