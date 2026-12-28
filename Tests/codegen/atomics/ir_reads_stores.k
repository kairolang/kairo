// One read in the source is one load, however often what it is lowered to needs
// the value; '=' is one store; and a place that is named and not read is not
// loaded.

struct S {
    var v: i64 = 7
}

struct H {
    var p: atomic *S? = null
}

@no_inline
fn compared(p: *atomic f64) -> bool {
    return (*p <=> 1.0) == Ordering::Less
}

@no_inline
fn indexed(p: *atomic usize, a: *[i32; 4]) -> i32 {
    return (*a)[*p]
}

@no_inline
fn matched(p: *atomic i64) -> i32 {
    match *p {
        case 1..5 {
            return 1
        } case 7 {
            return 2
        } case 9 {
            return 3
        } default {
            return 0
        }
    }
}

@no_inline
fn fallback(q: i64?, p: *atomic i64) -> i64 {
    return q ?? *p
}

@no_inline
fn or_else(h: *H, other: *S) -> *S {
    return h->p ?? other
}

@no_inline
fn opened(h: *H) -> *S {
    return unwrap!(h->p)
}

@no_inline
fn through(h: *H) -> i64 {
    return h->p?->v ?? 1
}

@no_inline
fn is_null(h: *H) -> bool {
    return h->p == null
}

@no_inline
fn twice(p: *atomic i64) -> i64 {
    return *p * *p
}

@no_inline
fn stored(p: *atomic i64, h: *H) {
    *p   = 6
    h->p = null
}

@no_inline
fn unread(p: *atomic i64) {
    *p
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.ir
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-gnu --cache-dir %t.ir
// RUN: %FileCheck %s --implicit-check-not='load atomic' --implicit-check-not='store atomic' < %t.ir/ir_reads_stores.ll
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores8compared
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores7indexed
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores7matched
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores8fallback
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores7or_else
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores6opened
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores7through
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores7is_null
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores5twice
// CHECK: load atomic {{.*}} seq_cst
// CHECK: load atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores6stored
// CHECK: store atomic {{.*}} seq_cst
// CHECK: store atomic {{.*}} seq_cst
// CHECK-LABEL: define {{.*}}@_ZN15ir_reads_stores6unread
// CHECK: ret void
