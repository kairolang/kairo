// RUN: %kfmt --stdout %s | diff -u %S/expected/fn_expr_body_paren.k -
// RUN: %kfmt --check %S/expected/fn_expr_body_paren.k
//
// An expression body whose first operand is parenthesized: the body's range
// starts inside those parens, and they are printed once, with the body.

extend char {
    priv static inline fn is_ascii(v: char) -> bool = (v as u32) < 0x80
}

fn lead(a: i32, b: i32) -> i32 = (a + b) * 2

fn nested(a: i32) -> i32 = ((a)) + 1

fn whole(a: i32) -> i32 = (a + 1)
