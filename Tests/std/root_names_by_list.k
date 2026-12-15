// The std root re-exports a fixed list, never a whole module: the allocation
// API stays std::mem's, so std::destroy is no member of the root while
// mem::destroy under `import std::mem` is the same function.

import std
import std::mem

fn main() -> i32 {
    var *p = @create i32(4)
    std::destroy(p)
    var *q = @create i32(5)
    mem::destroy(q)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: root_names_by_list.k:10:10: error [R025E]: no member named 'destroy' in module 'std'
