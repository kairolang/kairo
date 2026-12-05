// [temp.deduct.call]/3: an lvalue argument at a forwarding reference `S&&`
// deduces `S = U&` (`const U&` for a const lvalue), and `S&&` collapses to
// `U&` ([dcl.ref]/6). So `idf(c)` on `S&& idf(S&&)` is the lvalue `Cp&` with
// the instance `<Cp&>` clang makes, not the xvalue `Cp&&`; a function
// returning `S` by value returns that reference too. A move-only variable
// the callee hands back is borrowed and deduces the same way. An rvalue
// still deduces `S = U`.
//
// The call is a place, so `var q = idf(m)` copies, and a move-only `Mv`
// has no copy: SC182E, where C++ rejects `auto q = idf(m)` the same way.

ffi "c++" import "deduce_forwarding_lvalue.h"

fn lvalues() {
    var   c = Cp()
    var   a = idf(c)
    const k = Cp()
    var   b = idf(k)
    var   d = idl(c)
    var   e = idv(c)
    var   m = Mv()
    idf(m)
    m.v = 3
}

fn rvalues() {
    var a = idf(Cp())
    var e = idv(Cp())
}

fn copies_a_move_only() {
    var m = Mv()
    var q = idf(m)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// RUN: { %kairo %s --type-check-only --print-sema 2>/dev/null || true; } | %FileCheck %s --check-prefix=SEMA
// DIAG: deduce_forwarding_lvalue.k:33:13: error [SC182E]: cannot copy a value of type 'Mv': its copy constructor is deleted
// SEMA: SEMA fid {{[0-9]+}}: {{.*}}deduce_forwarding_lvalue.k =====
// SEMA: -- expression types --
// SEMA: CallExpr @ 16:15 : Cp& [arg_map 0] [instance <Cp&>]
// SEMA: CallExpr @ 18:15 : const Cp& [arg_map 0] [instance <const Cp&>]
// SEMA: CallExpr @ 19:15 : Cp& [arg_map 0] [instance <Cp&>]
// SEMA: CallExpr @ 20:15 : Cp& [arg_map 0] [instance <Cp&>]
// SEMA: CallExpr @ 22:5 : Mv& [arg_map 0] [instance <Mv&>]
// SEMA: CallExpr @ 27:13 : Cp&& [arg_map 0] [instance <Cp>]
// SEMA: CallExpr @ 28:13 : Cp [arg_map 0] [instance <Cp>]
// SEMA: CallExpr @ 33:13 : Mv& [arg_map 0] [instance <Mv&>]
