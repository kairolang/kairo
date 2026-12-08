// RUN: %kfmt --stdout %s | diff -u %S/expected/panic_imported_macro.k -
// RUN: %kfmt --check %S/expected/panic_imported_macro.k
//
// A panic set may be spelled by a macro the file imports. kfmt does not
// resolve imports, so the name is an unknown macro use there: the preprocessor
// reports it and the parser recovers without a syntax error of its own, and
// the declaration is formatted from its tokens.

import lib::e::*

pub fn f() panic(E!) -> i32 {
    return 0
}

pub fn g(x: i32) panic(E!, Other) -> i32 {
    return x
}
