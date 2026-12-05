// rule: a generic function with a type pack, declared with an unnamed pack
// parameter and then defined with a named one, is one function, so a call
// is not ambiguous. The same for a pack beside an ordinary parameter and a
// pack method of a generic class defined out of line.
// EXPECT-CLEAN

fn <...T> many(...T) -> i32
fn <...A> many(...xs: A) -> i32 {
    return 0
}

fn <T, ...U> head(T, ...U) -> i32
fn <A, ...B> head(x: A, ...rest: B) -> i32 {
    return 1
}

class <T> Box {
    fn <...U> count(self, ...U) -> i32
}

fn <T, ...U> Box<T>::count(self, ...xs: U) -> i32 {
    return 2
}

fn use_all(b: *Box<i32>) -> i32 {
    return many(1, 2.5) + head(1, true) + b->count(1, 2)
}

// --- lit wiring -----------------------------------------------------------
// Kept at the BOTTOM on purpose: the EXPECT-ERROR annotation above names an
// absolute LINE NUMBER in the code, so anything inserted above the code
// silently invalidates it.
//
// PARITY CASE. The .cpp beside this file is the ORACLE: the assertion is that
// kairo and clang reach the same verdict (both accept, or both reject).
// Message text is deliberately NOT compared -- see Tests/parity_check.py.
// On failure clang is right by definition, unless the difference is a
// deliberate Kairo rule -- in which case the case belongs in kairo-only/.
//
// RUN: %parity %s
// REQUIRES: clang
