// `w.get().score()` on a C++ template over a bounded U: only the instance types
// the receiver, and where it is a U the call is the bound's, met here by
// extensions the library's file cannot see.

ffi "c++" import "wrap.h"

import self::rows::*

struct Pair {
    var a: i32
    var b: i32
}

extend Pair impl Score {
    fn score(const self) -> i32 {
        return self.a + self.b
    }
}

extend i64 impl Score {
    fn score(const self) -> i32 {
        return (self as i32) * 2
    }
}

extend i64 impl AddTo {
    fn add_to(const self, n: i32) -> i32 {
        return (self as i32) + n
    }
}

extend i64 impl Into<i64> {
    fn into_it(const self) -> i64 {
        return self + 1
    }
}

// own members, no extension
class Own impl Score {
    var n: i32
    fn Own(self, n: i32) {
        self.n = n
    }

    fn score(const self) -> i32 {
        return self.n
    }
}

class Pot {
    fn Pot(self) { }
}

extend Pot impl Scored {
    type Item = i64
    fn get(const self) -> i64 {
        return 4
    }
}

fn main() -> i32 {
    var l = Wrap<i64>(21)
    var p = Wrap<Pair>(Pair { a: 3, b: 4 })
    var o = Wrap<Own>(Own(9))
    if read(l) != 42 || read<i64>(l) != 42 || read(p) != 7 || read(o) != 9 {
        return 1
    }

    if read_ptr(l) != 84 || read_ptr(p) != 14 || read_ptr(o) != 18 {
        return 2
    }

    if read_local(l) != 42 || read_local(p) != 7 {
        return 3
    }

    if both(p, l) != 70 {
        return 4
    }

    if read_item(Pot(), l) != 50 {
        return 5
    }

    var h = Held<i64>(5)
    if h.read() != 10 || h.read_ext() != 11 {
        return 6
    }

    if read_into(l) != 22 {
        return 7
    }

    if read_if(l) != 42 || read_if(Wrap<f64>(1.0)) != -1 {
        return 8
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
