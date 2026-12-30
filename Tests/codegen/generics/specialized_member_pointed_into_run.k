// A pointer into a temporary of an f-string's hole is good to the end of the
// statement at every instance of a generic body, whichever type a specialization
// gives the member that made the temporary. So is a `string` that is a view of it,
// and a pointer into the nullable that a parameter makes of it

import std::io::println

/// Overwrites its bytes when it ends
class Name {
    pub var s:    [u8]
    pub var text: string

    pub fn Name(self) {
        self.s.push(65)
        self.text = f"a text long enough for the heap {1}{2}{3}"
    }

    @copy pub fn Name(self, const o: Self) {
        self.s.push(o.s[0])
        self.text = f"{o.text[0..32]}{1}{2}{3}"
    }

    pub fn op finally(self) {
        self.s[0] = 66
        unsafe {
            var unsafe *p = self.text.data() as unsafe *u8
            for var i: usize = 0; i < 20; ++i {
                p[i] = 66
            }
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
}

class <> Box<u8> {
    pub var k: i32 = 700

    pub fn get(const self) -> i32 {
        return self.k
    }
}

fn <U> at(const x: U) -> *const U {
    return &x
}

interface Shown {
    fn shown(const self) -> i32
    fn label(const self) -> string
}

extend Name impl Shown {
    pub fn shown(const self) -> i32 {
        return self.s[0] as i32
    }

    pub fn label(const self) -> string {
        return self.text[0..20]
    }
}

extend u8 impl Shown {
    pub fn shown(const self) -> i32 {
        return self as i32
    }

    pub fn label(const self) -> string {
        return "a small number"
    }
}

extend i32 impl Shown {
    pub fn shown(const self) -> i32 {
        return self
    }

    pub fn label(const self) -> string {
        return "a number"
    }
}

fn <U impl Shown> show(const p: *const U, n: i32) -> i32 {
    return p->shown() + n
}

fn <U impl Shown> label_of(const x: U) -> string {
    return x.label()
}

fn <U impl Shown> first(const x: U?) -> *const U {
    return &unwrap!(x)
}

fn none() -> i32 {
    println("between")
    return 0
}

fn <T impl Shown> body(const b: *Box<T>) {
    println(f"{show(at(b->get()), none())}")
    println(f"{label_of(b->get())} {none()}")
}

fn <T impl Shown> wrapped(const b: *Box<T>) {
    println(f"{show(first<T>(b->get()), none())}")
}

fn main() -> i32 {
    var n = Name()
    var a = Box<Name>(n)
    var b = Box<u8>()
    body(&a)
    body(&b)
    wrapped(&a)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      between
// CHECK-NEXT: 65
// CHECK-NEXT: between
// CHECK-NEXT: a text long enough f 0
// CHECK-NEXT: between
// CHECK-NEXT: 700
// CHECK-NEXT: between
// CHECK-NEXT: a number 0
// CHECK-NEXT: between
// CHECK-NEXT: 65
