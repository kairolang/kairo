// A `PanicYield` of a smaller panic set widens to one of a larger set: the
// frame moves over, and the error still reaches the step that drives it.
struct E1 { var code: i32 }
struct E2 { var why: i32 }

fn narrow(n: i32) panic(E1) -> yield i32 {
    for var i = 0; i < n; ++i {
        yield i
    }

    panic E1 { code: 99 }
}

fn drive(h: PanicYield<i32, E1, E2>) -> i32 {
    var t: i32 = 0
    try {
        for x in h {
            t += x
        }
    } catch e: E1 {
        t += e.code
    } catch e: E2 {
        t += 1000
    }

    return t
}

fn main() -> i32 {
    var a = narrow(3)
    var w = PanicYield<i32, E1, E2>(a)
    if drive(w) != 102 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
