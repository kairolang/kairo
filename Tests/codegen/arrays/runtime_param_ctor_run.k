// The length check of a constructor's runtime-array parameter sits after
// the base initializers, a base named through an alias included, and ahead
// of a field built from the array.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

class Animal {
    var n: i64

    fn Animal(self, n: i64) {
        self.n = n
    }
}

type Pet = Animal

class Dog derives Animal {
    var m: i64

    fn Dog(self, k: usize, const a: [i64; k]) {
        Animal::Animal(self, 4)
        self.m = a[0] + a.size() as i64
    }
}

class Cat derives Pet {
    const m: i64

    fn Cat(self, k: usize, const a: [i64; k]) {
        Pet::Animal(self, 5)
        self.m = a[1] + a.size() as i64
    }
}

class Fox derives Pet {
    var m: i64

    fn Fox(self, k: usize, const a: [i64; k]) {
        Pet::Animal(self, 6)
        self.m = a[2] + (sizeof a) as i64
    }
}

fn main() -> i32 {
    var w: [i64; len_of(3)]
    w[1] = 10
    w[2] = 20
    var d = Dog(len_of(3), w)
    var c = Cat(len_of(3), w)
    var f = Fox(len_of(3), w)
    io::println(f"{d.n} {d.m} {c.n} {c.m} {f.n} {f.m}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 4 3 5 13 6 44
