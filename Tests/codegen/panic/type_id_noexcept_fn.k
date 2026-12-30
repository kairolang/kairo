// `unsafe fn` and `@unwind(never) unsafe fn` are two types, so an error type over
// each has its own id: one set holds both, and each `catch` arm runs for its own.

struct <F> Bad {
    var f: F
    var n: i32
}

type May = unsafe fn(i32) -> i32
type Never = @unwind(never) unsafe fn(i32) -> i32

fn twice(x: i32) -> i32 {
    return 2 * x
}

fn risky(k: i32) panic(Bad<May>, Bad<Never>) -> i32 {
    if k == 1 {
        panic Bad<May> { f: twice, n: 10 }
    }

    if k == 2 {
        panic Bad<Never> { f: twice, n: 20 }
    }

    return k
}

fn main() -> i32 {
    var a = try risky(1) catch e: Bad<May> => e.n catch e: Bad<Never> => 100 + e.n
    var b = try risky(2) catch e: Bad<May> => 100 + e.n catch e: Bad<Never> => e.n
    var c = try risky(3) catch => 0
    return a + b + c // 10 + 20 + 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 33
