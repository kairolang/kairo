// What an imported constructor, method or function does with its argument is
// known as if it were written here: one that keeps a view of a temporary is an
// error, one that copies or only reads it is not. So is whether the string an
// imported function returns owns its bytes.
import self::lib::{Copies, Kept, Reads, Span, make_vec, mk, remember}

fn main() -> i32 {
    var a = Kept(mk().trim())
    var b = Span(make_vec())
    var c = Kept("text")
    c.set(mk().trim())
    remember(mk().trim())
    var d = mk().trim()
    var e = Copies(mk().trim())
    var f = Reads(mk().trim())
    var g = Kept(mk().trim().copy())
    return (a.s.size() + b.s.size() + c.s.size() + d.size() + e.s.size() + f.n + g.s.size()) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: main.k:8:13: error [SC484E]: a 'Kept' that borrows a temporary initializes 'a', but the temporary is destroyed at the end of the statement
// CHECK: main.k:9:13: error [SC484E]: a 'Span' that borrows a temporary initializes 'b', but the temporary is destroyed at the end of the statement
// CHECK: main.k:11:11: error [SC484E]: a string view that borrows a temporary is stored by 'set' past the call, but the temporary is destroyed at the end of the statement
// CHECK: main.k:12:14: error [SC484E]: a string view that borrows a temporary is stored by 'remember' past the call, but the temporary is destroyed at the end of the statement
// CHECK: main.k:13:13: error [SC484E]: a string view that borrows a temporary initializes 'd', but the temporary is destroyed at the end of the statement
