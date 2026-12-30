// An `inline` helper that takes a wide lane vector is called through a closure
// of its caller, which has the features the vector needs. Its other arguments
// still live to the end of the statement.

import std::io::println

class D {
    var n: i32
    var b: [i32; 4]

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n}")
        }

        self.b[0] = -100
    }
}

var out: string = ""

fn say(const s: string) {
    out.push_string(s)
    out.push_string(" ")
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {out}")
    out.clear()
}

pub inline fn lanes(const d: D, v: __builtin_f32x8, k: i32) -> [const i32;] {
    return d.b
}

fn show(s: [const i32;]) -> i32 {
    say("show")
    return s[0]
}

@no_inline
@target("avx2")
fn read(p: *__builtin_f32x8) -> i32 {
    return lanes(D(1), *p, 0)[0]
}

@no_inline
@target("avx2")
fn shown(p: *__builtin_f32x8) -> i32 {
    return show(lanes(D(1), *p, 0))
}

fn main() -> i32 {
    var v: __builtin_f32x8 = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
    var x                  = unsafe read(&v)
    end("read", x)
    x = unsafe shown(&v)
    end("shown", x)
    return 0
}

// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: if grep -qw avx2 /proc/cpuinfo; then %t.exe | %FileCheck %s; fi
// CHECK:      read: 1 ~1
// CHECK-NEXT: shown: 1 show ~1
