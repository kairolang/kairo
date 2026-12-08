// An import in a block is seen in that block only, so nothing can re-export
// it: a visibility before it is ignored, with a warning and a fix-it that
// removes it.

fn f() {
    pub import std::io
    io::println("x")
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error ["
// CHECK: pub_in_block.k:6:5: warning [R001W]: an import inside a block is seen only in that block, so nothing re-exports it; the visibility is ignored
// CHECK: fix-it:"{{.*}}pub_in_block.k":{6:5-6:8}:""
