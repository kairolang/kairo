// RUN: %kfmt --stdout %s | diff -u %S/expected/eval_if_macro_cond.k -
// RUN: %kfmt --check %S/expected/eval_if_macro_cond.k
//
// An `eval if` whose condition is a use of a macro the file does not define
// (a generator's `backend!(linux)`, replaced before the file is compiled) is
// an ordinary `eval if` to the formatter, at file scope, in a type body and
// in a function. At file scope the file is formatted, not refused as
// having syntax errors.

eval if backend!(linux) {
    import std::io
}

struct Addr {
    eval if backend!(windows) {
        priv var _len: u8 = 0
        priv var _sid: [u8; 68]
    } else {
        priv var _n: u32 = 0
    }
}

fn pick() -> i32 {
    eval if backend!(linux) {
        return 1;
    } else {
        return 2
    }
}
