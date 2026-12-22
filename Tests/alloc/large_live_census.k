// The live check's memory lines (KAIRO_LIVE_DEBUG, Native/Shims.hh
// heap_census) count every heap block in use, the large blocks the runtime
// maps outside mimalloc included (rt/heap.h).

ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"

import std::io

class Holder {
    pub var big: [usize]
}

fn in_use() -> usize {
    var now = kairo::HeapCensus()
    kairo::heap_census(&now)
    return now.in_use
}

fn main() -> i32 {
    var h      = Holder()
    var before = in_use()
    for var i = 0; i < 40000; i += 1 { // 320 KB: a mapped block
        h.big.push(0)
    }

    var held = in_use()
    io::println(f"counted {held >= before + 320000}")

    h.big = [0]
    io::println(f"after free {in_use() < held - 300000}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, host-linux
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d -I %S/../../Compiler --ffi-include %S/../../Lib/llvm-runtimes/llvm/include --ffi-include %llvm_gen_include --cxx-define LLVM_DISABLE_ABI_BREAKING_CHECKS_ENFORCING=1
// RUN: %t.exe | %FileCheck %s
// CHECK: counted true
// CHECK-NEXT: after free true
