// --explain states what the compiler does: an unmarked @inout argument is an
// error (there is no warning form), and the shorthand lint says why it
// warns and shows both spellings that satisfy it.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --explain SC097E | %FileCheck %s --check-prefix=INOUT
// INOUT:     argument must be a marked, mutable lvalue
// INOUT-NOT: warning
// INOUT:     inc(&x)
//
// RUN: { %kairo --explain SC097W 2>&1 || true; } | %FileCheck %s --check-prefix=NOWARN
// NOWARN-NOT: accepted with a warning
//
// RUN: %kairo --explain SC226W | %FileCheck %s --check-prefix=SHORT
// SHORT: nothing on the declaration line says so
// SHORT: var p: *i32 = &x
// SHORT: -A SC226
//
// Plain text into a pipe or a file: no escape bytes, with or without
// --no-color and NO_COLOR (a bare --explain builds no invocation, so the
// colour decision is taken from the parsed flags).
// RUN: %kairo --explain SC226W > %t.plain
// RUN: not grep -q -P '\x1b' %t.plain
// RUN: %kairo --no-color --explain SC226W > %t.nc
// RUN: not grep -q -P '\x1b' %t.nc
// RUN: env NO_COLOR=1 %kairo --explain SC226W > %t.env
// RUN: not grep -q -P '\x1b' %t.env
