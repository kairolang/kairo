// A generic function that takes a value as `const x: U` and infers `U` gets it
// in the type that the instance gives it, whatever the generic body was checked
// with: the error of a value that its storage cannot keep names this way
import std::io::println

class Big {
    pub var a: [i64; 40]

    pub fn Big(self) {
        for i in 0..40 {
            self.a[i] = i
        }
    }
}

class <T> Box {
    pub var k: T

    pub fn Box(self, const k: T) {
        self.k = k
    }

    pub fn get(const self) -> T {
        return self.k
    }

    pub fn far(const self) -> T {
        return self.k
    }

    pub fn real(const self) -> T {
        return self.k
    }

    pub fn text(const self) -> T {
        return self.k
    }

    pub fn big(const self) -> T {
        return self.k
    }

    pub fn put(self, const x: T?) -> i32 {
        return if x? => 1 else => -1
    }

    pub fn op [] (const self, i: usize) -> T {
        return self.k
    }

    pub static fn make(const x: T) -> T {
        return x
    }
}

class <> Box<u8> {
    pub var k: i32 = 700

    pub fn get(const self) -> i32 {
        return self.k
    }

    pub fn far(const self) -> i64 {
        return 5000000000
    }

    pub fn real(const self) -> f64 {
        return -2.5
    }

    pub fn text(const self) -> string {
        return "a text that is long enough for the heap"
    }

    pub fn big(const self) -> Big {
        return Big()
    }

    pub fn put(self, const x: i32?) -> i32 {
        return if x? => x else => -1
    }

    pub fn op [] (const self, i: usize) -> i32 {
        return self.k
    }

    pub static fn make(const x: u8) -> i32 {
        return 1000 + x as i32
    }
}

fn seven() -> i32 {
    return 7
}

fn <U> first(const x: U, y: i32) -> U {
    return x
}

fn <U> show(const x: U, y: i32) -> string {
    return f"{x} {y}"
}

fn <U> print(const x: U) {
    println(f"value {x}")
}

fn <U> print_with(const x: U) {
    println(f"with {show(x, seven())}")
}

fn <U> print_size(const x: U) {
    println(f"size {sizeof x}")
}

fn <T> all(b: *Box<T>, const x: T) {
    print(b->get())
    print(b->far())
    print(b->real())
    print(b->text())
    print(b->k)
    print((*b)[0])
    print(Box<T>::make(x))
    print(first(b->get(), seven()))
    print(b->put(b->get()))
    print_with(b->get())
    print_size(b->big())
}

fn main() -> i32 {
    var wide = Box<u16>(300)
    all(&wide, 9)
    var narrow = Box<u8>()
    all(&narrow, 9)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      value 300
// CHECK-NEXT: value 300
// CHECK-NEXT: value 300
// CHECK-NEXT: value 300
// CHECK-NEXT: value 300
// CHECK-NEXT: value 300
// CHECK-NEXT: value 9
// CHECK-NEXT: value 300
// CHECK-NEXT: value 1
// CHECK-NEXT: with 300 7
// CHECK-NEXT: size 2
// CHECK-NEXT: value 700
// CHECK-NEXT: value 5000000000
// CHECK-NEXT: value -2.5
// CHECK-NEXT: value a text that is long enough for the heap
// CHECK-NEXT: value 700
// CHECK-NEXT: value 700
// CHECK-NEXT: value 1009
// CHECK-NEXT: value 700
// CHECK-NEXT: value 700
// CHECK-NEXT: with 700 7
// CHECK-NEXT: size 320
