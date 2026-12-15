import builtin::base::alloc::*
import std::io::println
fn main() -> i32 {
    for var round = 0; round < 2000; round += 1 {
        var unsafe *a = @alloc(size: 100000, align: 8, in: System)
        a = @resize(size: 100000, new_size: 16, align: 8, in: System) a
        @free(size: 16, align: 8, in: System) a
        var unsafe *b = @alloc(size: 300000, align: 8, in: System)
        b = System::realloc(b, 300000, 200, 8)
        @free(size: 200, align: 8, in: System) b
    }
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// System frees a block of at most 128 words through mimalloc's small-page
// path, which takes the page from the pointer's 64 KiB alignment. A block
// from a larger page shrunk into that range would be freed through the wrong
// page header, so System::resize refuses that shrink and kairo_rt_realloc
// moves the block (rt/alloc.h). Without the guard this crashes within a few
// rounds.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
