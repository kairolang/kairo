// A block resized in place keeps its pointer, and after a grow the bytes past
// its old size are the block's. So AllocModel (Optimize/AllocModel.k) gives
// LLVM no size for a block (allocsize): LLVM takes one as the block's exact
// size, and with the 17 given it took the 24-byte copy below for one that
// cannot touch the block, saw no store between the fill and the copy, and
// copied zeroes. The 42 was lost at -O2.
//
// A 17-byte block's size class holds 24 bytes, so the grow is in place.

import builtin::base::alloc::*
import std::io::println

@no_inline
fn grown_copy(out: unsafe *u8) -> bool {
    var unsafe *p = @alloc(size: 17, align: 8, in: Global)
    if !@resize_in_place(size: 17, new_size: 24, align: 8, in: Global) p {
        @free(size: 17, align: 8, in: Global) p
        return false
    }

    __builtin_set_mem(p, 0 as byte, 24)
    unsafe { *(p + 20) = 42 }
    __builtin_copy(out, p, 24)
    @free(size: 24, align: 8, in: Global) p
    return true
}

fn main() -> i32 {
    var buf: [u8; 24]
    if !grown_copy(unsafe (&buf[0] as unsafe *u8)) {
        println("not grown in place")
        return 1
    }

    println(f"byte 20 is {buf[20]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.ir %t.o0 %t.o2 %t.exe
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/alloc_model_resize.ll

// IR-LABEL: define {{.*}}@_ZN18alloc_model_resize10grown_copyEPh(
// IR:       call {{.*}}@mi_malloc_small(
// IR:       call {{.*}}@kairo_rt_heap_resize(
// IR:       store i8 42
// IR:       {{^}}}
// IR-NOT:   allocsize{{.*}}"alloc-family"="kairo

// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: byte 20 is 42
