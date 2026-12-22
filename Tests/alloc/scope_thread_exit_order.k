// The scope stack's thread exit runs after the program's thread_local
// destructors: one frees a block its closed scope left out, which still has
// to reach that scope's allocator, and one opens scopes 20 deep of its own.
// The warm-up thread uses scopes before any thread_local with a destructor
// exists, so where key destructors run both, the scope stack's key is the
// older one. The last threads end inside a scope: its frames stay usable.

ffi "c" import "pthread.h"
ffi "c++" import "inputs/heap_blocks.h"

import inputs::exit_bump::*
import std::io::println

eval WARM:    i32 = 100
eval THREADS: i32 = 600

static shape: i32 = 0
static runs:  i32 = 0

fn free_kept(p: usize) {
    if p != 0 {
        unsafe {
            @free(size: 64, align: 8) (p as unsafe *u8)
        }
    }
}

class Holder {
    pub var kept: usize = 0
    pub var open: usize = 0
    pub var deep: bool  = false

    fn Holder(self) = default

    @copy
    fn Holder(self, const other: Self) = delete

    fn op finally(self) {
        runs += 1
        free_kept(self.open)
        free_kept(self.kept)
        if self.deep {
            nest(20)
        }
    }
}

thread holder: Holder

@allocator(Bump)
fn exit_at(n: i32) {
    if n > 1 {
        exit_at(n - 1)
        return
    }

    holder.open = @alloc(size: 64, align: 8) as usize
    unsafe {
        pthread_exit(&null)
    }
}

fn work(arg: unsafe *void) -> unsafe *void {
    if shape == 0 {
        nest(40)
    } else if shape == 1 {
        holder.kept = keep()
    } else if shape == 2 {
        holder.deep = true
    } else if shape == 3 {
        holder.kept = keep()
        holder.deep = true
        nest(40)
    } else {
        holder.kept = keep()
        holder.deep = true
        exit_at(40)
    }

    return &null
}

fn run(k: i32, count: i32) -> (usize, usize) {
    shape = k
    var warm = 0usize
    for var i = 0; i < count; i += 1 {
        var t: pthread_t
        unsafe {
            check(
                pthread_create(unsafe &t, &null, work, &null) == 0,
                "thread created",
            )

            pthread_join(t, &null)
        }

        if i == WARM {
            warm = heap_blocks()
        }
    }

    return (warm, heap_blocks())
}

fn bounded(k: i32) {
    var r = run(k, THREADS)
    check(r.1 < r.0 + 100, f"shape {k}: {r.0} heap blocks grew to {r.1}")
    println(f"shape {k}: bounded")
}

fn main() -> i32 {
    run(0, 1)
    bounded(1)
    bounded(2)
    bounded(3)

    // ends inside 40 scopes: what the open frames use stays, so no count
    run(4, 20)
    println("shape 4: ran")
    check(runs == 3 * THREADS + 20, f"destructors: {runs}")

    // shape 0: its nest. 1: the kept block. 2: the destructor's nest. 3: its
    // own nest and both of those. 4: two kept blocks and the destructor's nest
    var want = 1 + THREADS + THREADS + 3 * THREADS + 3 * 20
    check(freed == want, f"Bump frees: {freed}, want {want}")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2 %t.m %t.w %t.exe %t.musl %t.win.exe
// RUN: %kairo %s -I %S -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-musl && run-x86_64-linux-musl %{ %kairo %s -I %S --target=x86_64-linux-musl -O2 -o %t.musl --cache-dir %t.m && %t.musl | %FileCheck %s %}
// RUN: %if wine && sysroot-x86_64-windows-gnu %{ %kairo %s -I %S --target=x86_64-windows-gnu -O2 -o %t.win.exe --cache-dir %t.w && %wine %t.win.exe | %FileCheck %s %}
// CHECK: shape 1: bounded
// CHECK: shape 2: bounded
// CHECK: shape 3: bounded
// CHECK: shape 4: ran
// CHECK: ok
