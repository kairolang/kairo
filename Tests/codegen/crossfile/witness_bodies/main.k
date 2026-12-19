// `x in c` with an enum with payloads and a tuple element type that another
// module declares. `==` on the enum compares the variant, and the tuple
// compares each element through its own `==`: in a vector, a set and a map
// key, here and in the declaring module, cold and with that module's object
// reused from the cache.

import lib::*

fn main() -> i32 {
    var v: [Shape] = [Shape::Circle { r: 1.0 }, Shape::Empty]
    if !(Shape::Circle { r: 9.0 } in v) || Shape::Square { s: 1 } in v || !has_empty(v) {
        return 10
    }

    var s: {Shape} = {Shape::Square { s: 2 }}
    if !(Shape::Square { s: 5 } in s) || Shape::Empty in s {
        return 11
    }

    var t: [(Shape, Point)] = [(Shape::Empty, Point { x: 1, y: 2 })]
    if !((Shape::Empty, Point { x: 1, y: 7 }) in t) || (Shape::Empty, Point { x: 2 }) in t {
        return 12
    }

    if !pair_in(t, (Shape::Empty, Point { x: 1 }))
        || pair_in(t, (Shape::Square { s: 1 }, Point { x: 1 })) {
        return 13
    }

    var m: {(Shape, i32): i32} = {(Shape::Circle { r: 1.0 }, 3): 7}
    if !((Shape::Circle { r: 2.0 }, 3) in m)
        || (Shape::Circle { r: 1.0 }, 4) in m
        || (Shape::Empty, 3) in m {
        return 14
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
//
// Cold.
// RUN: rm -rf %t.d && mkdir -p %t.d/s && cp %S/main.k %S/inputs/lib.k %t.d/s/
// RUN: env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/a.exe --cache-dir %t.d/c
// RUN: %t.d/a.exe
//
// main changes; lib's object is reused, and main's still writes the members.
// RUN: sed -e 's/^    return 0$/    return 0 + 0/' %t.d/s/main.k > %t.d/m && mv %t.d/m %t.d/s/main.k
// RUN: rm -f %t.d/a.exe
// RUN: env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -v -o %t.d/a.exe --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=EDIT
// EDIT-DAG: incremental: reused lib (
// EDIT-DAG: incremental: compiling main
// RUN: %t.d/a.exe
