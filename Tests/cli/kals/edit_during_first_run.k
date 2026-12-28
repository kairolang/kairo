// A file main.k imports is edited, or closed with an edit that was never saved,
// while the first check of the project runs. The server does not know yet that
// the graph holds the file, and the check was given the text before: the entry
// is checked once more when it lands, and the errors shown are those of the text
// there is. Driven by inputs/edit_during_first_run.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/edit_during_first_run.py %lsp_dev %kals 1 edited | %FileCheck %s --check-prefixes=EDITED,CHECK
// RUN: python3 %S/inputs/edit_during_first_run.py %lsp_dev %kals 0 edited | %FileCheck %s --check-prefixes=EDITED,CHECK
// RUN: python3 %S/inputs/edit_during_first_run.py %lsp_dev %kals 1 closed | %FileCheck %s --check-prefixes=CLOSED,CHECK
// RUN: python3 %S/inputs/edit_during_first_run.py %lsp_dev %kals 0 closed | %FileCheck %s --check-prefixes=CLOSED,CHECK
// EDITED: edited while the first check runs: yes
// EDITED-NEXT: errors: 1 in dep.k, 0 in main.k
// CLOSED: closed while the first check runs: yes
// CLOSED-NEXT: errors: 0 in dep.k, 0 in main.k
// CHECK-NEXT: at rest: yes
// CHECK-NEXT: clean shutdown: yes
