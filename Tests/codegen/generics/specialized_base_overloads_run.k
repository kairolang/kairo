// A method that shares a name with its base's is one more overload of it. The
// base's are the ones of the specialization that serves it, where the primary
// declares no such method, or one the specialization has not.

import std::io::println

class <T> Sink {
    pub fn put(self, x: T) -> i32 {
        return 1
    }
}

class <> Sink<string> {
    pub fn more(self, x: i32) -> i32 {
        return x
    }
}

class <P> Sink<*P> {
    pub fn more(self, x: *P) -> i32 {
        return 3
    }
}

class Full derives Sink<string> {
    pub fn more(self) -> i32 {
        return 4
    }

    pub fn put(self) -> i32 {
        return 5
    }
}

class Partial derives Sink<*i32> {
    pub fn more(self) -> i32 {
        return 6
    }
}

fn main() {
    var full     = Full()
    var part     = Partial()
    var n:   i32 = 0
    println(f"{full.more()} {full.more(8)} {full.put()}")
    // CHECK: {{^}}4 8 5{{$}}
    println(f"{part.more()} {part.more(&n)}")
    // CHECK-NEXT: {{^}}6 3{{$}}
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
