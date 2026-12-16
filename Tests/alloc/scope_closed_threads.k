ffi "c" import "pthread.h"

import builtin::base::alloc::*
import std::io::println

// Each worker thread has a scoped allocator of its own over its own part of
// a static pool, makes blocks in a scope, and frees and resizes them after
// the scope closed; a third thread never opens a scope and churns the global
// heap at the same time. A closed scope's blocks are routed by the stack of
// the thread that made them, and a thread that never opened a scope stays on
// the global path.
static pool: [u8; 131072]

eval PART:   usize = 65536
eval ROUNDS: i32   = 2000

static cur:    [usize; 2]
static allocs: [i32; 2]
static frees:  [i32; 2]
static moves:  [i32; 2]
static failed: [i32; 3]

fn base(k: usize) -> unsafe *u8 {
    unsafe {
        return (&pool[0] as unsafe *u8) + k * PART
    }
}

fn in_part(k: usize, p: unsafe *const u8) -> bool {
    var a  = p as usize
    var lo = base(k) as usize
    return a >= lo && a < lo + PART
}

fn addr(p: unsafe *u8) -> usize {
    return p as usize
}

fn ptr(a: usize) -> unsafe *u8 {
    unsafe {
        return a as unsafe *u8
    }
}

// A bump allocator per part; it wraps around, since every block is freed
// before the next round.
fn part_alloc(k: usize, size: usize, align: usize) -> unsafe *u8 {
    var at = align_up(cur[k], align)
    if at + size > PART {
        at = 0
    }

    cur[k] = at + size
    allocs[k] += 1
    return base(k) + at
}

fn part_free(k: usize, p: unsafe *u8) {
    if !in_part(k, p) {
        failed[k] += 1
    }

    frees[k] += 1
}

fn part_realloc(k: usize, p: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
    if !in_part(k, p) {
        failed[k] += 1
    }

    moves[k] += 1
    var unsafe *q = part_alloc(k, n, align)
    __builtin_copy(q, p, if o < n => o else => n)
    return q
}

class Part0 {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return part_alloc(0, size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        part_free(0, ptr)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return part_realloc(0, ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return part_alloc(0, size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (base(0), base(0) + PART)
    }
}

class Part1 {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return part_alloc(1, size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        part_free(1, ptr)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return part_realloc(1, ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return part_alloc(1, size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        return (base(1), base(1) + PART)
    }
}

@set_scoped_allocator(Part0)
fn make0(n: usize) -> usize {
    return addr(@alloc(size: n, align: 8))
}

@set_scoped_allocator(Part1)
fn make1(n: usize) -> usize {
    return addr(@alloc(size: n, align: 8))
}

fn work(k: usize) {
    for var i = 0; i < ROUNDS; i += 1 {
        var unsafe *p = ptr(if k == 0 => make0(24) else => make1(24))
        if !in_part(k, p) {
            failed[k] += 1
        }

        unsafe {
            *(p as unsafe *u64) = (i as u64) * 3u64
        }

        // Global blocks made and freed while this thread has a retired frame.
        var unsafe *g = @alloc(size: 40, align: 8)
        if in_part(0, g) || in_part(1, g) {
            failed[k] += 1
        }

        var unsafe *q = @resize(size: 24, new_size: 96, align: 8) p
        if !in_part(k, q) {
            failed[k] += 1
        }

        unsafe {
            if *(q as unsafe *u64) != (i as u64) * 3u64 {
                failed[k] += 1
            }
        }

        @free(size: 40, align: 8) g
        @free(size: 96, align: 8) q
    }
}

fn worker(arg: unsafe *void) -> unsafe *void {
    var k: usize = 0
    unsafe {
        k = arg as usize
    }

    work(k)
    return &null
}

fn churn(arg: unsafe *void) -> unsafe *void {
    for var i = 0; i < ROUNDS * 4; i += 1 {
        var        n  = ((i % 60) * 16 + 8) as usize
        var unsafe *g = @alloc(size: n, align: 8)
        if in_part(0, g) || in_part(1, g) {
            failed[2] += 1
        }

        @free(size: n, align: 8) g
    }

    return &null
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn main() -> i32 {
    var t: [pthread_t; 3]
    unsafe {
        pthread_create(unsafe &t[0], &null, worker, 0usize as unsafe *void)
        pthread_create(unsafe &t[1], &null, worker, 1usize as unsafe *void)
        pthread_create(unsafe &t[2], &null, churn, &null)
        for var i = 0; i < 3; i += 1 {
            pthread_join(t[i], &null)
        }
    }

    for var k: usize = 0; k < 2; k += 1 {
        check(
            failed[k] == 0,
            f"thread {k}: every block stayed with its allocator",
        )

        check(
            allocs[k] == ROUNDS * 2,
            f"thread {k}: one block and one move per round",
        )

        check(
            moves[k] == ROUNDS,
            f"thread {k}: every resize after the scope closed reached the allocator",
        )

        check(
            frees[k] == ROUNDS,
            f"thread {k}: every free after the scope closed reached the allocator",
        )
    }

    check(failed[2] == 0, "the thread with no scope only saw global blocks")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2 %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
