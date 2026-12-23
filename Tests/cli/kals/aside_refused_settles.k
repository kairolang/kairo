// A text that invokes another file's macro is tried in a copy of the live
// worker first. Where no copy can be made it is kept without the trial: one
// answer to the request that asked for the copy, one to the request that keeps
// the text, and nothing more while nothing changes. (One alone when the syntax
// pass is too late to ask for the trial.) A server that forgets that the trial
// was refused asks for it again after every answer, and never checks the text.
// Driven by inputs/aside_refused_settles.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: system-linux
// RUN: python3 %S/inputs/aside_refused_settles.py %lsp_dev %kals | %FileCheck %s
// CHECK: answers to one edit: {{[12]$}}
// CHECK-NEXT: the text is checked: yes
// CHECK-NEXT: clean shutdown: yes
