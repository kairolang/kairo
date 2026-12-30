// mono_bodies/main.k -- exit 50
// Bodies a unit compiles although another unit defines them, without
// optimization: an `@always_inline` one, one evaluated at compile time and one
// its result type is taken from. ua and ub both call all three, and each
// reaches an instance neither names. The build still defines every instance
// once, in ua.
import ua
import ub
fn main() -> i32 {
    return ua::use_a() + ub::use_b()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-nm
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 50
// RUN: %nm --defined-only -C %t.d/ua.o | %FileCheck %s --check-prefix=UA
// UA-DAG: gen::leaf<gen::Wrap<int>>(
// UA-DAG: gen::dleaf<gen::Wrap<int>>(
// RUN: %nm --defined-only -C %t.d/ub.o | %FileCheck %s --check-prefix=UB --implicit-check-not=gen::
// UB: ub::use_b()
