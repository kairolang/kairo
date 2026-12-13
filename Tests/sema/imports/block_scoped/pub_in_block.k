// An import in a block is seen in that block only, so nothing can re-export
// it: a visibility before it is an error, with a fix-it that
// removes it.

fn f() {
    pub import std::io
    io::println("x")
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning ["
// CHECK: pub_in_block.k:6:5: error [R080E]: an import inside a block is seen only in that block, so nothing re-exports it; remove the visibility
// CHECK: fix-it:"{{.*}}pub_in_block.k":{6:5-6:8}:""
