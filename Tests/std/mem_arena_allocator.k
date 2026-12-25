// std::mem has ArenaAllocator, the interface that `@allocator(A)` on a class or
// struct asks of `A`.
//
// RUN: %kairo %s --type-check-only
// RUN: { %kairo %s --type-check-only -D WRONG 2>&1 || true; } | %FileCheck %s

import std::mem::{
    ArenaAllocator,
    Global,
}

fn <A impl ArenaAllocator> opened() -> usize {
    return A::arena_open()
}

fn main() -> i32 {
    eval if defined!(WRONG) {
        // CHECK: mem_arena_allocator.k:[[#@LINE+1]]:{{[0-9]+}}: error [{{[A-Z0-9]+}}]: {{.*}}ArenaAllocator
        return opened<Global>() as i32
    }

    return 0
}
