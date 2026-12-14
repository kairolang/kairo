// `@overlap` marks a zero-sized field that shares storage with the next
// field. On a zero-sized field, and on a generic record's field a type
// argument decides, it states what the layout does already. On a field with
// a size it is SC443E; anywhere but a field each object of a Kairo record
// stores it is misplaced, and it takes no arguments.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error

struct Marker { }

struct Ok {
    @overlap var m: Marker
    @overlap var a: [u64; 0]
    @overlap var v: [void; 4]
    var          x: u8
}

struct <T> G {
    @overlap var z: [T; 0]
    @overlap var t: T
    var          x: u8
}

struct Bad {
    // CHECK-DAG: zst_overlap_attr.k:[[@LINE+2]]:5: error [SC443E]: 'x' has size 4: only a zero-sized field can overlap
    // CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:18: note [SC443N]: 'x' is declared here
    @overlap var x: u32
    // CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:5: error [SC443E]: 'n' has size 3: only a zero-sized field can overlap
    @overlap var n: [u8; 3]
}

struct Arg {
    // CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:5: error [SC144E]: '@overlap' takes no arguments
    @overlap(1) var m: Marker
}

class St {
    // CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:5: error [SC143E]: '@overlap' applies only to a field each object stores, of a record that is not ffi
    @overlap static k: Marker = Marker {}
}

ffi "c" {
    struct CRec {
        // CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:9: error [SC143E]: '@overlap' applies only to a field each object stores, of a record that is not ffi
        @overlap var m: u8
    }
}

// CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:1: error [SC143E]: '@overlap' applies only to a field each object stores, of a record that is not ffi
@overlap
fn f() { }

// CHECK-DAG: zst_overlap_attr.k:[[@LINE+1]]:1: error [SC143E]: '@overlap' applies only to a field each object stores, of a record that is not ffi
@overlap
struct Whole { }

fn main() -> i32 {
    var g = G<u8> { x: 1, t: 2 }
    return g.x as i32 - 1
}
