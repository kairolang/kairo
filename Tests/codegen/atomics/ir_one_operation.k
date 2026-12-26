// Every update of an atomic is one operation, on every kind of place: one
// read-modify-write instruction where the machine has it, one compare-exchange
// loop where it has not, and never a store beside a load.

class Meter {
    pub static hits: atomic i64      = 0
    pub var    n:    atomic i64      = 0
    pub var    a:    [atomic i64; 4]

    fn Meter(self) { }
}

// The address of a local that nothing else sees would let its updates go.
@no_inline
fn seen(p: *atomic i64) {
    *p += 10
}

@no_inline
fn whole(p: *atomic i64, v: i64) {
    *p += v
    *p -= v
    *p &= v
    *p |= v
    *p ^= v
    ++*p
    (*p)++
    --*p
    (*p)--
}

@no_inline
fn valued(p: *atomic i64, v: i64) -> i64 {
    return (*p += v) + (*p)++
}

@no_inline
fn times(p: *atomic i64, v: i64) {
    *p *= v
}

@no_inline
fn over(p: *atomic i64, v: i64) {
    *p /= v
}

@no_inline
fn rest(p: *atomic i64, v: i64) {
    *p %= v
}

@no_inline
fn left(p: *atomic i64) {
    *p <<= 2
}

@no_inline
fn right(p: *atomic i64) {
    *p >>= 2
}

@no_inline
fn real(p: *atomic f64, v: f64) {
    *p += v
}

@no_inline
fn local() {
    var n: atomic i64 = 1
    seen(&n)
    n += 11
    n *= 3
    seen(&n)
}

@no_inline
fn field(m: *Meter) {
    m->n += 12
    m->n *= 3
}

@no_inline
fn element(m: *Meter, i: usize) {
    m->a[i] += 13
    m->a[i] *= 3
}

@no_inline
fn shared() {
    Meter::hits += 14
    Meter::hits *= 3
}

@no_inline
fn captured(p: *atomic i64) {
    var f = fn () |p| {
        *p += 15
        *p *= 3
    }

    f()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --implicit-check-not='store atomic' --implicit-check-not=atomicrmw --implicit-check-not=cmpxchg < %t.ir/ir_one_operation.ll
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation4seen
// CHECK: atomicrmw add {{.*}} i64 10 seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation5whole
// CHECK: atomicrmw add {{.*}} seq_cst
// CHECK: atomicrmw sub {{.*}} seq_cst
// CHECK: atomicrmw and {{.*}} seq_cst
// CHECK: atomicrmw or {{.*}} seq_cst
// CHECK: atomicrmw xor {{.*}} seq_cst
// CHECK: atomicrmw add {{.*}} i64 1 seq_cst
// CHECK: atomicrmw add {{.*}} i64 1 seq_cst
// CHECK: atomicrmw {{sub .* i64 1|add .* i64 -1}} seq_cst
// CHECK: atomicrmw {{sub .* i64 1|add .* i64 -1}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation6valued
// CHECK: atomicrmw add {{.*}} seq_cst
// CHECK: atomicrmw add {{.*}} i64 1 seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation5times
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation4over
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation4rest
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation4left
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation5right
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation4real
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation5local
// CHECK: atomicrmw add {{.*}} i64 11 seq_cst
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation5field
// CHECK: atomicrmw add {{.*}} i64 12 seq_cst
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation7element
// CHECK: atomicrmw add {{.*}} i64 13 seq_cst
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation6shared
// CHECK: atomicrmw add {{.*}} i64 14 seq_cst
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
// CHECK-LABEL: define {{.*}}@_ZN16ir_one_operation8captured
// CHECK: atomicrmw add {{.*}} i64 15 seq_cst
// CHECK: cmpxchg weak {{.*}} seq_cst seq_cst
