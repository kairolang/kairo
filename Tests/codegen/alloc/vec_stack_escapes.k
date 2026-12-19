// vec-stack (Optimize/VecStack.k) places a local [T] only when no pointer
// into it can outlive the frame or be freed behind the pass's back. Each
// function below gives the vector one way out, and none of them is placed
// (no !kairo.vec.placed in its body):
//
//   slice_arg        a slice passed to a callee that is not inlined
//   freeing_reader   an element pointer passed to a callee that may free
//   return_vec       the vector returned
//   return_slice     a slice of it returned
//   return_elem      an element pointer returned
//   stored_field     stored in an object's field
//   stored_global    stored in a global
//   stored_slice     a slice of it stored in a global
//   by_value         passed by value, so moved
//   address_taken    its address passed (&v)
//   inout_arg        passed to an @inout parameter
//   const_ref_arg    passed to a const reference parameter
//   closure_capture  captured by a closure handed to a callee
//   ptrtoint_elem    an element address turned into an integer
//   foreign_merge    merged with a vector from a callee
//   shrinks          shrink_to_fit with elements
//   big_elem         a 200-byte element
//   not_relocatable  an element moved one by one as it grows
//
// placed_control is the same shape with no way out, and is placed: the
// file checks the pass ran.

import std::io::println

struct Big {
    var x: [i64; 25]
}

class Tracked {
    pub var id: i64

    pub fn Tracked(self, id: i64) {
        self.id = id
    }

    @move pub fn Tracked(self, other: Self) {
        self.id  = other.id
        other.id = -1
    }

    pub fn op finally(self) {
        if self.id == -2 {
            println("never")
        }
    }
}

class Holder {
    pub var f: [i32]

    pub fn Holder(self) { }
}

static kept:      [i32]
static slice_len: usize = 0
static slice_at:  usize = 0

@no_inline
fn sum(const s: [const i32;]) -> i32 {
    var t: i32 = 0
    for *x in s {
        t += *x
    }

    return t
}

@no_inline
fn freeing_reader(p: *const i32) -> i32 {
    var t: [i32] = [*p, 1]
    return t[0] + t[1]
}

@no_inline
fn take(v: [i32]) -> i32 {
    return v[0]
}

@no_inline
fn len_of(p: *[i32]) -> i32 {
    return p->size() as i32
}

@no_inline
fn grow_one(@inout v: [i32]) {
    v.push(9)
}

@no_inline
fn total(const v: [i32]) -> i32 {
    return v[0] + v[1]
}

@no_inline
fn call_it(const f: fn () -> i32) -> i32 {
    return f()
}

@no_inline
fn make(a: i32) -> [i32] {
    return [a, a]
}

@no_inline
fn placed_control(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return v[0] + v[2]
}

@no_inline
fn slice_arg(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return sum(v)
}

@no_inline
fn freeing_reader(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    return freeing_reader(const &v[1])
}

@no_inline
fn return_vec(a: i32) -> [i32] {
    var v: [i32] = [a, a + 1, a + 2]
    return v
}

@no_inline
fn return_slice(a: i32) -> [const i32;] {
    var v: [i32] = [a, a + 1]
    unsafe {
        return Slice<const i32>(v.data() as unsafe *const i32, 2)
    }
}

@no_inline
fn return_elem(a: i32) -> unsafe *const i32 {
    var v: [i32] = [a, a + 1]
    return unsafe &v[0]
}

@no_inline
fn stored_field(h: *Holder, a: i32) {
    var v: [i32] = [a, a + 1]
    h->f = v
}

@no_inline
fn stored_global(a: i32) {
    var v: [i32] = [a, a + 1]
    kept = v
}

@no_inline
fn stored_slice(a: i32) -> i32 {
    var v: [i32]  = [a, a + 1]
    var s: [i32;] = v
    slice_at  = unsafe (&s as unsafe *[i32;]) as usize
    slice_len = s.size()
    return v[0]
}

@no_inline
fn by_value(a: i32) -> i32 {
    var v: [i32] = [a, a + 1]
    return take(v)
}

@no_inline
fn address_taken(a: i32) -> i32 {
    var v: [i32] = [a, a + 1]
    return len_of(&v)
}

@no_inline
fn inout_arg(a: i32) -> i32 {
    var v: [i32] = [a, a + 1]
    grow_one(&v)
    return v[2]
}

@no_inline
fn const_ref_arg(a: i32) -> i32 {
    var v: [i32] = [a, a + 1]
    return total(v)
}

@no_inline
fn closure_capture(a: i32) -> i32 {
    var v: [i32] = [a, a + 1]
    var f        = fn ()|*| -> i32 { return (*v)[1] }
    return call_it(f)
}

@no_inline
fn ptrtoint_elem(a: i32) -> usize {
    var v: [i32] = [a, a + 1]
    return unsafe &v[0] as usize
}

@no_inline
fn foreign_merge(a: i32, c: bool) -> i32 {
    var v: [i32] = [a, a + 1]
    if c {
        v = make(a)
    }

    return v[0] + v[1]
}

@no_inline
fn shrinks(a: i32) -> i32 {
    var v: [i32] = [a, a + 1, a + 2]
    v.shrink_to_fit()
    return v[2] + (v.capacity() as i32)
}

@no_inline
fn big_elem(a: i64) -> i64 {
    var b: Big
    for var i: usize = 0; i < 25; ++i {
        b.x[i] = a + (i as i64)
    }

    var v: [Big] = [b]
    return v[0].x[3]
}

@no_inline
fn not_relocatable(n: i64) -> i64 {
    var v: [Tracked]
    for var i: i64 = 0; i < n; ++i {
        v.push(Tracked(i))
    }

    return v[0].id + (v.size() as i64)
}

fn main() -> i32 {
    var h = Holder()
    var s = placed_control(1) + slice_arg(1) + freeing_reader(1)
    s += return_vec(1)[0]
    stored_field(&h, 1)
    stored_global(1)
    s += stored_slice(1) + by_value(1) + address_taken(1) + inout_arg(1)
    s += const_ref_arg(1) + closure_capture(1) + (ptrtoint_elem(1) as i32 & 0) + foreign_merge(
        1,
        true,
    )

    s += shrinks(1) + (big_elem(1) as i32) + (not_relocatable(20) as i32)
    return if s > 0 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.o2
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.o2
// RUN: %FileCheck %s < %t.o2/vec_stack_escapes.ll

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes14placed_controlEi(
// CHECK:       !kairo.vec.placed

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes9slice_argEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes14freeing_readerEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes10return_vecEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes12return_sliceEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes11return_elemEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes12stored_fieldEPNS_6HolderEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes13stored_globalEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes12stored_sliceEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes8by_valueEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes13address_takenEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes9inout_argEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes13const_ref_argEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes15closure_captureEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes13ptrtoint_elemEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes13foreign_mergeEib(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes7shrinksEi(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes8big_elemEl(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}

// CHECK-LABEL: define {{.*}}@_ZN17vec_stack_escapes15not_relocatableEl(
// CHECK-NOT:   !kairo.vec.placed
// CHECK:       {{^}}}
