// One edit starts one run, and nothing more while nothing changes, on a graph
// whose files are within the limit for indexing the whole project and whose
// inputs (the module.k files read for a library's pin with them) are over it.
// Whether the project is indexed is the worker's answer: a server that counts
// for itself disagrees with it here and asks for another run after every run.
// A live worker answers as a run does: it indexes the project's files too.
// A graph that shrinks back under the limit takes one run more, which indexes
// the files the wide runs did not walk. Driven by
// inputs/pinned_graph_settles.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/pinned_graph_settles.py %lsp_dev %kals | %FileCheck %s
// CHECK: a project's entry, a process per run
// CHECK-NEXT: more than 96 inputs, at most 96 of them files: yes
// CHECK-NEXT: one edit: runs 1, project files indexed 36
// CHECK-NEXT: grown over the limit: runs 1, project files indexed 1
// CHECK-NEXT: an edit there: runs 1, project files indexed 1
// CHECK-NEXT: back under it: runs 2, project files indexed 36
// CHECK-NEXT: one more edit: runs 1, project files indexed 36
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: a project's entry, a live worker
// CHECK-NEXT: more than 96 inputs, at most 96 of them files: yes
// CHECK-NEXT: one edit: runs 1, project files indexed 36
// CHECK-NEXT: grown over the limit: runs 1, project files indexed 1
// CHECK-NEXT: back under it: runs 1, project files indexed 36
// CHECK-NEXT: clean shutdown: yes
// CHECK-NEXT: a file no entry lists, beside a live worker
// CHECK-NEXT: more than 96 inputs, at most 96 of them files: yes
// CHECK-NEXT: one edit: runs 1, project files indexed 36
// CHECK-NEXT: clean shutdown: yes
