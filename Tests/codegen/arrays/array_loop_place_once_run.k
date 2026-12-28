// The array a `for` runs over is evaluated once, before the first element:
// one read through a class's `op ->`, one a call's pointer reaches, const or
// not, and one of a `thread` variable. A loop that writes its elements
// writes the array itself, and one whose body gives the pointer or the index
// of its header another value runs over the first array

import std::io::println

var runs: i32 = 0

fn filled() -> i32 {
    runs += 1
    return 4
}

class Data {
    pub var xs:    [i32; 3]    = [1, 2, 3]
    pub var names: [string; 2] = ["a", "b"]
    pub fn Data(self) { }
}

class Numbers {
    pub var xs: [i32; 2]
    pub fn Numbers(self, n: i32) {
        self.xs = [n, n + 1]
    }
}

thread local: Numbers = Numbers(filled())

class Handle {
    pub var data: Data
    pub fn Handle(self) {
        self.data = Data()
    }

    pub fn op ->(const self) -> *const Data {
        runs += 1
        return const &self.data
    }

    pub fn get(const self) -> *const Data {
        runs += 1
        return const &self.data
    }

    pub fn edit(self) -> *Data {
        runs += 1
        return &self.data
    }
}

fn main() -> i32 {
    var h = Handle()
    var t = 0
    for x in h->xs {
        t += x
    }

    println(f"arrow {t} {runs}")

    for const s in h->names {
        println(s)
    }

    println(f"strings {runs}")

    for x in h.get()->xs {
        t += x
    }

    println(f"const {t} {runs}")

    for *x in h.edit()->xs {
        *x += 10
    }

    println(f"written {h.data.xs[0]} {h.data.xs[2]} {runs}")

    for x in local.xs {
        t += x
    }

    println(f"thread {t} {runs}")

    var other = Data()
    var last  = Data()
    for *y in last.xs {
        *y += 6
    }

    var *p = &other
    for x in p->xs {
        p = &last
        println(f"pointer {x}")
    }

    var rows: [[i32; 2]; 2] = [[1, 2], [3, 4]]
    var i                   = 0
    for x in rows[i] {
        i = 1
        println(f"index {x}")
    }

    var *q = &rows[0]
    for *x in *q {
        q = &rows[1]
        *x += 20
    }

    println(f"written {rows[0][0]} {rows[0][1]} {rows[1][0]} {rows[1][1]}")

    // the array itself, which the body changes
    for x in rows[0] {
        rows[0][1] = 5
        println(f"own {x}")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      arrow 6 1
// CHECK-NEXT: a
// CHECK-NEXT: b
// CHECK-NEXT: strings 2
// CHECK-NEXT: const 12 3
// CHECK-NEXT: written 11 13 4
// CHECK-NEXT: thread 21 5
// CHECK-NEXT: pointer 1
// CHECK-NEXT: pointer 2
// CHECK-NEXT: pointer 3
// CHECK-NEXT: index 1
// CHECK-NEXT: index 2
// CHECK-NEXT: written 21 22 3 4
// CHECK-NEXT: own 21
// CHECK-NEXT: own 5
