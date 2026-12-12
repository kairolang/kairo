// vec-stack (Optimize/VecStack.k) takes the frame block only with no
// allocator scope open, so the block stands for one of the global heap.
// Inside a scope the vector's block comes from the scope as it would
// without the pass; a vector that leaves the frame inside a scope gets its
// heap block from the global heap, as its growth would; one destroyed
// inside a scope frees nothing through it. Each case prints the bump
// arena's calls and the vector's contents, which are the same with the
// pass and without it:
//
//   built_inside     built and dropped inside @set_scoped_allocator
//   grows_inside     built before the scope, grown past its frame block
//                    inside it, read after the scope closes
//   dropped_inside   built before the scope, moved into it and dropped there
//
// Built at -O0, -O2, -O3 and -O2 with the pass off; the four outputs are
// the same.

import builtin::base::alloc::*
import std::io::println

static arena:       [u8; 65536]
static cursor:      usize       = 0
static bump_allocs: i32         = 0
static bump_frees:  i32         = 0

fn arena_base() -> unsafe *u8 {
    unsafe {
        return &arena[0] as unsafe *u8
    }
}

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cursor, align)
        cursor = at + size
        bump_allocs += 1
        return arena_base() + at
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        bump_frees += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Bump>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        var unsafe *p = Bump::alloc(size, align)
        __builtin_set_mem(p, 0 as byte, size)
        return p
    }

    pub static fn enter() -> usize {
        return cursor
    }

    pub static fn leave(m: usize) {
        cursor = m
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (arena_base(), arena_base() + 65536)
    }
}

fn counts() -> string {
    return f"allocs {bump_allocs} frees {bump_frees}"
}

@no_inline
fn built_inside(n: i32) -> i32 {
    var s: i32 = 0
    @set_scoped_allocator(Bump)
    {
        var v: [i32] = [n, n + 1, n + 2]
        for var i: i32 = 0; i < n; ++i {
            v.push(i)
        }

        for *x in v {
            s += *x
        }
    }

    return s
}

// SC368E rejects a growth of `v` written inside a scope `v` outlives. A
// scope can still be open around one: the guard is movable, so a call may
// open a scope and return with it open. open_scope parks the guard in
// `held` (reserved beforehand, so the push allocates nothing) and
// close_scope drops it.
static held: [__builtin_set_scoped_allocator<Bump>]

@no_inline
fn open_scope() {
    held.push(__builtin_set_scoped_allocator<Bump>())
}

@no_inline
fn close_scope() {
    held.clear()
}

@no_inline
fn grows_inside(n: i32) -> i32 {
    var v: [i32] = [1, 2, 3]
    open_scope()
    for var i: i32 = 0; i < n; ++i {
        v.push(i * 10)
    }

    close_scope()

    var s: i32 = 0
    for *x in v {
        s += *x
    }

    return s + (v.size() as i32) * 1000
}

@no_inline
fn dropped_inside(n: i32) -> i32 {
    var v: [i32] = [n, n * 2]
    var s: i32   = v[1]
    @set_scoped_allocator(Bump)
    {
        var w = v
        s += w[0] + (w.size() as i32)
    }

    return s
}

fn main() -> i32 {
    held.reserve(4)
    println(f"built_inside {built_inside(5)} {counts()}")
    println(f"built_inside {built_inside(40)} {counts()}")
    println(f"grows_inside {grows_inside(5)} {counts()}")
    println(f"grows_inside {grows_inside(40)} {counts()}")
    println(f"dropped_inside {dropped_inside(7)} {counts()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o0 %t.o2 %t.o3 %t.off
// RUN: %kairo %s -O0 -o %t.exe && %t.exe > %t.o0
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe && %t.exe > %t.o2
// RUN: rm -f %t.exe
// RUN: %kairo %s -O3 -o %t.exe && %t.exe > %t.o3
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 --disable-kairo-pass=vec-stack -o %t.exe && %t.exe > %t.off
// RUN: diff %t.o0 %t.o2
// RUN: diff %t.o0 %t.o3
// RUN: diff %t.o0 %t.off
// RUN: %FileCheck %s < %t.o2
// The three functions under test are placed (whether the frame is used is
// decided at run time); the guard helpers, which grow the global `held`,
// are not.
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/vec_stack_scope_run.ll

// CHECK:      built_inside 28 allocs 1 frees 1
// CHECK-NEXT: built_inside 903 allocs 4 frees 4
// CHECK-NEXT: grows_inside 8106 allocs 4 frees 4
// CHECK-NEXT: grows_inside 50806 allocs 4 frees 4
// CHECK-NEXT: dropped_inside 23 allocs 4 frees 4

// IR-LABEL: define {{.*}}@_ZN19vec_stack_scope_run12built_insideEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_scope_run10open_scopeEv(
// IR-NOT:   !kairo.vec.placed
// IR:       {{^}}}

// IR-LABEL: define {{.*}}@_ZN19vec_stack_scope_run11close_scopeEv(
// IR-NOT:   !kairo.vec.placed
// IR:       {{^}}}

// IR-LABEL: define {{.*}}@_ZN19vec_stack_scope_run12grows_insideEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_scope_run14dropped_insideEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
