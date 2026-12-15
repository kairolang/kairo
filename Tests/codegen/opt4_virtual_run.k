// Virtual calls at -O4 (strict vtable pointers, whole-program
// devirtualization, dead virtual-function removal) compute what they do at
// -O0: through a base pointer over several classes, on an ADT whose
// payload is replaced by one of another class in place, and on a vector
// whose elements are relocated by bytes after a remove. -O4 strips the
// program's symbol table; with -g it keeps it.

import std::io

class Pet {
    pub var legs: i32
    fn Pet(self) { self.legs = 4 }
    virtual fn noise(const self) -> i32 { return 1 }
    virtual fn unused(const self) -> i32 { return 99 }
}

class Cat derives Pet {
    fn Cat(self) { }
    override fn noise(const self) -> i32 { return 3 }
}

class Dog derives Pet {
    fn Dog(self) { }
    override fn noise(const self) -> i32 { return 5 + self.legs }
}

enum Slot { C { c: Cat }, D { d: Dog }, Empty }

fn noise_of(p: *const Pet) -> i32 { return p->noise() }

fn slot_noise(const s: Slot) -> i32 {
    return match s {
        case .C(const c) => c.noise()
        case .D(const d) => d.noise()
        case .Empty => 0
    }
}

fn main() -> i32 {
    var cat = Cat()
    var dog = Dog()
    var pet = Pet()
    io::println(f"base {noise_of(const &cat)} {noise_of(const &dog)} {noise_of(const &pet)}")

    // the payload changes class each round, in the same storage
    var s = Slot::C { c: Cat() }
    var adt = 0
    var i = 0
    while i < 6 {
        adt = adt * 10 + slot_noise(s)
        if i % 3 == 0 {
            s = Slot::D { d: Dog() }
        } else if i % 3 == 1 {
            s = Slot::Empty
        } else {
            s = Slot::C { c: Cat() }
        }
        i += 1
    }
    io::println(f"adt {adt}")

    var v: [Cat] = []
    v.push(Cat())
    v.push(Cat())
    v.push(Cat())
    var before = v[0].noise()
    v.remove(0)
    var after = v[0].noise() + noise_of(const &v[1])
    io::println(f"vec {before} {after} {v.size()}")
    return noise_of(const &dog) - noise_of(const &cat)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-objdump, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 -o %t.d/o0 --cache-dir %t.d/c0
// RUN: %t.d/o0 > %t.d/o0.txt; echo "exit $?" >> %t.d/o0.txt
// RUN: %FileCheck %s --input-file=%t.d/o0.txt
// RUN: %kairo %s -O4 -o %t.d/o4 --cache-dir %t.d/c4
// RUN: %t.d/o4 > %t.d/o4.txt; echo "exit $?" >> %t.d/o4.txt
// RUN: diff %t.d/o0.txt %t.d/o4.txt
// RUN: %objdump -h %t.d/o4 | %FileCheck %s --check-prefix=STRIP
// RUN: %kairo %s -O4 -g -o %t.d/o4g --cache-dir %t.d/c4g
// RUN: %t.d/o4g > %t.d/o4g.txt; echo "exit $?" >> %t.d/o4g.txt
// RUN: diff %t.d/o0.txt %t.d/o4g.txt
// RUN: %objdump -h %t.d/o4g | %FileCheck %s --check-prefix=KEEP
// CHECK:      base 3 9 1
// CHECK-NEXT: adt 390390
// CHECK-NEXT: vec 3 6 2
// CHECK-NEXT: exit 6
// STRIP-NOT: .symtab
// KEEP:      .symtab
