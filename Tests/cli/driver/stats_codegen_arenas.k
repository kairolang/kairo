// A unit's token lists go back to the allocator once clang has its copy of
// them: kept until the process ends, they are the largest part of a big
// build's memory. --print-stats counts what the arenas still hold.

import std::io

fn main() -> i32 {
    io::println("x")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The first report is Sema's, before any stream; the second is code
// generation's.
// RUN: rm -f %t.o
// RUN: %kairo %s -c -o %t.o --print-stats 2>&1 | %FileCheck %s
// CHECK: [stats] mem: codegen arenas: {{ *}}0 B held of 0 B allocated
// CHECK: [stats] mem: codegen arenas: {{ *}}0 B held of {{[1-9][0-9]*}} B allocated
