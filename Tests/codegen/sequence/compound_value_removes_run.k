// `x op= y` where `y` takes an element out of the vector `x` lies in: the old
// value is read before the elements move up, as in `x = x op y`. The storage
// stays where it is, so the slot is written even when it was the last one.

import std::io::println

var nums:  [i32]
var reals: [f64]

fn compound() {
    nums = [1, 2, 4]
    nums[0] |= nums.remove(0)
    println(f"or {nums[0]} {nums[1]} {nums.size()}")
    nums = [6, 1, 4]
    nums[1] ^= nums.swap_remove(0)
    println(f"xor {nums[0]} {nums[1]} {nums.size()}")
    nums = [7, 2, 4]
    nums[0] &= nums.remove(1) + 1
    println(f"and {nums[0]} {nums[1]} {nums.size()}")
    nums = [1, 2, 4]
    nums[0] += nums.remove(0)
    println(f"add {nums[0]} {nums[1]} {nums.size()}")
    reals = [1.0, 2.0, 4.0]
    reals[0] += reals.remove(0)
    println(f"float {reals[0]} {reals[1]}")
    reals = [1.0, 2.0, 4.0]
    reals[0] -= reals.swap_remove(0)
    println(f"float {reals[0]} {reals[1]}")
    nums = [6]
    nums[0] |= nums.remove(0)
    println(f"last {nums.size()}")
}

fn written_out() {
    nums    = [1, 2, 4]
    nums[0] = nums[0] | nums.remove(0)
    println(f"or {nums[0]} {nums[1]} {nums.size()}")
    nums    = [6, 1, 4]
    nums[1] = nums[1] ^ nums.swap_remove(0)
    println(f"xor {nums[0]} {nums[1]} {nums.size()}")
    nums    = [7, 2, 4]
    nums[0] = nums[0] & nums.remove(1) + 1
    println(f"and {nums[0]} {nums[1]} {nums.size()}")
    nums    = [1, 2, 4]
    nums[0] = nums[0] + nums.remove(0)
    println(f"add {nums[0]} {nums[1]} {nums.size()}")
    reals    = [1.0, 2.0, 4.0]
    reals[0] = reals[0] + reals.remove(0)
    println(f"float {reals[0]} {reals[1]}")
    reals    = [1.0, 2.0, 4.0]
    reals[0] = reals[0] - reals.swap_remove(0)
    println(f"float {reals[0]} {reals[1]}")
    nums    = [6]
    nums[0] = nums[0] | nums.remove(0)
    println(f"last {nums.size()}")
}

// An entry the value adds can move the map's storage: the place is formed
// after it, and no store is lost.
fn entries() {
    var counts: {i32: i32}
    var kept               = 0
    for var k = 0; k < 400; ++k {
        counts[1] = 1
        counts[1] |= (counts[k + 10] = 6)
        kept += (counts[1] == 7) as i32
    }

    println(f"entries {kept}")
}

fn main() -> i32 {
    written_out()
    compound()
    entries()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.O0.exe
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// CHECK: or 1 4 2
// CHECK-NEXT: xor 4 7 2
// CHECK-NEXT: and 3 4 2
// CHECK-NEXT: add 2 4 2
// CHECK-NEXT: float 2 4
// CHECK-NEXT: float 0 2
// CHECK-NEXT: last 0
// CHECK-NEXT: or 1 4 2
// CHECK-NEXT: xor 4 7 2
// CHECK-NEXT: and 3 4 2
// CHECK-NEXT: add 2 4 2
// CHECK-NEXT: float 2 4
// CHECK-NEXT: float 0 2
// CHECK-NEXT: last 0
// CHECK-NEXT: entries 400
