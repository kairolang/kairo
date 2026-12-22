// A block of a closed scope that a pthread key destructor frees in a later
// round of the thread's exit still reaches its allocator. In the last round,
// after the scope stack's own release, freeing, growing or allocating calls
// nothing with a pointer it does not own: the block may stay with its
// allocator, and the heap stays intact.
//
// The process's first scope opens before the key is made, so the scope stack's
// key is the older one and runs first in every round.

ffi "c" import "pthread.h"

import builtin::base::alloc::*
import std::io::println

eval POOL: usize = 1048576

static pool:   [u8; 1048576]
static spare:  [u8; 64]
static base:   usize         = 0
static cursor: usize         = 0
static freed:  i32           = 0

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cursor, align)
        cursor = at + size
        unsafe {
            return (base as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        freed += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Bump>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            var unsafe *lo = base as unsafe *u8
            return (lo, lo + POOL)
        }
    }
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

@allocator(Bump)
fn keep() -> usize {
    var unsafe *p = @alloc(size: 64, align: 8)
    __builtin_set_mem(p, 7 as byte, 64)
    return p as usize
}

/// Another allocator, over a range of its own.
class Other {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        unsafe {
            return &spare[0] as unsafe *u8
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Other::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            var unsafe *lo = &spare[0] as unsafe *u8
            return (lo, lo + 64)
        }
    }
}

/// p is freed with a scope of another allocator open over it.
@allocator(Other)
fn free_under_scope(p: usize) {
    free64(p)
}

/// A block freed inside its own scope and one left out of it.
@allocator(Bump)
fn scoped_round() -> usize {
    var unsafe *p = @alloc(size: 32, align: 8)
    unsafe {
        @free(size: 32, align: 8) p
    }

    return @alloc(size: 64, align: 8) as usize
}

fn free64(p: usize) {
    unsafe {
        @free(size: 64, align: 8) (p as unsafe *u8)
    }
}

static late:   pthread_key_t
static until:  usize         = 0
static rounds: usize         = 0
static first:  usize         = 0
static second: usize         = 0
static grown:  usize         = 0
static under:  usize         = 0
static held:   usize         = 0
static done:   bool          = false

/// Sets its key again until round `until`.
fn late_exit(value: unsafe *void) {
    var round: usize = 0
    unsafe {
        round = value as usize
    }

    rounds = round
    if round < until {
        // one round before the last, the block still goes to its allocator
        if round == 3 {
            var before = freed
            free64(second)
            check(freed == before + 1, "a free before the last round was lost")
        }

        unsafe {
            pthread_setspecific(late, (round + 1) as unsafe *void)
        }

        return
    }

    // each block is freed once: where the release runs after every key
    // destructor (Windows), all of these still reach Bump
    free64(first)
    if until == 4 {
        // the last round: the storage is gone, the pointers stay safe to use
        unsafe {
            var unsafe *q = @resize(size: 64, new_size: 4096, align: 8) (grown as unsafe *u8)
            check(q != &null, "resize")
            for var i = 0; i < 64; i += 1 {
                check(*(q + i) == 7u8, "resize lost the block's bytes")
            }

            @free(size: 4096, align: 8) q

            var unsafe *g = @alloc(size: 48, align: 8)
            @free(size: 48, align: 8) g
        }

        free_under_scope(under)

        // the second scope takes over what the first left out, and the box of
        // the released storage stays
        var a      = scoped_round()
        var b      = scoped_round()
        var before = freed
        free64(a)
        free64(b)
        check(freed == before + 2, "a scope opened after the release")
        free64(held)
    }

    done = true
}

fn arm(arg: unsafe *void) -> unsafe *void {
    keep()
    return &null
}

fn work(arg: unsafe *void) -> unsafe *void {
    first  = keep()
    second = keep()
    grown  = keep()
    under  = keep()
    held   = keep()
    unsafe {
        pthread_setspecific(late, 1usize as unsafe *void)
    }

    return &null
}

fn on_thread(f: unsafe fn(unsafe *void) -> unsafe *void) {
    var t: pthread_t
    unsafe {
        check(pthread_create(unsafe &t, &null, f, &null) == 0, "thread created")
        pthread_join(t, &null)
    }
}

/// Every block Global hands out lies outside the pool: nothing of the pool
/// was ever given to the heap.
fn heap_intact() {
    var held: [usize] = []
    for var i = 0; i < 100000; i += 1 {
        var a = 0usize
        unsafe {
            a = System::alloc(64, 8) as usize
        }

        check(a < base || a >= base + POOL, "the heap handed out a pool block")
        held.push(a)
    }

    for var i = 0usize; i < 100000; i += 1 {
        unsafe {
            System::free(held[i] as unsafe *u8, 64, 8)
        }
    }
}

fn run(name: string, last: usize) {
    until  = last
    rounds = 0
    done   = false
    cursor = 0
    on_thread(work)
    check(done && rounds == last, f"{name}: the destructor ran {rounds} rounds")
    heap_intact()
    println(f"{name}: ok")
}

fn main() -> i32 {
    unsafe {
        base = (&pool[0] as unsafe *u8) as usize
    }

    on_thread(arm)
    unsafe {
        check(pthread_key_create(unsafe &late, late_exit) == 0, "key")
    }

    var before = freed
    run("static pool, second round", 2)
    check(
        freed == before + 1,
        f"static pool: {freed - before} frees reached Bump",
    )

    run("static pool, last round", 4)

    unsafe {
        base = System::alloc(POOL, 16) as usize
    }

    before = freed
    run("heap pool, second round", 2)
    check(
        freed == before + 1,
        f"heap pool: {freed - before} frees reached Bump",
    )

    run("heap pool, last round", 4)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2 %t.m %t.w %t.exe %t.musl %t.win.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-musl && run-x86_64-linux-musl %{ %kairo %s --target=x86_64-linux-musl -O2 -o %t.musl --cache-dir %t.m && %t.musl | %FileCheck %s %}
// RUN: %if wine && sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-windows-gnu -O2 -o %t.win.exe --cache-dir %t.w && %wine %t.win.exe | %FileCheck %s %}
// CHECK: static pool, second round: ok
// CHECK: static pool, last round: ok
// CHECK: heap pool, second round: ok
// CHECK: heap pool, last round: ok
