// Shapes of local vectors vec-stack (Optimize/VecStack.k) places, run with
// the pass and without it. The frame block has one slot per placed vector:
// a vector that finds the slot taken uses the heap, so each shape prints
// the same either way:
//
//   loop_body     a vector declared in a loop body: the slot is reused
//   keep_prev     a loop that keeps the previous iteration's vector
//   recurse       a directly recursive function, 5000 frames deep
//   ping, pong    two functions calling each other, 5000 frames deep
//   panics        a function that panics while its vector is alive
//   moves         moves between locals and a swap of two locals
//   appends       append of one local vector to another holding elements,
//                 with room and without; the capacity of the appended one
//                 before (append consumes it) and of the target after
//   append_empty  append to an empty vector (it takes the other's block),
//                 then pushes past that block
//
// Built at -O0, -O2, -O3 and -O2 with the pass off; the four outputs are
// the same. keep_prev, panics and append_empty keep their last element in
// a local: `v[v.size() - 1]` with a run-time size is an element address
// minus a constant, which the pass does not follow (it cannot tell that
// from a step back into the header), so the vector would not be placed.

import std::io::println

struct TooBig {
    var n: i32
}

@no_inline
fn loop_body(n: i32) -> i32 {
    var s: i32 = 0
    for var i: i32 = 0; i < n; ++i {
        var v: [i32] = [i, i * 2, i * 3]
        for var k: i32 = 0; k < i % 20; ++k {
            v.push(k)
        }

        s += v[2] + (v.size() as i32)
    }

    return s
}

@no_inline
fn keep_prev(n: i32) -> i32 {
    var prev:      [i32] = [0]
    var prev_last: i32   = 0
    var s:         i32   = 0
    for var i: i32 = 1; i < n; ++i {
        var cur:     [i32] = [i, prev[0]]
        var cur_last       = prev[0]
        for var k: i32 = 0; k < i % 7; ++k {
            cur_last = k + prev_last
            cur.push(cur_last)
        }

        s += cur[1] + cur_last
        prev      = cur
        prev_last = cur_last
    }

    return s + prev[0]
}

@no_inline
fn recurse(depth: i32) -> i64 {
    var v: [i32] = [depth, depth + 1]
    if depth % 3 == 0 {
        v.push(depth * 2)
    }

    if depth == 0 {
        return v[1]
    }

    var below = recurse(depth - 1)
    return below + v[v.size() - 1]
}

@no_inline
fn ping(depth: i32) -> i64 {
    var v: [i32] = [depth, 1]
    if depth == 0 {
        return v[1]
    }

    return pong(depth - 1) + v[0]
}

@no_inline
fn pong(depth: i32) -> i64 {
    var v: [i32] = [depth * 2]
    v.push(depth % 5)
    if depth == 0 {
        return v[0]
    }

    return ping(depth - 1) + v[v.size() - 1]
}

@no_inline
fn panics(n: i32) panic -> i32 {
    var v:   [i32] = [n, n + 1]
    var last       = n + 1
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
        last = i
    }

    if v.size() > 10 {
        panic TooBig { n: last }
    }

    return v[1]
}

@no_inline
fn moves(n: i32) -> i32 {
    var a: [i32] = [n, n + 1]
    var b: [i32] = [n * 10]
    for var i: i32 = 0; i < n; ++i {
        a.push(i)
    }

    var c = a
    a = b
    b = c
    return a[0] + b[b.size() - 1] + (b.size() as i32)
}

@no_inline
fn appends(n: i32) -> string {
    var x: [i32] = [1, 2]
    var y: [i32] = [3]
    for var i: i32 = 0; i < n; ++i {
        y.push(i)
    }

    var ycap = y.capacity()
    x.append(y)
    var last = x[x.size() - 1] + (x.size() as i32)
    return f"{last} {ycap} {x.capacity()}"
}

@no_inline
fn append_empty(n: i32) -> string {
    var x: [i32]
    var y: [i32] = [7, 8]
    for var i: i32 = 0; i < n; ++i {
        y.push(i)
    }

    var ycap = y.capacity()
    x.append(y)
    var after     = f"{ycap} {x.size()} {x.capacity()}"
    var last: i32 = 0
    for var i: i32 = 0; i < 40; ++i {
        last = i * 3
        x.push(last)
    }

    return f"{after} {x.size()} {x.capacity()} {x[1]} {last}"
}

fn main() -> i32 {
    println(f"loop_body {loop_body(50)}")
    println(f"keep_prev {keep_prev(40)}")
    println(f"recurse {recurse(5000)}")
    println(f"ping {ping(5000)} {pong(4999)}")
    var small = try panics(3) catch e: TooBig => -e.n
    var big   = try panics(30) catch e: TooBig => -e.n
    println(f"panics {small} {big}")
    println(f"moves {moves(3)} {moves(30)}")
    println(f"appends {appends(2)} | {appends(40)}")
    println(f"append_empty {append_empty(3)} | {append_empty(30)}")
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
// Every function under test is placed.
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --check-prefix=IR < %t.ir/vec_stack_shapes_run.ll

// CHECK:      loop_body 4250
// CHECK-NEXT: keep_prev 1597
// CHECK-NEXT: recurse 16671668
// CHECK-NEXT: ping 6257501 6252501
// CHECK-NEXT: panics 4 -29
// CHECK-NEXT: moves 37 361
// CHECK-NEXT: appends 6 16 16 | 82 64 43
// CHECK-NEXT: append_empty 16 5 16 45 64 8 117 | 32 32 32 72 128 8 117

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run9loop_bodyEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run9keep_prevEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run7recurseEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run4pingEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run4pongEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run6panicsEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run5movesEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run7appendsEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// IR-LABEL: define {{.*}}@_ZN20vec_stack_shapes_run12append_emptyEi(
// IR:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
