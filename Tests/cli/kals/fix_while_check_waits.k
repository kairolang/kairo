// The file main.k uses a private member and a macro of a.k. An edit of a.k is
// checked first, and main.k waits for the whole check with the diagnostics and
// the expansion from before it. A code action asked for in between puts `pub`
// on the member's line and inserts the macro's body as it is, or is not
// offered; once nothing is due it is offered.
// Driven by inputs/fix_while_check_waits.py over a scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/fix_while_check_waits.py %lsp_dev %kals | %FileCheck %s
// CHECK: before an edit: fix right, expansion right
// CHECK-NEXT: the member moved, main.k waits: right or not offered
// CHECK-NEXT: with nothing due: fix right, expansion right
// CHECK-NEXT: the macro changed, main.k waits: right or not offered
// CHECK-NEXT: with nothing due: fix right, expansion right
// CHECK-NEXT: clean shutdown: yes
