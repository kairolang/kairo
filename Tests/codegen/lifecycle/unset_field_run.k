// A record that declares no constructor, built with a safe pointer and a
// `bool` field left unset (`var r: R`, braces that leave them out, `R()`),
// compiles and runs once each field is set before it is read.

struct Rec { var p: *i32  var ok: bool  var n: i32 = 0 }
struct Outer { var inner: Rec  var k: i32 = 1 }

fn main() -> i32 {
    var x = 40
    var r: Rec
    r.p = &x
    r.ok = true
    var o = Outer{}
    o.inner.p = &x
    o.inner.ok = false
    var m = Rec()
    m.p = r.p
    m.ok = !o.inner.ok
    if !r.ok || !m.ok {
        return 1
    }

    return *r.p + *o.inner.p + *m.p + o.k + r.n - 116
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 5
