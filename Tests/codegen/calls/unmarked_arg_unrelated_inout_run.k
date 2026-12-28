// An `@inout` overload of a type the argument cannot be leaves the call as it
// is: a field read through its wrapper and a slice passed as a slice of const
// reach the parameter as they do with no other overload. It guards correct
// programs: a cast to the argument's own type would refuse both.
import std::io::println

class P {
    pub var a: i64 = 1
    pub var b: i8  = 0

    fn P(self) { }
}

class <T> Box {
    pub var v: T

    fn Box(self, x: T) {
        self.v = x
    }
}

fn log(@inout s: string) -> i32 {
    s = "z"
    return 0
}

fn log(const p: P) -> i32 {
    return 1
}

fn log(const p: [const i32;]) -> i32 {
    return p.size() as i32
}

fn total(@inout s: string) -> i32 {
    return 0
}

fn total(p: [const i32;]) -> i32 {
    return p.size() as i32
}

fn main() -> i32 {
    var b = Box<P>(P())
    println(f"field {log(b.v)}")

    var v: [i32; 3] = [1, 2, 3]
    var s: [i32;]   = v[0..3]
    println(f"slice {log(s)} {total(s)} {log(v)} {total(v)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe > %t.O2.out
// RUN: %FileCheck %s --match-full-lines < %t.O2.out
// CHECK:      field 1
// CHECK-NEXT: slice 3 3 3 3
