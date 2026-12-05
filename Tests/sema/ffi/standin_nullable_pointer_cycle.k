// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
//
// `vector<DeclContext>` where DeclContext's `*T?` chain leads to a class
// deriving DeclContext (DeclContext -> `*Decl?` -> Decl -> `*TU?` -> TU
// derives DeclContext). TU's stand-in is refused while DeclContext is still
// being defined; the `*TU?` field that asked falls back to a pointer, so
// Decl and DeclContext keep their stand-ins and the outer vector is filled:
// `size()` is `usize`, `reserve` and `push_back` resolve. `vector<Decl>`
// over the same cycle is the control.

ffi "c++" import "vector"

pub class DeclContext {
    pub var first: *Decl? = null
    pub var pad:   i32    = 0
    pub var n:     i32    = 0
}

pub class Decl {
    pub var tu: *TU? = null
    pub var id: i32  = 1
}

pub class TU derives DeclContext {
    pub var top: *Decl? = null
    pub var pad: i32    = 0
}

fn main() -> i32 {
    var v = cxx::std::vector<DeclContext>()
    v.reserve(4)
    var c = DeclContext()
    c.n = 30
    v.push_back(c)
    v.push_back(c)
    var n: usize = v.size()

    var ds = cxx::std::vector<Decl>()
    ds.reserve(2)
    var d = Decl()
    d.id = 10
    ds.push_back(d)
    var m: usize = ds.size()

    return (n as i32) + c.n + d.id * (m as i32)
}

// DIAG-NOT: error
