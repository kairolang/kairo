// The code actions of a file while the last run is of older texts. With a line
// added above a diagnostic and a run that takes long, the quick fix edits the
// line the diagnostic is on now, or is not offered; with a macro of another file
// changed, its expansion is of the new body, or is not offered. While the file
// does not parse below the diagnostic, whose line is as it was, the fix is offered.
// Driven by inputs/fix_on_moved_line.py over a scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/fix_on_moved_line.py %lsp_dev %kals | %FileCheck %s
// CHECK: opened: fix right, expansion right
// CHECK-NEXT: a line added above, before the run: fix right or not offered
// CHECK-NEXT: after the run: fix right
// CHECK-NEXT: the macro changed, before the run: expansion right or not offered
// CHECK-NEXT: after the run: expansion right
// CHECK-NEXT: a syntax error below: fix right
// CHECK-NEXT: clean shutdown: yes
