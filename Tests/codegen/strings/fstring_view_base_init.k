// Derived constructors with f-strings passed to `const string` parameters.
// Dog: a base initializer, then a view; the base initializer still leads
// the body. Cat and Bird: the f-string is (or is inside) a base
// initializer's argument, which keeps the string form, since a
// mem-initializer cannot read a body local.

fn take(const s: string) -> usize {
    return s.size()
}

fn wrap(const s: string) -> string {
    return s.copy()
}

class Animal {
    pub var legs: i32

    fn Animal(self, legs: i32) {
        self.legs = legs
    }
}

class Dog derives Animal {
    pub var n: usize

    fn Dog(self, i: i32) {
        Animal::Animal(self, 4)
        self.n = take(f"dog {i}")
    }
}

class Named {
    pub var n: usize

    fn Named(self, const s: string) {
        self.n = s.size()
    }
}

class Cat derives Named {
    fn Cat(self, i: i32) {
        Named::Named(self, f"cat {i}")
    }
}

class Bird derives Named {
    fn Bird(self, i: i32) {
        Named::Named(self, wrap(f"bird {i}"))
    }
}

fn main() -> i32 {
    var d = Dog(5)
    var c = Cat(5)
    var b = Bird(5)
    return if d.n == 5 && d.legs == 4 && c.n == 5 && b.n == 6 => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR

// IR-LABEL: Cat::Cat(
// IR-NOT: view();
// IR: finish()
// IR-LABEL: Bird::Bird(
// IR-NOT: view();
// IR: finish()
