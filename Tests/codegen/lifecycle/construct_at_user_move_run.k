// A function of the module's own named `move` is an ordinary call when
// `__builtin_construct_at<T>(ptr, move(x))` builds from it: it runs, and its
// result is what the constructor takes. Only the builtin `move` hands `x`
// straight to the constructor.

import std::io::println

var moves: i64 = 0
var calls: i64 = 0

class Counted {
    var v: i64 = 0
    fn Counted(self, x: i64) {
        self.v = x
    }

    @move fn Counted(self, other: Self) {
        self.v = other.v
        moves += 1
    }
}

fn move(c: Counted) -> Counted {
    calls += 1
    return Counted(c.v + 10)
}

fn main() -> i32 {
    var a             = Counted(1)
    var buf: [u8; 64]
    unsafe {
        var p: *Counted = __builtin_construct_at<Counted>(
            &buf[0] as unsafe *u8,
            move(a),
        )

        println(f"calls={calls} v={p->v}")
        __builtin_destruct_at(p)
    }

    return 0
}

// OUT: calls=1 v=11

// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
