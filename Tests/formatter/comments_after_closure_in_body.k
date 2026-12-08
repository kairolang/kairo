// RUN: %kfmt --check %s
// RUN: %kfmt --stdout %s | diff -u %s -
//
// Own-line comments after a closure's closing brace inside a function
// body stay where they are; the file is formatted, not refused.

fn run(f: fn() -> i32) -> i32 {
    return f()
}

fn main() -> i32 {
    var f = fn () -> i32 {
        return 1
    }

    // first comment after the closure
    // second comment after the closure
    var x = f()
    return x
}

// top-level comment after the function
fn other() { }
