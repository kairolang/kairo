// A loop over a container whose elements are arrays: an array is not copied,
// so a plain binder reads the element in place, as a `const` one does. A
// fixed array, a vector, a slice, a runtime array, a tuple part and a map
// value; nested loops, a break, a generic body, a `case var` binder, and
// elements that count their copies and drops.

import std::io

var made:   i32 = 0
var copies: i32 = 0
var drops:  i32 = 0

class D {
    pub var id: i32

    fn D(self, id: i32) {
        self.id = id
        made += 1
    }

    @copy fn D(self, const other: Self) {
        self.id = other.id
        copies += 1
    }

    fn op finally(self) {
        drops += 1
    }
}

enum Cell {
    Pair { v: [i32; 2] },
    None { },
}

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn sum(const a: [i32; 2]) -> i32 {
    return a[0] + a[1]
}

fn slice_sum(a: [[i32; 2];]) -> i32 {
    var s: i32 = 0
    for r in a {
        s += r[0] * 10 + r[1]
    }

    return s
}

// The element type is known to be an array in the body itself.
fn <T> inner_count(const a: [[T; 2]]) -> i32 {
    var n: i32 = 0
    for r in a {
        for const x in r {
            n += 1
        }
    }

    return n
}

// The element type is an array only at some instances.
fn <T> count(const a: [T]) -> i32 {
    var n: i32 = 0
    for x in a {
        n += 1
    }

    return n
}

fn plain() {
    var   fixed: [[i32; 2]; 3] = [[1, 2], [3, 4], [5, 6]]
    const vec:   [[i32; 2]]    = [[1, 2], [3, 4], [5, 6]]
    var   run                  = [[3, 4]; len_of(3)]
    var   s:     i32           = 0
    for r in fixed {
        s += r[0] * 10 + r[1]
    }

    for r in vec {
        s += r[0] * 10 + r[1]
    }

    for r in run {
        s += sum(r)
    }

    io::println(f"plain {s} slice {slice_sum(fixed)}")
    for *r in fixed {
        (*r)[0] += 1
    }

    s = 0
    for const r in fixed {
        s += r[0]
    }

    io::println(f"by pointer {s}")
}

fn nested() {
    var cube: [[[i32; 2]; 2]; 2] = [[[1, 2], [3, 4]], [[5, 6], [7, 8]]]
    var s:    i32                = 0
    for plane in cube {
        for row in plane {
            for x in row {
                if x == 4 {
                    break
                }

                s += x
            }
        }
    }

    for plane in cube {
        if plane[0][0] == 5 {
            break
        }

        s += 100
    }

    io::println(f"nested {s}")
}

fn parts() {
    var pairs: [(i32, [i32; 2])] = [(1, [1, 2]), (2, [3, 4])]
    var map:   {i32: [i32; 2]}   = {1: [1, 2], 2: [3, 4]}
    var s:     i32               = 0
    for (k, r) in pairs {
        s += k * r[1]
    }

    for (k, r) in map {
        s += k * r[1]
    }

    var c = Cell::Pair { v: [1, 2] }
    match c {
        case .Pair(var v) {
            s += v[1]
        } case .None() {
            s = 0
        }
    }

    io::println(f"parts {s}")
}

fn owned() {
    var fixed: [[D; 2]; 2] = [[D(1), D(2)], [D(3), D(4)]]
    var vec:   [[D; 2]]    = [[D(5), D(6)], [D(7), D(8)]]
    var c                  = copies
    var d                  = drops
    var s:     i32         = 0
    for r in fixed {
        for const x in r {
            s += x.id
        }
    }

    for r in vec {
        s += r[0].id + r[1].id
        if r[0].id == 5 {
            break
        }
    }

    s += count(vec)
    io::println(f"owned {s} copies {copies - c} drops {drops - d}")
}

fn main() -> i32 {
    plain()
    nested()
    parts()
    var vec:  [[i32; 2]] = [[1, 2], [3, 4]]
    var nums: [i32]      = [1, 2, 3]
    io::println(f"generic {inner_count(vec)} {count(vec)} {count(nums)}")
    owned()
    io::println(f"left {made + copies - drops}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      plain 225 slice 102
// CHECK-NEXT: by pointer 12
// CHECK-NEXT: nested 132
// CHECK-NEXT: parts 22
// CHECK-NEXT: generic 4 2 3
// CHECK-NEXT: owned 23 copies 0 drops 0
// CHECK-NEXT: left 0
