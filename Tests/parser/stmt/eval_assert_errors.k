// `eval assert` needs a condition, as `assert static` does (S052E), in a
// function body, at file scope and in a type body; the message is
// optional. An interface or extension body has no layout of its own to
// check, so an assertion there is S048E.

fn f() {
    eval assert
}

eval assert;

struct S {
    var a: i32
    eval assert
}

struct T {
    assert static
}

interface Shape {
    eval assert sizeof i32 == 4, "not in an interface"
}

extend S {
    assert static sizeof i32 == 4, "not in an extension"
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: eval_assert_errors.k:7:5: error [S052E]: expected condition expression after 'assert'
// CHECK-DAG: eval_assert_errors.k:10:1: error [S052E]: expected condition expression after 'assert'
// CHECK-DAG: eval_assert_errors.k:14:5: error [S052E]: expected condition expression after 'assert'
// CHECK-DAG: eval_assert_errors.k:18:5: error [S052E]: expected condition expression after 'assert'
// CHECK-DAG: eval_assert_errors.k:22:5: error [S048E]: a compile-time assertion is allowed in a struct, class or union body, not here; put it at file scope
// CHECK-DAG: eval_assert_errors.k:26:5: error [S048E]: a compile-time assertion is allowed in a struct, class or union body, not here; put it at file scope
