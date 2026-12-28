// Four threads update one place at a time and lose nothing: `+=` and `-=`,
// `++` and `--`, the operators only a loop does (`*=`, `/=`), a float and a
// pointer; through a captured pointer, a field, an element, a static and a
// field of a generic class.

ffi "c++" import "thread"

import cxx::std::thread as Thread
import std::io::println

class <T> Meter {
    pub var n: atomic i64 = 0

    fn Meter(self) { }

    fn add(self) {
        self.n += (sizeof T) as i64
    }
}

struct Shared {
    var n: atomic i64      = 0
    var a: [atomic i64; 2] = [0, 0]
}

static total: atomic i64 = 0

fn run(body: fn()) {
    var a = Thread(body)
    var b = Thread(body)
    var c = Thread(body)
    var d = Thread(body)
    a.join()
    b.join()
    c.join()
    d.join()
}

fn main() -> i32 {
    var n: atomic i64 = 0
    run(
        fn () |*n| {
            for _ in 0..250_000 {
                *n += 3
                *n -= 2
            }
        },
    )

    var up:   atomic i32 = 0
    var down: atomic i32 = 1_000_000
    run(
        fn () |*up, *down| {
            for _ in 0..250_000 {
                ++*up
                (*down)--
            }
        },
    )

    println(f"{n} {up} {down}")

    var m: atomic i64 = 0
    run(
        fn () |*m| {
            for _ in 0..100_000 {
                *m += 1
                *m *= 1
                *m /= 1
            }
        },
    )

    var f: atomic f64 = 0.0
    run(
        fn () |*f| {
            for _ in 0..100_000 {
                *f += 1.0
            }
        },
    )

    println(f"{m} {f}")

    var s     = Shared()
    var meter = Meter<bool>()
    run(
        fn () |*s, *meter| {
            for _ in 0..100_000 {
                s->n += 1
                s->a[1] += 1
                total += 1
                meter->add()
            }
        },
    )

    println(f"{s.n} {s.a[0]} {s.a[1]} {total} {meter.n}")

    var base: i64                = 0
    var p:    atomic unsafe *i64 = unsafe (&base as unsafe *i64)
    var start                    = p as usize
    run(
        fn () |*p| {
            for _ in 0..100_000 {
                (*p)++
            }
        },
    )

    println(f"{(p as usize - start) / 8}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux || host-darwin
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1000000 1000000 0
// CHECK-NEXT: 400000 400000
// CHECK-NEXT: 400000 0 400000 400000 400000
// CHECK-NEXT: 400000
