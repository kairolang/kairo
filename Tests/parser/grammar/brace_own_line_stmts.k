// The '{' of a statement's block, and of a closure's body, may stand on a
// later line than its header. Each form is written once on the header's line
// and once below it.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error

struct Boom { var v: i32 }

fn fails() panic(Boom) -> i32 {
    panic Boom { v: 1 }
}

fn apply(f: fn () -> i32) -> i32 { return f() }

fn main() -> i32 {
    var n = 0

    for i in 0..2 { n += 1 }
    for i in 0..2
    {
        n += 1
    }
    for var i = 0; i < 2; ++i
    {
        n += 1
    }
    eval for i in 0..2
    {
        n += 1
    }
    outer: for i in 0..2 // why

    // and why not
    {
        break outer
    }

    match n
    {
        case 0 { }
        default
        {
            n += 1
        }
    }
    var picked = match n
    {
        case 0 => 1
        default => 0
    }
    n += picked

    try
    {
        n += fails()
    }
    catch e
    {
        n += 1
    }
    finally
    {
        n += 1
    }

    unsafe
    {
        n += 1
    }

    var same = fn () -> i32 { return 1 }
    var typed = fn () -> i32
    {
        return 1
    }
    var untyped = fn ()
    {
        return 1
    }
    var one = 1
    var captured = fn () |one|
    {
        return one
    }
    n += same() + typed() + untyped() + captured()
    n += apply(fn () -> i32
    {
        return 1
    })

    // eight for the loops, the default arm, two for the try, one for
    // unsafe and five closures
    return n - 17
}
