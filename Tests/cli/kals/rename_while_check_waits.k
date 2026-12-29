// Two project entries over one lib.k. An edit moves a declaration in lib.k down
// and makes both graphs due for a whole check, and edits of a file that only the
// second entry holds keep its check waiting after the first entry's is done. A
// rename asked for from the first entry then either is refused for the moment or
// has the uses in the second entry's files, and once nothing is due it has them.
// Driven by inputs/rename_while_check_waits.py over a scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/rename_while_check_waits.py %lsp_dev %kals | %FileCheck %s
// CHECK: before the edit: every use
// CHECK-NEXT: while the second entry is typed in: refused for now, or every use
// CHECK-NEXT: with nothing due: every use
// CHECK-NEXT: clean shutdown: yes
