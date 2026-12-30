// A lane of a vector that is an element of a container, written or stepped at
// an index that runs code: the element is found again after the index ran, so
// an index that grows the container writes the element and not the storage it
// left.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io::println

type F4 = __builtin_f32x4
type I4 = __builtin_i32x4

var rows:  [I4]
var reals: [F4]
var calls: i32  = 0

fn at() -> usize {
    calls += 1
    return 1
}

fn grow() -> usize {
    for var i = 0; i < 200; ++i {
        rows.push([9, 9, 9, 9])
        reals.push([9.0, 9.0, 9.0, 9.0])
    }

    return 1
}

fn reset() {
    rows = [[1, 2, 3, 4]]
    rows.shrink_to_fit()
    reals = [[1.0, 2.0, 3.0, 4.0]]
    reals.shrink_to_fit()
}

fn main() -> i32 {
    reset()
    rows[0][at()] = 5
    // CHECK: 5 1
    println(f"{rows[0][1]} {calls}")
    rows[0][at()] += 5
    rows[0][at()] |= 1
    rows[0][at()] /= 2
    // CHECK: 5 5
    println(f"{rows[0][at()]} {calls}")
    rows[0][at()]++
    --rows[0][at()]
    // CHECK: 5 6 6
    println(f"{rows[0][at()]++} {rows[0][1]} {++rows[0][0] + 4}")

    reset()
    rows[0][grow()] = 5
    // CHECK: grown 5
    println(f"grown {rows[0][1]}")
    reset()
    rows[0][grow()] += 5
    // CHECK: grown 7
    println(f"grown {rows[0][1]}")
    reset()
    rows[0][grow()] ^= 5
    // CHECK: grown 7
    println(f"grown {rows[0][1]}")
    reset()
    rows[0][grow()]++
    // CHECK: grown 3
    println(f"grown {rows[0][1]}")
    reset()
    reals[0][grow()] *= 4.0
    // CHECK: grown 8
    println(f"grown {reals[0][1]}")
    return 0
}
