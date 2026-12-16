// The live check's dangling-pointer scan (KAIRO_LIVE_DEBUG, Native/Shims.hh
// heap_scan_report) reads every heap block in use, the large blocks the
// runtime maps outside mimalloc included (rt/heap.h): a vector of more than
// 128 KiB holding a pointer into a freed tree is reported, and so is the
// small block that holds that vector.

ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"

import builtin::base::alloc::*
import std::io

class Holder {
    pub var big: [usize]
}

fn scan(const dead: kairo::AddrRanges) -> usize {
    var own    = kairo::AddrRanges()
    var where_ = kairo::AddrRanges()
    own.seal()
    where_.seal()
    var total: usize = 0
    var rep = kairo::std::from_std_string<string>(
        kairo::heap_scan_report(dead, own, where_, 4, &total),
    )

    io::print(rep)
    return total
}

fn main() -> i32 {
    // The "freed tree": any range works, the scan only compares addresses.
    var unsafe *tree = @alloc(size: 64, align: 8)
    var        at    = (tree as usize) + 16
    var        dead  = kairo::AddrRanges()
    dead.add(
        unsafe (tree as unsafe *const void),
        64,
        dead.label(kairo::std::to_std_string("the tree")),
    )

    dead.seal()

    var h = Holder()
    for var i = 0; i < 40000; i += 1 { // 320 KB: a mapped block
        h.big.push(0)
    }

    h.big[31000] = at
    var total = scan(dead)
    io::println(f"total {total}")

    // freed: no longer walked
    h.big = [0]
    io::println(f"after free {scan(dead)}")
    @free(size: 64, align: 8) tree
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, host-linux
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d -I %S/../../Compiler --ffi-include %S/../../Lib/llvm-runtimes/llvm/include --ffi-include %llvm_gen_include --cxx-define LLVM_DISABLE_ABI_BREAKING_CHECKS_ENFORCING=1
// RUN: %t.exe | %FileCheck %s
// CHECK: , 1 words point into a freed tree
// CHECK-NEXT: {{^}}  the heap: block 0x{{[0-9a-f]+}}010 of {{[0-9]+}} B, word at +{{248000|248008}} -> {{0x[0-9a-f]+}} in the tree
// CHECK-NEXT: {{^}}      held by the heap: block {{0x[0-9a-f]+}} of {{[0-9]+}} B, word at +0
// CHECK: total 1
// CHECK: , 0 words point into a freed tree
// CHECK: after free 0
