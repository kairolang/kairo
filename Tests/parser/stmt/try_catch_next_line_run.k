// A 'catch' may stand on a line of its own after the closing brace of a 'try' block or
// of another arm, past blank lines and comments, as 'else' and 'finally' may.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

enum Bad { Low, High }
enum Worse { Lost }

fn risky(n: i32) panic(Bad, Worse) -> i32 {
    if n == 1 { panic Bad::Low }
    if n == 2 { panic Worse::Lost }
    return 10
}

fn one_line(n: i32) -> i32 {
    var r: i32 = 0
    try { r = risky(n) }
    catch e { r = 7 }
    return r
}

fn two_arms(n: i32) -> i32 {
    var r: i32 = 0
    try {
        r = risky(n)
    }

    // What may be lost is told apart from what is only bad.
    catch e: Worse {
        r = 5
    }
    catch e {
        r = 6
    }
    finally {
        r += 100
    }

    return r
}

fn main() -> i32 {
    if one_line(0) != 10 { return 1 }
    if one_line(1) != 7 { return 2 }
    if two_arms(0) != 110 { return 3 }
    if two_arms(1) != 106 { return 4 }
    if two_arms(2) != 105 { return 5 }
    return 0
}
