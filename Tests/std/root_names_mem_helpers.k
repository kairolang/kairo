// std::mem's helpers stay std::mem's: std::destroy_slice is no member of the
// root, while mem::destroy_slice under `import std::mem` frees the block.

import std
import std::mem

fn by_root(@move s: mem::UninitializedSlice<i32>) {
    std::destroy_slice(s)
}

fn by_module(@move s: mem::UninitializedSlice<i32>) {
    mem::destroy_slice(s)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: root_names_mem_helpers.k:8:10: error [R025E]: no member named 'destroy_slice' in module 'std'
