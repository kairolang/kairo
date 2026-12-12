// RUN: %kfmt --stdout %s | diff -u %S/expected/offsetof.k -
// RUN: %kfmt --check %S/expected/offsetof.k
//
// `offsetof` keeps its operand as written, as `sizeof` does, and the rest
// of the line is laid out around it: `=` aligned, operators spaced.

struct S { var a: u8; var b: u32 }

fn f(p: *S) -> usize {
    var x                  = offsetof S.b
    var longer             = offsetof(S.a)
    var q:     unsafe *u32 = offsetof   p->b
    return x + longer + offsetof S.a
}
