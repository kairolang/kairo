// `prot` on an import in a nested block is the same error as `pub`, with a
// fix-it removing it, and the import still binds privately in its block.

fn g() {
    if true {
        prot import std::io
        io::println("x")
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error [R0[0-79]"
// CHECK: prot_in_nested_block.k:6:9: error [R080E]: an import inside a block is seen only in that block, so nothing re-exports it; remove the visibility
// CHECK: fix-it:"{{.*}}prot_in_nested_block.k":{6:9-6:13}:""
