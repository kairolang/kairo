// A struct literal builds every field once, where the field is, in declared
// order, with the defaults in their declared places, and a struct that
// declares a constructor is no different from one that does not. A
// zero-sized field with a lifecycle is built like any other, left out,
// written or defaulted: no copy of it is made and no temporary destroyed.

import std::io::println

var log: string

fn note(c: char) {
    log.push(c)
}

fn tick(c: char) -> u8 {
    note(c)
    return 1
}

fn flush(const what: string) {
    println(f"{what}: {log}")
    log = ""
}

// zero-sized: no fields
class Guard {
    fn Guard(self) {
        note('g')
    }

    fn Guard(self, k: u8) {
        note('G')
    }

    @copy fn Guard(self, const other: Self) {
        note('c')
    }

    fn op finally(self) {
        note('d')
    }
}

class Pre {
    var v: u8 = 0

    fn Pre(self) {
        note('p')
    }

    @copy fn Pre(self, const other: Self) {
        self.v = other.v
        note('P')
    }

    fn op finally(self) {
        note('q')
    }
}

struct Agg {
    var x: u8    = tick('x')
    var g: Guard
    var y: u8
    var a: Pre
}

struct Ctor {
    var x: u8    = tick('x')
    var g: Guard
    var y: u8
    var a: Pre

    fn Ctor(self) {
        note('k')
    }
}

struct Dflt {
    var x: u8    = tick('x')
    var g: Guard = Guard(3)
    var y: u8    = tick('y')
}

struct DfltCtor {
    var x: u8    = tick('x')
    var g: Guard = Guard(3)
    var y: u8    = tick('y')

    fn DfltCtor(self) {
        note('k')
    }
}

struct Arr {
    var gs: [Guard; 2]
    var y:  u8

    fn Arr(self) {
        note('k')
    }
}

fn make() -> Ctor {
    return Ctor { y: tick('y'), a: Pre() }
}

fn main() -> i32 {
    {
        var s = Agg { y: tick('y'), a: Pre() }
        note('|')
    }

    flush("agg")
    {
        var s = Ctor { y: tick('y'), a: Pre() }
        note('|')
    }

    flush("ctor")
    {
        var s = Agg { g: Guard() }
        note('|')
    }

    flush("agg-written")
    {
        var s = Ctor { g: Guard(), y: tick('y') }
        note('|')
    }

    flush("ctor-written")
    {
        var s = make()
        note('|')
    }

    flush("returned")
    {
        var s = Dflt { }
        note('|')
    }

    flush("default")
    {
        var s = DfltCtor { y: 2 }
        note('|')
    }

    flush("ctor-default")
    {
        var s = DfltCtor()
        note('|')
    }

    flush("called")
    {
        var s = Arr { y: tick('y') }
        note('|')
    }

    flush("array")
    {
        var s = Arr { gs: [Guard(), Guard(3)], y: tick('y') }
        note('|')
    }

    flush("array-written")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}agg: xgyp|qd{{$}}
// CHECK-NEXT: {{^}}ctor: xgyp|qd{{$}}
// CHECK-NEXT: {{^}}agg-written: xgp|qd{{$}}
// CHECK-NEXT: {{^}}ctor-written: xgyp|qd{{$}}
// CHECK-NEXT: {{^}}returned: xgyp|qd{{$}}
// CHECK-NEXT: {{^}}default: xGy|d{{$}}
// CHECK-NEXT: {{^}}ctor-default: xG|d{{$}}
// CHECK-NEXT: {{^}}called: xGyk|d{{$}}
// CHECK-NEXT: {{^}}array: ggy|dd{{$}}
// CHECK-NEXT: {{^}}array-written: gGy|dd{{$}}
