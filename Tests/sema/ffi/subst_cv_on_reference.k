// [dcl.ref]/1: cv-qualifiers that reach a reference type through a template
// argument are ignored. An lvalue at `S&&` deduces `S = U&`, so a return type
// spelled `const S` is `U&`, not a const-qualified reference, and the result
// is assignable through. A non-reference S keeps the const.

ffi "c++" import "subst_cv_on_reference.h"

fn lvalue_result_is_mutable() {
    var c = Cq()
    cret(c).v = 5
    cfwd(c).v = 6
}

fn rvalue_result_is_const() {
    var r = cret(Cq())
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only
// RUN: { %kairo %s --type-check-only --print-sema 2>/dev/null || true; } | %FileCheck %s --check-prefix=SEMA
// SEMA: -- expression types --
// SEMA: CallExpr @ 10:5 : Cq& [arg_map 0] [instance <Cq&>]
// SEMA: CallExpr @ 11:5 : Cq& [arg_map 0] [instance <Cq&>]
// SEMA: CallExpr @ 15:13 : const Cq [arg_map 0] [instance <Cq>]
