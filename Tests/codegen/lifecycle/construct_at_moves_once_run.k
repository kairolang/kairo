// `__builtin_construct_at<T>(ptr, move(x))` builds its object from `x` with
// one transfer: `x` reaches the constructor as it is, with no temporary
// between them that is moved a second time and then destroyed. Growing a
// [T] of a class that is not @relocatable builds each element in the new
// buffer that way, so 64 pushes cost one move per push plus one per element
// each growth carries over (8 + 16 + 32), and one destroy per element left
// behind in the old buffer.

import std::io::println

var moves: i64 = 0
var dtors: i64 = 0

class Counted {
    var v: i64 = 0
    fn Counted(self, x: i64) { self.v = x }
    @move fn Counted(self, other: Self) {
        self.v = other.v
        moves += 1
    }
    fn op finally(self) { dtors += 1 }
}

fn one() {
    var a = Counted(1)
    var buf: [u8; 64]
    unsafe {
        var p: *Counted = __builtin_construct_at<Counted>(&buf[0] as unsafe *u8, move(a))
        println(f"one: moves={moves} dtors={dtors} v={p->v}")
        __builtin_destruct_at(p)
    }
}

fn many() {
    moves = 0
    dtors = 0
    var xs: [Counted]
    for var i: i64 = 0; i < 64; ++i {
        xs.push(Counted(i))
    }
    println(f"many: moves={moves} dtors={dtors} len={xs.size()}")
}

fn main() -> i32 {
    one()
    many()
    return 0
}

// OUT: one: moves=1 dtors=0 v=1
// OUT-NEXT: many: moves=120 dtors=56 len=64

// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
