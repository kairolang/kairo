// RUN: %kfmt --stdout %s | diff -u %S/expected/eval_assert.k -
// RUN: %kfmt --check %S/expected/eval_assert.k
//
// A compile-time assertion is copied as written: `eval assert` is copied as written at file scope, in a module, in a
// type body and in a function, while the code around it is formatted.

eval assert sizeof i32 == 4, "i32 is four bytes"
eval assert sizeof i64 == 8, "i64 is eight bytes"

module m {
    eval assert sizeof u32 == 4
}

struct Pair {
    var a: i32
    var b: i32

    eval assert sizeof Pair == 8, "two i32s"
    eval assert sizeof Pair == 8
}

fn f() -> i32 {
    eval assert sizeof u8 == 1
    eval assert sizeof u16 == 2, "u16"
    return 0
}
