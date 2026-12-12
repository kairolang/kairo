// A panicking generator called where the gate refuses it (a '<T: type>' body)
// gets the SC116E alone, not an SC221E beside it.

struct E { var code: i32 }

fn gen() panic(E) -> yield i32 {
    yield 1
    panic E { code: 2 }
}

fn <T: type> duck_loop(x: T) -> i32 {
    var s = 0
    for v in gen() { s += v }
    return s
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -fduck-generics 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="SC221E"
// CHECK: generator_gate_one_error.k:13:14: error [SC116E]: a call that may panic inside a function under a '<T: type>' parameter (C++-checked generics) is not yet supported
