// Allocator scopes in 16-bit code: a block goes back to the allocator that
// made it, freed or resized in the scope or after it closed, and a block of
// the global heap freed inside a scope goes back to the global heap.

import builtin::base::alloc::*

static frees: i32
static arena:  [u8; 4096]
static cursor: usize

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cursor, align)
        cursor = at + size
        unsafe { return (&arena[0] as unsafe *u8) + at }
    }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { frees += 1 }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Bump>(ptr, o, n, align)
    }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return cursor }
    pub static fn leave(m: usize) { cursor = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe { return (&arena[0] as unsafe *u8, (&arena[0] as unsafe *u8) + 4096) }
    }
}

@set_scoped_allocator(Bump)
fn made_inside(outer: unsafe *u8) -> unsafe *u8 {
    unsafe {
        var unsafe *p = @alloc(size: 16, align: 8)
        @free(size: 16, align: 8) p
        @free(size: 16, align: 8) outer
        return @alloc(size: 16, align: 8)
    }
}

fn main() -> i32 {
    unsafe {
        var unsafe *g = @alloc(size: 16, align: 8)
        var unsafe *p = made_inside(g)
        const open = frees
        p = @resize(size: 16, new_size: 32, align: 8) p
        const moved = frees
        @free(size: 32, align: 8) p
        crash!(f"frees in the scope {open}, after a resize {moved}, after a free {frees}; scope16 done")
    }
}

// CHECK: frees in the scope 1, after a resize 2, after a free 3; scope16 done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.disk %t.s1 %t.s2@1 --until "scope16 done" | %FileCheck %s
