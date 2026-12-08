// RUN: %kfmt --stdout %s | diff -u %S/expected/type_imported_macro.k -
// RUN: %kfmt --check %S/expected/type_imported_macro.k
//
// A macro the file imports may stand where a type is written: a parameter, a
// return type, an array element. kfmt does not resolve imports, so the use is
// an unknown macro there and must not read as a syntax error.

import lib::e::*

pub fn f(x: E!) -> i32 {
    return 0
}

pub fn g() -> E! {
    return 0
}

pub fn h(xs: [E!]) -> i32 {
    return 0
}
