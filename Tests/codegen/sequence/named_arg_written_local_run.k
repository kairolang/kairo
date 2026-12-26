// Named arguments run in the order written, whatever parameter each names
// (functions-parameters.mdx, "Evaluation order"). A plain local that one
// argument writes by name (an assignment, `++`, a method that changes its
// receiver, a move) is read at its own turn: an argument written before the
// write sees the old value, one written after it sees the new one, after
// the call is put back in parameter order. A call whose result is a record
// is ordered the same way.
import std::io

var live: i32    = 0
var gs:   string = "g"

class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) {
        self.id = id
        live += 1
    }

    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id > 0 {
            live -= 1
        }

        self.id = 0
    }
}

class Ctr {
    pub var v: i32 = 1
    fn Ctr(self) { }
    pub fn bump(self) -> i32 {
        self.v = 5
        return 2
    }
}

fn setgs() -> i32 {
    gs = "G"
    return 3
}

fn h(a: i32, b: i32) -> i32 {
    return a * 10 + b
}

fn take(a: Res, n: i32) -> i32 {
    return a.id * 10 + n
}

fn hs(a: string, b: i32) -> string {
    var s = a.copy()
    s.push_string(f"{b}")
    return s
}

fn moved() -> i32 {
    var r = Res(8)
    return take(n: ({ r = Res(9); 1; }), a: r)
}

fn main() -> i32 {
    var x = 1
    io::println(f"assign, read after: {h(b: ({ x = 5; 2; }), a: x)}")
    x = 1
    io::println(f"assign, read before: {h(b: x, a: ({ x = 5; 2; }))}")
    var w = 3
    io::println(f"increment: {h(b: w++, a: w)}")
    var c = Ctr()
    io::println(f"method: {h(b: c.bump(), a: c.v)}")
    var s = "s"
    io::println(f"string: {hs(b: ({ s = "t"; 2; }), a: s)}")
    io::println(f"record result: {hs(b: setgs(), a: gs)}")
    io::println(f"move: {moved()} live={live}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: assign, read after: 52
// OUT-NEXT: assign, read before: 21
// OUT-NEXT: increment: 43
// OUT-NEXT: method: 52
// OUT-NEXT: string: t2
// OUT-NEXT: record result: G3
// OUT-NEXT: move: 91 live=0
