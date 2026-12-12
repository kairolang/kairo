// Imported by main.k. Compile-time assertions at file scope, in a module
// body and in a record body of a module that is not the program's root:
// checks, not statements of a script, so this file stays a library.

eval assert sizeof i32 == 4, "i32 is four bytes"
assert static sizeof i64 == 8, "i64 is eight bytes"

pub struct Pair {
    pub var a: i32
    pub var b: i32

    eval assert sizeof Pair == 8, "Pair is two i32s"
}

eval assert sizeof Pair == 8, "Pair is complete at file scope"

pub module inner {
    eval assert sizeof u16 == 2, "u16 is two bytes"

    pub fn three() -> i32 {
        return 3
    }
}

pub fn sum(p: Pair) -> i32 {
    return p.a + p.b
}
