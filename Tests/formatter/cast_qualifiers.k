// RUN: %kfmt --stdout %s | diff -u %S/expected/cast_qualifiers.k -
// RUN: %kfmt --check %S/expected/cast_qualifiers.k
//
// The type after `as` keeps the qualifiers it is written with.

fn casts(n: i64) {
    var a   = n as   volatile i64
    var b   =  n as atomic i64
    var c    =   n as volatile const i64
    var d =   n as const volatile i64
}
