// `@cxx::delete` of a Kairo record that C++ made, on a link whose C++ `operator new` is not
// the global allocator (`--heaplib=libc`, and by default on macOS and NetBSD, where the runtime does
// not override it).
// `make_one<N>` is a header template: instantiated here, its `new T()` sees N without
// allocation operators and takes the block from `::operator new`, while the `@cxx::delete`
// frees it through the allocation cell of N, the global allocator's. The block goes back to a
// heap it did not come from and the program dies. delete_ref_operand.k is the same program on
// the default heap, where the two are one.

ffi "c++" import "vector"
ffi "c++" import "delete_ref_operand.h"

struct N { var x: i32 = 0 }

fn main() -> i32 {
    var v: cxx::std::vector<unsafe *N>
    v.push_back(make_one<N>())
    @cxx::delete v[0];
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// XFAIL: *
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --heaplib=libc -o %t.exe --cache-dir %t.d
// RUN: %t.exe
