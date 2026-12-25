// 'a ?? b' and 'if a? => a else => b' go on past a 'b' that never returns only where 'a'
// holds a value, so 'a' is proven after them, as after an 'if' whose other branch leaves.
import std::io::println

fn die() -> ! {
    crash!("die")
}

fn with_a_crash(a: i32?) -> i32 {
    var n = a ?? crash!("none")
    return n + a
}

fn with_a_call(a: i32?) -> i32 {
    var n = a ?? die()
    return n + a
}

fn with_an_if(a: i32?) -> i32 {
    var n = if a? => a else => die()
    return n + a
}

fn with_an_else_if(a: i32?, b: i32?) -> i32 {
    var n = if !a? => die() else if b? => b else => crash!("none")
    return n + a + b
}

fn with_a_match(a: i32?, k: i32) -> i32 {
    var n = match k {
        case 1 => if a? => a else => die()
        default => die()
    }

    return n + a
}

fn main() -> i32 {
    println(
        f"{with_a_crash(2)} {with_a_call(3)} {with_an_if(4)} {with_an_else_if(1, 2)} {with_a_match(5, 1)}",
    )

    return 0
}

// RUN-OUT: 4 6 8 5 10

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=RUN-OUT
