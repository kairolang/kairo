// The parts of a place in a container run once, at the place's turn: the
// container, each index and its bounds check, then the value, the arguments
// and the call. A compound assignment reads the old value before its value
// runs. The last value handed to a parameter that keeps it is built in the
// parameter, with no move of its own. A value that takes an element out of
// the vector leaves the place where it was. An index out of range stops the
// program before the value runs.

import std::io::println

class Box {
    pub var n: i32
    fn Box(self, n: i32) {
        self.n = n
    }

    fn set(self, a: i32, b: i32) {
        self.n = a * 10 + b
    }

    fn take(self, l: Loud) {
        println(f"  taken {l.n}")
        self.n = l.n
    }
}

class Loud {
    pub var n: i32
    fn Loud(self, n: i32) {
        self.n = n
    }

    @move fn Loud(self, other: Self) {
        println(f"  moved {other.n}")
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        println(f"  ended {self.n}")
    }
}

var nums:   [i32]      = [1, 2, 3]
var nested: [[i32]]    = [[1, 2], [3, 4]]
var boxes:  [Box]      = [Box(1)]
var texts:  [string]   = ["abc"]
var maybe:  [i32?]     = [null]
var counts: {i32: i32} = {1: 1}

fn i(n: usize) -> usize {
    println(f"  index {n}")
    return n
}

fn v(n: i32) -> i32 {
    println(f"  value {n}")
    return n
}

fn over(n: i32) -> i32 {
    nums[0] = 100
    return n
}

fn bump(@inout a: i32, n: i32) {
    a += n
}

fn width(const s: string, n: i32) -> i32 {
    return (s.size() as i32) + n
}

fn main() -> i32 {
    println("assign")
    nums[i(0)] = v(5)
    println("compound")
    nums[i(0)] += v(1)
    println(f"  is {nums[0]}")
    println("nested")
    nested[i(1)][i(0)] = v(2)
    println(f"  is {nested[1][0]}")
    println("nullable")
    maybe[i(0)] = v(3)
    println(f"  is {maybe[0] ?? -1}")
    println("receiver")
    boxes[i(0)].set(v(3), v(4))
    println(f"  is {boxes[0].n}")
    println("inout")
    bump(&nums[i(0)], v(4))
    println(f"  is {nums[0]}")
    println("const")
    println(f"  is {width(texts[i(0)], v(5))}")
    println("named")
    println(f"  is {width(n: v(6), s: texts[i(0)])}")
    println("kept")
    boxes[i(0)].take(Loud(v(7)))
    println("written by its value")
    nums[0] = 2
    nums[0] += over(1)
    println(f"  is {nums[0]}")
    nums[0] = 2
    nums[0] = nums[0] + over(1)
    println(f"  is {nums[0]}")
    var w: usize = 0
    nums[w++] = w as i32
    println(f"  is {nums[0]}")
    counts[1] += v(8)
    println(f"  is {counts[1]}")
    println("taken out by its value")
    nums[i(0)] = nums.pop() ?? -1
    println(f"  is {nums[0]} of {nums.size()}")
    nums[nums.size() - 1] = nums.pop() ?? -1
    println(f"  size {nums.size()}")
    println("out of range")
    nums[i(9)] = v(9)
    return 0
}

// --- lit wiring --------------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe %t.o2.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/o0
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: not --crash %t.o2.exe 2>&1 | %FileCheck %s --check-prefix=OUT --match-full-lines
//
// OUT: assign
// OUT-NEXT:   index 0
// OUT-NEXT:   value 5
// OUT-NEXT: compound
// OUT-NEXT:   index 0
// OUT-NEXT:   value 1
// OUT-NEXT:   is 6
// OUT-NEXT: nested
// OUT-NEXT:   index 1
// OUT-NEXT:   index 0
// OUT-NEXT:   value 2
// OUT-NEXT:   is 2
// OUT-NEXT: nullable
// OUT-NEXT:   index 0
// OUT-NEXT:   value 3
// OUT-NEXT:   is 3
// OUT-NEXT: receiver
// OUT-NEXT:   index 0
// OUT-NEXT:   value 3
// OUT-NEXT:   value 4
// OUT-NEXT:   is 34
// OUT-NEXT: inout
// OUT-NEXT:   index 0
// OUT-NEXT:   value 4
// OUT-NEXT:   is 10
// OUT-NEXT: const
// OUT-NEXT:   index 0
// OUT-NEXT:   value 5
// OUT-NEXT:   is 8
// OUT-NEXT: named
// OUT-NEXT:   value 6
// OUT-NEXT:   index 0
// OUT-NEXT:   is 9
// OUT-NEXT: kept
// OUT-NEXT:   index 0
// OUT-NEXT:   value 7
// OUT-NEXT:   taken 7
// OUT-NEXT:   ended 7
// OUT-NEXT: written by its value
// OUT-NEXT:   is 3
// OUT-NEXT:   is 3
// OUT-NEXT:   is 1
// OUT-NEXT:   value 8
// OUT-NEXT:   is 9
// OUT-NEXT: taken out by its value
// OUT-NEXT:   index 0
// OUT-NEXT:   is 3 of 2
// OUT-NEXT:   size 1
// OUT-NEXT: out of range
// OUT-NEXT:   index 9
// OUT-NEXT: index 9 is out of bounds for length 1
