// A program and a library it loads each have a heap of their own, and a block
// may be freed or grown by the one that did not make it. Large blocks: one
// that is a mapping is unmapped or remapped by either side without touching
// the other's bookkeeping, and one the maker's allocator holds goes back to
// it, whatever the bytes before it say. A 4096-aligned one is always the
// allocator's.

import std::io::println

ffi "c" fn made(n: usize) -> unsafe *u8
ffi "c" fn give_back(p: unsafe *u8, n: usize)
ffi "c" fn grow(p: unsafe *u8, old: usize, size: usize, align: usize) -> unsafe *u8
ffi "c" fn made_page(n: usize) -> unsafe *u8
ffi "c" fn give_back_page(p: unsafe *u8, n: usize)
ffi "c" fn sized_free(p: unsafe *u8, n: usize)
ffi "c" fn made_inside(n: usize) -> unsafe *u8
ffi "c" fn still_mapped(p: unsafe *u8) -> bool

const MIB: usize = 1048576

fn main() -> i32 {
    unsafe {
        // The maker frees one of its own after the other side freed one, both
        // ways round. First, while 8 MiB blocks are still mappings on both
        // sides.
        var c = @alloc(size: 8 * MIB, align: 8)
        var d = @alloc(size: 8 * MIB, align: 8)
        var a = made(8 * MIB)
        var b = made(8 * MIB)

        // The two words before a mapped block, kept to stand before a block
        // that is not one. 8-aligned, so they say the block is 16 bytes into
        // its page, as the allocator's large blocks are: the range they name
        // is one a system would unmap.
        var h    = @alloc(size: 8 * MIB, align: 8)
        var slot = *((h as usize - 16) as unsafe *usize)
        var len  = *((h as usize - 8) as unsafe *usize)
        @free(size: 8 * MIB, align: 8) h

        @free(size: 8 * MIB, align: 8) b
        give_back(a, 8 * MIB)
        give_back(d, 8 * MIB)
        @free(size: 8 * MIB, align: 8) c

        var g = made(MIB)
        g[0]       = 7
        g[MIB - 1] = 7
        g          = grow(g, MIB, 16 * MIB, 8)
        if g[0] != 7 || g[MIB - 1] != 7 {
            return 1
        }

        @free(size: 16 * MIB, align: 8) g

        for n in [1000, 65536, 1048576] {
            var p = made(n as usize)
            p[n as usize - 1] = 1
            @free(size: n as usize, align: 8) p
        }

        // A block of the library's allocator 16 bytes into a page, where a
        // mapped block starts, behind the two words of a real one.
        var m = made_inside(MIB)
        *((m as usize - 16) as unsafe *usize) = slot
        *((m as usize - 8) as unsafe *usize)  = len
        @free(size: MIB, align: 8) m
        if !still_mapped(m) {
            return 2
        }

        // A block of the allocator's too big for its arenas has a mapping to
        // itself.
        give_back(made(300 * MIB), 300 * MIB)
        var huge = made(300 * MIB)
        @free(size: 300 * MIB, align: 8) huge

        // 4096-aligned blocks start on a page, and the page below one need not
        // be readable.
        for n in [MIB, 64 * MIB, 300 * MIB] {
            var size = n as usize
            var p    = made_page(size)
            p[size - 1] = 5
            p           = grow(p, size, size + MIB, 4096)
            if p[size - 1] != 5 {
                return 5
            }

            @free(size: size + MIB, align: 4096) p
            @free(size: size, align: 4096) (made_page(size))
            give_back_page(@alloc(size: size, align: 4096), size)
        }

        // An object of an earlier release, linked in, frees by size.
        sized_free(@alloc(size: MIB, align: 8), MIB)
        sized_free(@alloc(size: 8 * MIB, align: 8), 8 * MIB)
        sized_free(made(MIB), MIB)
        sized_free(@alloc(size: MIB, align: 4096), MIB)
    }

    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The loader runs with more static TLS room, as in scope_thread_exit_unload.k.
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %S/inputs/loaded_blocks_library.k --target=x86_64-linux-gnu --shared -O2 \
// RUN:     -o %t.d/libblocks.so --cache-dir %t.d/lib
// RUN: %kairo %s %S/inputs/loaded_blocks_door.c --target=x86_64-linux-gnu -O2 -l dl \
// RUN:     -o %t.d/program --cache-dir %t.d/prog
// RUN: env LD_LIBRARY_PATH=%t.d GLIBC_TUNABLES=glibc.rtld.optional_static_tls=65536 %t.d/program | %FileCheck %s
// Arenas committed block by block leave unreadable pages between blocks.
// RUN: env LD_LIBRARY_PATH=%t.d GLIBC_TUNABLES=glibc.rtld.optional_static_tls=65536 MIMALLOC_ARENA_EAGER_COMMIT=0 %t.d/program | %FileCheck %s
// CHECK: ok
