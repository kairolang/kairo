// A line that opens with an operator or `(` right below a line of code reads as
// the rest of that line, and is a statement of its own: the value above lacks
// it. That has a code of its own, an error unless the command line says
// otherwise. Every other unused value stays the plain warning

fn sums(a: i32, b: i32) -> i32 {
    var x = a
        + b
    var y = a // the first part
        - b
    var z = a /* one line */
        & b
    x = y
        + b
        + a

    return x + z
}

fn paren(a: i32) {
    var x = a
    (x)
    var y = a
    ((y) + 1)
}

fn apart(a: i32, b: i32) {
    var x = a

        + b
    var y = a
    // why
        + b
    var z = a
    /* why, over
       two lines */
        + b
    var w = a
    !(w > 0)
    ~w
    w
    w + 1
}

fn first(a: i32) {
    -a
}

// continues: an operator that opens no statement, and any inside parentheses
fn goes_on(a: i32, b: i32) -> i32 {
    var x = a
        / b
    var y = (a
        + b)
    var z = a +
        b
    return x + y + z
}

fn deref(a: i32, p: *i32) -> i32 {
    var x = a
    *p
    return x
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,ERR --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not="note ["
// RUN: not %kairo %s --type-check-only
// RUN: %kairo %s --type-check-only -W SC520W 2>&1 | %FileCheck %s --check-prefixes=CHECK,WARN --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not="note ["
// RUN: %kairo %s --type-check-only -A SC520W 2>&1 | %FileCheck %s --check-prefixes=CHECK --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not="note ["
// RUN: { %kairo %s --type-check-only -W SC520W -E SC520W --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,ERR --implicit-check-not="error [" --implicit-check-not="warning [" --implicit-check-not="note ["
// ERR: continued_line.k:8:9: error [SC520E]: a newline ends a statement: an operator that continues the line above belongs at the end of that line
// ERR: continued_line.k:10:9: error [SC520E]:
// ERR: continued_line.k:12:9: error [SC520E]:
// ERR: continued_line.k:14:9: error [SC520E]:
// ERR: continued_line.k:15:9: error [SC520E]:
// ERR: continued_line.k:22:6: error [SC520E]:
// ERR: continued_line.k:24:7: error [SC520E]:
// WARN: continued_line.k:8:9: warning [SC520W]: a newline ends a statement: an operator that continues the line above belongs at the end of that line
// WARN: continued_line.k:10:9: warning [SC520W]:
// WARN: continued_line.k:12:9: warning [SC520W]:
// WARN: continued_line.k:14:9: warning [SC520W]:
// WARN: continued_line.k:15:9: warning [SC520W]:
// WARN: continued_line.k:22:6: warning [SC520W]:
// WARN: continued_line.k:24:7: warning [SC520W]:
// CHECK: continued_line.k:30:9: warning [SC268W]: expression result unused; the statement has no effect
// CHECK: continued_line.k:33:9: warning [SC268W]:
// CHECK: continued_line.k:37:9: warning [SC268W]:
// CHECK: continued_line.k:39:5: warning [SC268W]:
// CHECK: continued_line.k:40:5: warning [SC268W]:
// CHECK: continued_line.k:41:5: warning [SC268W]:
// CHECK: continued_line.k:42:5: warning [SC268W]:
// CHECK: continued_line.k:46:5: warning [SC268W]:
// ERR: continued_line.k:62:5: error [SC520E]:
// WARN: continued_line.k:62:5: warning [SC520W]:
