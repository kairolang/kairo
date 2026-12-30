// An `if` with a `T` arm beside a `T?` arm makes a `T?` of the one it takes, and
// a `??` of two nullables does the same with its left value. That object lives to
// the end of the statement, so a view into it is still read while the statement
// formats a string

import std::io::println

class Row {
    var cells: [i32; 4]
    fn Row(self, n: i32) {
        self.cells = [n, n, n, n]
    }

    @copy fn Row(self, const other: Self) {
        self.cells = [other.cells[0], other.cells[1], other.cells[2], other.cells[3]]
    }

    fn op finally(self) {
        self.cells[0] = -99
    }
}

class Seed {
    var n: i32
    fn Seed(self, n: i32) {
        self.n = n
    }

    pub fn op as(const self) -> Row {
        return Row(self.n)
    }
}

fn plain(const row: Row) -> [const i32;] {
    return row.cells
}

fn view(const row: Row?) -> [const i32;] {
    return unwrap!(row).cells
}

fn make(some: bool) -> Row? {
    if some {
        return Row(40)
    }

    return null
}

fn head(cells: [const i32;], const text: string) -> i32 {
    return cells[0]
}

fn <T> address(const x: T?) -> usize {
    return unsafe (&unwrap!(x) as unsafe *void as usize)
}

fn load(at: usize, const text: string) -> i32 {
    return *unsafe (at as unsafe *void as unsafe *i32)
}

fn <T> pick(const maybe: T?, const sure: T, first: bool) -> i32 {
    return load(address(if (first) => (maybe) else => (sure)), f"{first}")
}

fn main() -> i32 {
    var sure  = Row(41)
    var maybe = make(true)
    var other = make(true)
    var none  = make(false)
    var k     = 1
    var first = head(view(if (k == 2) => (maybe) else => (sure)), f"{k}")
    println(f"variable {first}")
    println(f"hole {head(view(if (k == 2) => (maybe) else => (sure)), f"{k}")}")
    println(
        f"behind unsafe {head(view(unsafe (if (k == 2) => (maybe) else => (sure))), f"{k}")}",
    )

    println(
        f"nested {head(view(if (k == 2) => (maybe) else => (if (k == 1) => (sure) else => (other))), f"{k}")}",
    )

    println(
        f"else if {head(view(if (k == 2) => (maybe) else if (k == 1) => (sure) else => (other)), f"{k}")}",
    )

    println(f"generic {pick(maybe, sure, k == 2)}")
    println(
        f"coalesce {head(view(maybe ?? other), f"{k}")} {head(view(none ?? other), f"{k}")}",
    )

    println(
        f"one type {head(view(if (k == 1) => (maybe) else => (other)), f"{k}")}",
    )

    var seed = Seed(42)
    println(
        f"cast to nullable {head(view(if (k == 2) => (maybe) else => (sure as Row?)), f"{k}")}",
    )

    println(
        f"cast to class {head(plain(if (k == 2) => (sure) else => (seed as Row)), f"{k}")}",
    )

    println(
        f"unsafe cast {head(plain(unsafe (if (k == 2) => (sure) else => (unsafe (seed as Row)))), f"{k}")}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe && %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe && %t.exe | %FileCheck %s
// CHECK: variable 41
// CHECK-NEXT: hole 41
// CHECK-NEXT: behind unsafe 41
// CHECK-NEXT: nested 41
// CHECK-NEXT: else if 41
// CHECK-NEXT: generic 41
// CHECK-NEXT: coalesce 40 40
// CHECK-NEXT: one type 40
// CHECK-NEXT: cast to nullable 41
// CHECK-NEXT: cast to class 42
// CHECK-NEXT: unsafe cast 42
