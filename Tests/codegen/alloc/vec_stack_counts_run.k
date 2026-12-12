// A vector vec-stack (Optimize/VecStack.k) places in the frame asks the
// global allocator for nothing, and one that outgrows its frame block asks
// it for one block, freed once: the allocator is not asked for the frame
// block, nor to resize or move it. The counting allocator and its
// @set_global_allocator sit in another file (inputs/vec_stack_counter.k),
// so this file only declares the allocator's entry points and is placed.
// Counted per function:
//
//   literal    [a, b, c]: no call
//   pushes     three constant pushes: no call
//   spills     17 pushes, one past the 16-element frame block: one alloc
//              and one free
//   four_webs  four [i32] vectors alive at once: three fill the 256-byte
//              frame budget (216 bytes), the fourth takes one alloc and
//              one free
//
// Frees equal allocs at exit. With the pass off (-O0, or -O2
// --disable-kairo-pass=vec-stack) each function allocates at least once.

import self::inputs::vec_stack_counter::*
import std::io::println

@no_inline
fn literal(a: i32, b: i32, c: i32) -> i32 {
    var v: [i32] = [a, b, c]
    return v[0] + v[1] * v[2]
}

@no_inline
fn pushes(a: i32) -> i32 {
    var v: [i32]
    v.push(a)
    v.push(a + 1)
    v.push(a + 2)
    var s: i32 = 0
    for *x in v {
        s += *x
    }

    return s
}

@no_inline
fn spills(n: i32) -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
    }

    return v[(n - 1) as usize] + (v.size() as i32)
}

@no_inline
fn four_webs(a: i32) -> i32 {
    var w: [i32] = [a, a + 1, a + 2]
    var x: [i32] = [a * 2, a * 3]
    var y: [i32] = [a + 10]
    var z: [i32] = [a + 20, a + 21, a + 22, a + 23]
    return w[2] + x[1] + y[0] + z[3]
}

fn report(const name: string, r: i32) {
    var c = counts()
    println(f"{name} {r} {c}")
}

fn main() -> i32 {
    // println may keep a buffer for good: counted before the totals start
    println("counts")
    reset_totals()
    reset()
    var r = literal(2, 3, 4)
    report("literal", r)
    reset()
    r = pushes(5)
    report("pushes", r)
    reset()
    r = spills(17)
    report("spills", r)
    reset()
    r = four_webs(1)
    report("four_webs", r)
    var t = totals()
    println(f"exit {t}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe && %t.exe | %FileCheck %s --check-prefixes=ON,EXIT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O3 -o %t.exe && %t.exe | %FileCheck %s --check-prefixes=ON,EXIT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 --disable-kairo-pass=vec-stack -o %t.exe && %t.exe | %FileCheck %s --check-prefixes=OFF,EXIT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe && %t.exe | %FileCheck %s --check-prefixes=OFF,EXIT
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/vec_stack_counts_run.ll

// ON:      literal 14 allocs 0 frees 0 resizes 0 reallocs 0
// ON-NEXT: pushes 18 allocs 0 frees 0 resizes 0 reallocs 0
// ON-NEXT: spills 33 allocs 1 frees 1 resizes 0 reallocs 0
// ON-NEXT: four_webs 41 allocs 1 frees 1 resizes 0 reallocs 0

// OFF:      literal 14 allocs {{[1-9][0-9]*}} frees
// OFF-NEXT: pushes 18 allocs {{[1-9][0-9]*}} frees
// OFF-NEXT: spills 33 allocs {{[1-9][0-9]*}} frees
// OFF-NEXT: four_webs 41 allocs {{[1-9][0-9]*}} frees

// EXIT:     exit allocs [[N:[0-9]+]] frees [[N]]

// IR-LABEL: define {{.*}}@_ZN20vec_stack_counts_run7literalEiii(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_counts_run6pushesEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_counts_run6spillsEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_counts_run9four_websEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
