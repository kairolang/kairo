// RUN: %kfmt --stdout %s | diff -u %S/expected/paren_nullable_type.k -
// RUN: %kfmt --check %S/expected/paren_nullable_type.k
//
// A parenthesized nullable type keeps both of its parens.

pub class <I: type> Peek {
    priv var peeked: (I::Item?)?
    priv var held:   (i32?)
}

fn first(a: (i32?)?) -> (i32?) {
    return &null
}
