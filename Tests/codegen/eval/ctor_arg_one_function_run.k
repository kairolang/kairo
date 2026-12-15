// A constructor call over a generic parameter is run at the instance, so the
// function a generic body calls with it is the one the written value names.
import std::io

struct Sum {
    var t: i32
    eval fn Sum(self, n: i32) {
        if n > 1 {
            self.t = n
        } else {
            self.t = 1
        }
    }
}

fn <eval S: Sum> calls() -> i32 {
    static n: i32 = 0
    n += 1
    return n * 10 + S.t
}

fn <eval N: i32> through() -> i32 { return calls<Sum(N)>() }

fn main() -> i32 {
    var a = calls<Sum(2)>()     // 12
    var b = through<2>()        // 22: the same counter
    var c = calls<Sum { t: 2 }>()
    io::println(f"{a} {b} {c}")
    return if (a == 12 && b == 22 && c == 32) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
