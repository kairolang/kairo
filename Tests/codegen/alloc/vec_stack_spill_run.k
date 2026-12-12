// A vector vec-stack (Optimize/VecStack.k) places keeps its first block in
// the frame and moves to the heap when it outgrows it. The program prints
// the same with the pass and without it: the capacity after every push,
// the contents, and the elements' destruction (how many, the sum of their
// values, the last one destroyed). The destructor only counts: one that
// prints is a call that may free, and an element pointer handed to it keeps
// the vector off the frame. Elements are
// 4 bytes, so the frame block holds 16 of them; each case runs with 0, 1,
// 16, 17 and 64 elements:
//
//   with_capacity  with_capacity(4), then pushes (4 in the frame, then 16)
//   push_loop      pushes with a run-time count
//   counted_*      a loop with a constant trip count of 0, 1, 16, 17 or 64
//
// Built at -O0, -O2, -O3 and -O2 with the pass off; the four outputs are
// the same.

import std::io::{
    print,
    println,
}

static dtors: i32 = 0
static dsum:  i64 = 0
static dlast: i32 = -1

@relocatable
class Counted {
    pub var x: i32

    pub fn Counted(self, x: i32) {
        self.x = x
    }

    @move pub fn Counted(self, other: Self) {
        self.x  = other.x
        other.x = -1
    }

    pub fn op finally(self) {
        if self.x >= 0 {
            dtors += 1
            dsum += self.x
            dlast = self.x
        }
    }
}

@no_inline
fn with_capacity(n: i32) {
    {
        var v = [Counted]::with_capacity(4)
        print(f"with_capacity {n}: {v.capacity()}")
        for var i: i32 = 0; i < n; ++i {
            v.push(Counted(i))
            print(f" {v.capacity()}")
        }

        var s: i32 = 0
        for *c in v {
            s += c->x
        }

        println(f" sum {s} len {v.size()}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

@no_inline
fn push_loop(n: i32) {
    {
        var v: [Counted]
        print(f"push_loop {n}:")
        for var i: i32 = 0; i < n; ++i {
            v.push(Counted(i * 2))
            print(f" {v.capacity()}")
        }

        var s: i32 = 0
        for *c in v {
            s += c->x
        }

        println(f" sum {s} len {v.size()}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

@no_inline
fn counted_0() {
    {
        var v: [Counted]
        for var i: i32 = 0; i < 0; ++i {
            v.push(Counted(i + 400))
        }

        println(f"counted_0: {v.capacity()} {v.size()}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

@no_inline
fn counted_1() {
    {
        var v: [Counted]
        for var i: i32 = 0; i < 1; ++i {
            v.push(Counted(i + 500))
        }

        println(f"counted_1: {v.capacity()} {v[0].x}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

@no_inline
fn counted_16() {
    {
        var v: [Counted]
        for var i: i32 = 0; i < 16; ++i {
            v.push(Counted(i + 100))
        }

        println(f"counted_16: {v.capacity()} {v[0].x} {v[15].x}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

@no_inline
fn counted_17() {
    {
        var v: [Counted]
        for var i: i32 = 0; i < 17; ++i {
            v.push(Counted(i + 200))
        }

        println(f"counted_17: {v.capacity()} {v[0].x} {v[16].x}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

@no_inline
fn counted_64() {
    {
        var v: [Counted]
        for var i: i32 = 0; i < 64; ++i {
            v.push(Counted(i + 300))
        }

        println(f"counted_64: {v.capacity()} {v[0].x} {v[63].x}")
    }

    println(f" dtors {dtors} {dsum} {dlast}")
}

fn main() -> i32 {
    var counts: [i32] = [0, 1, 16, 17, 64]
    for *n in counts {
        with_capacity(*n)
        push_loop(*n)
    }

    counted_0()
    counted_1()
    counted_16()
    counted_17()
    counted_64()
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
// Equal output proves nothing unless the vectors were placed: the mark is on
// every function that holds one (counted_0's loop folds away, no site).
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/vec_stack_spill_run.ll

// CHECK:      with_capacity 0: 4 sum 0 len 0
// CHECK-NEXT:  dtors 0
// CHECK:      with_capacity 17: 4 4 4 4 4 16 16 16 16 16 16 16 16 16 16 16 16 32 sum
// CHECK:      push_loop 17: 16 16 16 16 16 16 16 16 16 16 16 16 16 16 16 16 32 sum
// CHECK:      push_loop 64: 16 16 16 16 16 16 16 16 16 16 16 16 16 16 16 16 32 {{.*}} 64 sum
// CHECK:      counted_0: 0 0
// CHECK:      counted_1: 16 500
// CHECK:      counted_16: 16 100 115
// CHECK:      counted_17: 32 200 216
// CHECK:      counted_64: 64 300 363

// IR-LABEL: define {{.*}}@_ZN19vec_stack_spill_run13with_capacityEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_spill_run9push_loopEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_spill_run9counted_1Ev(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_spill_run10counted_16Ev(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_spill_run10counted_17Ev(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN19vec_stack_spill_run10counted_64Ev(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
