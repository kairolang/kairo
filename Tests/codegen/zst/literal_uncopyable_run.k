// A field whose type can be neither copied nor moved takes a value in a
// struct literal, zero-sized or not, whether or not the struct declares a
// constructor: the value is built in the field. In a local, a returned
// value and a module's variable.

import std::io::println

var log: string

fn note(c: char) {
    log.push(c)
}

fn flush(const what: string) {
    println(f"{what}: {log}")
    log = ""
}

// zero-sized: no fields
class Pin {
    fn Pin(self) {
        note('i')
    }

    @copy fn Pin(self, const other: Self) = delete
    fn op finally(self) {
        note('j')
    }
}

class Big {
    var v: i32 = 0

    fn Big(self) {
        note('B')
    }

    fn Big(self, n: i32) {
        self.v = n
        note('b')
    }

    @copy fn Big(self, const other: Self) = delete
    fn op finally(self) {
        note('k')
    }
}

struct Agg {
    var p: Pin
    var b: Big
}

struct Ctor {
    var p: Pin
    var b: Big

    fn Ctor(self) {
        note('n')
    }
}

var glob: Ctor = Ctor { p: Pin(), b: Big(5) }

fn make(n: i32) -> Ctor {
    return Ctor { p: Pin(), b: Big(n + 1) }
}

fn main() -> i32 {
    flush("module")
    {
        var s = Agg { p: Pin(), b: Big(3) }
        note('|')
    }

    flush("agg")
    {
        var n = 4
        var s = Ctor { p: Pin(), b: Big(n) }
        if s.b.v != 4 {
            return 1
        }

        note('|')
    }

    flush("ctor")
    {
        var s = make(6)
        if s.b.v != 7 {
            return 2
        }

        note('|')
    }

    flush("returned")
    return glob.b.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe; echo "exit $?"; } | %FileCheck %s
// CHECK: {{^}}module: ib{{$}}
// CHECK-NEXT: {{^}}agg: ib|kj{{$}}
// CHECK-NEXT: {{^}}ctor: ib|kj{{$}}
// CHECK-NEXT: {{^}}returned: ib|kj{{$}}
// CHECK: exit 5
