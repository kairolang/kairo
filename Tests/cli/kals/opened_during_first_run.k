// A file opened while the first check of its project runs answers once that check
// lands, with no edit: hover, colors, a quick fix and a macro's expansion. So it
// does in a project so large that only open files are indexed, and where the live
// worker cannot make a copy of itself to try the text in. A buffer that is not
// the text on disk is checked, and answers from its own text.
// Driven by inputs/opened_during_first_run.py over a scripted LSP session

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 1 same | %FileCheck %s
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 0 same | %FileCheck %s
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 1 other | %FileCheck %s
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 0 other | %FileCheck %s
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 1 large | %FileCheck %s
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 0 large | %FileCheck %s
// RUN: python3 %S/inputs/opened_during_first_run.py %lsp_dev %kals 1 no-copy | %FileCheck %s
// CHECK: opened before the first check landed: yes
// CHECK-NEXT: hover: right
// CHECK-NEXT: colors: yes
// CHECK-NEXT: actions: expand, fix
// CHECK-NEXT: at rest: yes
// CHECK-NEXT: clean shutdown: yes
