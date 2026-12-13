// Two interfaces that derive each other and both redeclare `X`: looking up
// the inherited `X` of one goes through the other and back. The depth limit
// of the associated-type search spans every hop, so the compiler reports
// the derive cycle (SC164E) and never overflows its stack.

// RUN: not %kairo %s --type-check-only 2>&1 | %FileCheck %s
// CHECK: error [SC164E]: interface '{{A|B}}' derives from itself

interface A derives B {
    type X = i32
}

interface B derives A {
    type X = i32
}

fn main() -> i32 {
    return 0
}
