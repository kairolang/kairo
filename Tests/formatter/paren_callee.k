// RUN: %kfmt --stdout %s | diff -u %S/expected/paren_callee.k -
// RUN: %kfmt --check %S/expected/paren_callee.k
//
// A call whose callee is a parenthesized expression: the callee keeps its
// parens once, and nothing is printed again before the argument list.

class Holder {
    var f: *fn (i32) -> bool

    fn test(self, x: i32) -> bool {
        return (*self.f)(x)
    }
}

fn call_through(f: *fn (i32) -> bool, x: i32) -> bool {
    if (*f)(x) {
        return true
    }

    (*f)(x)
    var z = ((*f))(x)
    return (*f)(x) == z
}
