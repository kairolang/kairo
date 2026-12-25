// Three entries import a file whose text invokes another file's macro. Two of
// them have a live worker; the first gave its own up to the third and is run as
// a process. One edit of the shared file is one run of that entry: what the two
// workers find out about the text, and keep, gives it nothing to check again.
// Driven by inputs/kept_text_without_worker.py over a scripted LSP session.
// REQUIRES: system-linux

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/kept_text_without_worker.py %lsp_dev %kals | %FileCheck %s
// CHECK: workers: 2
// CHECK-NEXT: edit 1: runs of one.k 1, errors in one.k, two.k, three.k
// CHECK-NEXT: edit 2: runs of one.k 1, errors in none
// CHECK-NEXT: clean shutdown: yes
