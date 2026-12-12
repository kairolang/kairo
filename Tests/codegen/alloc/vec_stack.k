// Above -O0 vec-stack (Optimize/VecStack.k) gives a local [T] that never
// leaves its function a first block in the function's frame. A placed
// vector's allocation and growth calls stay on the heap arm, marked
// !kairo.vec.placed; this file checks that mark on each kind of local
// vector the pass places:
//
//   literal              a list literal, read locally: 72 frame bytes
//                        (16 i32 elements behind an 8-byte header)
//   pushes               constant pushes, indexed and iterated
//   reserved             reserve(32): the block holds 32 elements, 136 bytes
//   with_capacity_grows  with_capacity(4), then five pushes
//   push_loop            a push loop with a run-time count: growth past the
//                        block calls vec_alloc_like
//   loop_body            a vector declared in a loop body
//   peek_element         an element pointer passed to a callee that neither
//                        frees nor keeps it: the call is no longer a tail call
//   moved_local          a move between locals
//   appended             append of one local vector to another
//
// at -O2 and -O3, and that --disable-kairo-pass=vec-stack leaves no mark.

@no_inline
fn peek(p: *const i32) -> i32 {
    return *p
}

@no_inline
fn literal(a: i32, b: i32, c: i32) -> i32 {
    var v: [i32] = [a, b, c]
    var s: i32   = 0
    for *x in v {
        s += *x
    }

    return s
}

@no_inline
fn pushes() -> i32 {
    var v: [i32]
    v.push(4)
    v.push(5)
    v.push(6)
    var s = v[0] * v[2]
    for *x in v {
        s += *x
    }

    return s
}

@no_inline
fn reserved(n: i32) -> i32 {
    var v: [i32]
    v.reserve(32)
    for var i: i32 = 0; i < n; ++i {
        v.push(i)
    }

    return v[0] + (v.size() as i32)
}

@no_inline
fn with_capacity_grows(a: i32) -> i32 {
    var v = [i32]::with_capacity(4)
    for var i: i32 = 0; i < 5; ++i {
        v.push(a + i)
    }

    return v[4] + (v.capacity() as i32)
}

@no_inline
fn push_loop(n: i32) -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < n; ++i {
        v.push(i * 3)
    }

    var s: i32 = 0
    for *x in v {
        s += *x
    }

    return s
}

@no_inline
fn loop_body(n: i32) -> i32 {
    var s: i32 = 0
    for var i: i32 = 0; i < n; ++i {
        var v: [i32] = [i, i + 1, i + 2]
        s += v[0] + v[2]
    }

    return s
}

@no_inline
fn peek_element(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return peek(const &v[1]) + (v.size() as i32)
}

@no_inline
fn moved_local(a: i32) -> i32 {
    var v: [i32] = [a, a * 2]
    var w        = v
    return w[1] + (w.size() as i32)
}

@no_inline
fn appended(a: i32) -> i32 {
    var x: [i32] = [a, a + 1]
    var y: [i32] = [a + 2]
    x.append(y)
    return x[2] + (x.size() as i32)
}

fn main() -> i32 {
    var s = literal(1, 2, 3) + pushes() + reserved(40) + with_capacity_grows(1)
    s += push_loop(20) + loop_body(4) + peek_element(1)
    s += moved_local(2) + appended(3)

    return if s > 0 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.o2 %t.o3 %t.off
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.o2
// RUN: %kairo %s --emit=llvm-ir -O3 --target=x86_64-linux-gnu --cache-dir %t.o3
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.off --disable-kairo-pass=vec-stack
// RUN: %FileCheck %s < %t.o2/vec_stack.ll
// RUN: %FileCheck %s < %t.o3/vec_stack.ll
// RUN: %FileCheck %s --check-prefix=LIT < %t.o2/vec_stack.ll
// RUN: %FileCheck %s --check-prefix=RES < %t.o2/vec_stack.ll
// RUN: %FileCheck %s --check-prefix=SPILL < %t.o2/vec_stack.ll
// RUN: %FileCheck %s --check-prefix=PEEK < %t.o2/vec_stack.ll
// RUN: %FileCheck %s --check-prefix=OFF --implicit-check-not=kairo.vec.placed < %t.off/vec_stack.ll

// CHECK-LABEL: define {{.*}}@_ZN9vec_stack7literalEiii(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack6pushesEv(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack8reservedEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack19with_capacity_growsEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack9push_loopEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack9loop_bodyEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack12peek_elementEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack11moved_localEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed
// CHECK-LABEL: define {{.*}}@_ZN9vec_stack8appendedEi(
// CHECK:       call {{.*}}@_ZN7builtin10containers6vector{{(9vec_alloc|10grow_bytes)}}E{{.*}}!kairo.vec.placed

// The frame bytes, through each function's attribute group.
// LIT: define {{.*}}@_ZN9vec_stack7literalEiii({{.*}}#[[A:[0-9]+]]
// LIT: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="72"
// RES: define {{.*}}@_ZN9vec_stack8reservedEi({{.*}}#[[A:[0-9]+]]
// RES: attributes #[[A]] = {{{.*}}"kairo-vec-frame-bytes"="136"

// SPILL-LABEL: define {{.*}}@_ZN9vec_stack9push_loopEi(
// SPILL:       call {{.*}}@_ZN7builtin10containers6vector14vec_alloc_likeEPhmmm(
// SPILL:       {{^}}}

// PEEK-LABEL: define {{.*}}@_ZN9vec_stack12peek_elementEi(
// PEEK-NOT:   tail call {{.*}}@_ZN9vec_stack4peekEPKi(
// PEEK:       = call {{.*}}@_ZN9vec_stack4peekEPKi(
// PEEK:       {{^}}}

// OFF: define {{.*}}@_ZN9vec_stack7literalEiii(
