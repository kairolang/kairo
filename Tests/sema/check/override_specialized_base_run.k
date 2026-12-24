// An override is matched against the body that serves its base: a full or a
// partial specialization, Kairo's or C++'s, first or second in the `derives`
// list. Where the primary declares the method `final`, or with another
// return, the override still builds and runs.

ffi "c++" import "override_specialized_base.h"

import std::io::println

class <T> Sink {
    pub final virtual fn put(self, x: T) -> i32 {
        return 1
    }

    pub virtual fn take(self, x: T) -> i32 {
        return 1
    }
}

class <> Sink<string> {
    pub virtual fn put(self, x: string) -> i32 {
        return 2
    }

    pub virtual fn take(self, x: string) -> string {
        return "base"
    }
}

class <P> Sink<*P> {
    pub virtual fn put(self, x: *P) -> i32 {
        return 3
    }
}

fn put_string(t: *Sink<string>) -> i32 {
    return t->put("a")
}

fn take_string(t: *Sink<string>) -> string {
    return t->take("a")
}

fn put_pointer_to(t: *Sink<*i32>, p: *i32) -> i32 {
    return t->put(p)
}

class Full derives Sink<string> {
    pub override fn put(self, x: string) -> i32 {
        return 10
    }
}

class Partial derives Sink<*i32> {
    pub override fn put(self, x: *i32) -> i32 {
        return 11
    }
}

// The second base is the specialization, the first the primary's instance.
class Second derives Sink<i32>, Sink<string> {
    pub fn put(self, x: string) -> i32 {
        return 12
    }

    pub fn take(self, x: string) -> string {
        return "second"
    }
}

// Which body serves the base is each instance's to say.
class <T> Open derives Sink<T> {
    pub override fn put(self, x: T) -> i32 {
        return 13
    }
}

class CxxFull derives Fin<f64> {
    pub fn put(self, x: f64) -> i32 {
        return 20
    }
}

class CxxPartial derives Fin<unsafe *i32> {
    pub override fn put(self, x: unsafe *i32) -> i32 {
        return 21
    }
}

class CxxSecond derives Snk<i32>, Snk<f64> {
    pub fn put(self, x: f64) -> f32 {
        return 22.0
    }
}

// C++ spells these arguments `int*` and `unsigned long` or `unsigned long
// long`; the override writes them as the base does.
class CxxPointer derives Snk<*i32> {
    pub override fn get(self, x: *i32) -> *i32 {
        return x
    }
}

class CxxSize derives Snk<usize> {
    pub override fn get(self, x: usize) -> usize {
        return x + 1
    }
}

fn main() {
    var n:   i32 = 1
    var full     = Full()
    var part     = Partial()
    println(f"{put_string(&full)} {put_pointer_to(&part, &n)}")
    // CHECK: {{^}}10 11{{$}}
    var second = Second()
    println(f"{put_string(&second)} {take_string(&second)}")
    // CHECK-NEXT: {{^}}12 second{{$}}
    var open = Open<string>()
    println(f"{put_string(&open)}")
    // CHECK-NEXT: {{^}}13{{$}}
    var cf = CxxFull()
    var cp = CxxPartial()
    var cs = CxxSecond()
    println(
        f"{fin_double(unsafe &cf)} {fin_pointer(unsafe &cp)} {put_double(unsafe &cs) as i32}",
    )

    // CHECK-NEXT: {{^}}20 21 22{{$}}
    var ptr  = CxxPointer()
    var size = CxxSize()
    println(f"{*ptr.get(&n)} {size.get(4)}")
    // CHECK-NEXT: {{^}}1 5{{$}}
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
