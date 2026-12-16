// `cxx::std::make_pair(a, b)` is typed as the `pair<A, B>` clang
// substitutes, not as the declared `pair<typename __unwrap_ref_decay<T1>::type,
// ...>` whose arguments import opaque: the result converts to the pair type
// written out, binds a `pair` parameter, and is a `DenseMap<pair<...>, V>`
// key.

ffi "c++" import "utility"
ffi "c++" import "llvm/ADT/DenseMap.h"

fn sum(p: cxx::std::pair<i32, i32>) -> i32 {
    return p.first + p.second
}

fn written(p: unsafe *const i32) -> i32 {
    var key = cxx::std::make_pair(p, 1 as i32)
    var back: cxx::std::pair<unsafe *const i32, i32> = key
    return back.second
}

fn keyed(m: unsafe *llvm::DenseMap<cxx::std::pair<unsafe *const i32, i32>, u32>,
         p: unsafe *const i32) -> bool {
    var key = cxx::std::make_pair(p, 1 as i32)
    return m->find(key) != m->end()
}

fn main() -> i32 {
    var a = cxx::std::make_pair(1 as i32, 2 as i32)
    return sum(a) + sum(cxx::std::make_pair(3 as i32, 4 as i32))
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only -I %S/../../../Lib/llvm-runtimes/llvm/include -I %llvm_gen_include 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// DIAG-NOT: type-parameter
