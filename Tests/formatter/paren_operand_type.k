// RUN: %kfmt --stdout %s | diff -u %S/expected/paren_operand_type.k -
// RUN: %kfmt --check %S/expected/paren_operand_type.k
//
// The type after `as`, and after an operator of a type condition, keeps the
// parens it is written with.

fn casts(v: unsafe *void, o: i32?) {
    var a   = unsafe (v as   (unsafe *i32)?)
    var b = o as (i32?)?
    var c    =   unsafe (v as ((unsafe *i32)?))
    var d = (unsafe (v as (unsafe *u8)?)) == a
    show(unsafe (v as (unsafe *i32)?), 1)
    var e =   unsafe (v as unsafe *i32)
    var f = 3   as (i64)
}

fn <T> same(x: T) requires typeof T   == (i32?)? {
}
