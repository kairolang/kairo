// A call argument bound ahead of a later argument with an effect keeps
// the temporaries it hands to reference parameters alive until the call:
// `view(Owner(7))` points into the Owner, which must outlive the local
// the view is bound to.

ffi "c++" import "borrowed_arg_temp.h"

var bumps: i32 = 0

fn bump() -> i32 {
    bumps += 1
    return bumps
}

fn main() -> i32 {
    // The second argument has an effect, so the first is bound first.
    var a = alive(view(Owner(7)), bump())
    if a != 1 {
        return 10 + a
    }

    // Nested: Owner -> View -> the outer call's own argument.
    var b = alive(view(Owner(bump())), bump())
    if b != 1 {
        return 20 + b
    }

    // Not hoisted: one full expression, the temporary lives to its end.
    if alive(view(Owner(1)), 2) != 1 {
        return 30
    }

    // An f-string viewed through a C++ template (`sref(f"...")`).
    var n = 4
    var c = alive(look(f"n={n}"), bump())
    if live_owners() != 0 {
        return 40
    }

    return c
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// The f-string gets its own local ahead of the view of it.
// IR: ::builtin::string::string __kairo_ord{{[0-9]+}} =
// IR: ::View __kairo_ord{{[0-9]+}} = ::look(
