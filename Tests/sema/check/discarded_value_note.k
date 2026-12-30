// The note of SC268W is for a line that reads as the rest of the line above:
// it opens with an operator or `(` and code stands directly above it.

fn plain(a: i32, b: i32) {
    var x = a
    x + 1
    x
    var y = a
        + b
    var z = y
    (z)

    -z
    // nothing to continue
    -z
}

fn first(a: i32) {
    -a
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=I900N
// CHECK: discarded_value_note.k:6:5: warning [SC268W]
// CHECK: discarded_value_note.k:7:5: warning [SC268W]
// CHECK: discarded_value_note.k:9:9: warning [SC268W]
// CHECK: discarded_value_note.k:9:9: note [I900N]: a newline ends a statement
// CHECK: discarded_value_note.k:11:6: warning [SC268W]
// CHECK: discarded_value_note.k:11:6: note [I900N]: a newline ends a statement
// CHECK: discarded_value_note.k:13:5: warning [SC268W]
// CHECK: discarded_value_note.k:15:5: warning [SC268W]
// CHECK: discarded_value_note.k:19:5: warning [SC268W]
