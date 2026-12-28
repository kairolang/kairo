// A method the specialization that serves the base declares, and the primary
// does not (or with another return), is overridden like any other; one only
// the primary declares is not there to override, and a method of the same name
// is the class's own.

ffi "c++" import "override_specialized_base.h"

import std::io::println

class <T> Sink {
    pub virtual fn put(self, x: T) -> i32 {
        return 1
    }

    pub virtual fn take(self, x: T) -> i32 {
        return 1
    }
}

class <> Sink<string> {
    pub virtual fn put(self, x: string, y: i32) -> i32 {
        return 2
    }

    pub virtual fn take(self, x: string) -> string {
        return "base"
    }
}

class <> Sink<f64> {
    pub virtual fn other(self) -> i32 {
        return 7
    }

    pub virtual fn more(self, x: i32) -> i32 {
        return x
    }
}

fn put_string(t: *Sink<string>) -> i32 {
    return t->put("a", 1)
}

fn take_string(t: *Sink<string>) -> string {
    return t->take("a")
}

class Put derives Sink<string> {
    pub override fn put(self, x: string, y: i32) -> i32 {
        return 3
    }
}

class Take derives Sink<string> {
    pub fn take(self, x: string) -> string {
        return "own"
    }
}

class First derives Sink<f64> {
    pub fn take(self, x: f64) -> i32 {
        return 4
    }

    pub fn more(self) -> i32 {
        return 5
    }
}

class Second derives Sink<i32>, Sink<f64> {
    pub fn take(self, x: f64) -> i32 {
        return 6
    }
}

class CxxFull derives Snk<f64> {
    pub fn put(self, x: f64) -> f32 {
        return 20.0
    }
}

class CxxPartial derives Snk<unsafe *i32> {
    pub override fn put(self, x: unsafe *i32) -> f32 {
        return 21.0
    }
}

class CxxChosen derives Small<i16> {
    pub override fn put(self, x: i16) -> f32 {
        return 22.0
    }
}

class CxxValue derives Three {
    pub override fn put(self, x: i32) -> f32 {
        return 23.0
    }
}

fn main() {
    var put  = Put()
    var take = Take()
    println(f"{put_string(&put)} {take_string(&take)}")
    // CHECK: {{^}}3 own{{$}}
    var first  = First()
    var second = Second()
    println(f"{first.take(1.0)} {first.other()} {first.more()} {first.more(8)}")
    // CHECK-NEXT: {{^}}4 7 5 8{{$}}
    println(f"{second.take(1.0)} {second.other()}")
    // CHECK-NEXT: {{^}}6 7{{$}}
    var full = CxxFull()
    var part = CxxPartial()
    println(
        f"{put_double(unsafe &full) as i32} {put_pointer(unsafe &part) as i32}",
    )

    // CHECK-NEXT: {{^}}20 21{{$}}
    var chosen = CxxChosen()
    var value  = CxxValue()
    println(
        f"{put_small(unsafe &chosen) as i32} {put_three(unsafe &value) as i32}",
    )

    // CHECK-NEXT: {{^}}22 23{{$}}
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
