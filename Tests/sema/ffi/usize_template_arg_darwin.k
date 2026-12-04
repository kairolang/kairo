// On Darwin size_t is `unsigned long` and uint64_t `unsigned long long`. A C++
// template instance over usize / isize names the specialization over size_t /
// ptrdiff_t, the types its members come back as, so begin() and end() of one
// object are one pointer type and a call deducing one iterator from both
// compiles. An instance over u64 / i64 stays the uint64_t / int64_t one.

// REQUIRES: sysroot-arm64-macosx, sysroot-x86_64-macosx
// RUN: rm -rf %t.d && %kairo %s --target=arm64-apple-macosx11.0 -c -o %t.arm.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=OBJ --allow-empty
// RUN: rm -rf %t.d && %kairo %s --target=x86_64-apple-macosx10.15 -c -o %t.x86.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=OBJ --allow-empty
// OBJ-NOT: error
// RUN: { %kairo %s --target=arm64-apple-macosx11.0 --print-ir 2>&1 || true; } | %FileCheck %s
// CHECK: int main() noexcept {
// CHECK: ::PtrVec<{{unsigned long|decltype\(sizeof\(0\)\)}}, 4U> sizes
// CHECK: ::PtrVec<{{long|decltype\(.*\)}}, 4U> diffs
// CHECK: ::PtrVec<unsigned long long, 4U> wides
// CHECK: ::PtrVec<long long, 4U> swides

ffi "c++" import "usize_template_arg.h"

fn main() -> i32 {
    var sizes  = PtrVec<usize, 4>()
    var diffs  = PtrVec<isize, 4>()
    var wides  = PtrVec<u64, 4>()
    var swides = PtrVec<i64, 4>()
    sizes.push_back(1)
    diffs.push_back(-1)
    wides.push_back(2)
    swides.push_back(-2)
    var n = span_of(sizes.begin(), sizes.end())
    n += span_of(diffs.begin(), diffs.end())
    n += span_of(wides.begin(), wides.end())
    n += span_of(swides.begin(), swides.end())
    return n
}
