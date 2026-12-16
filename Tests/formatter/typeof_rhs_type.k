// RUN: %kfmt --check %s
//
// A typeof comparison whose right side is written as a type (`i32?`,
// `[i32]`, `(i32, bool)`) formats as written.

fn <T> f(v: T) -> i32 {
    eval if typeof T == i32? {
        return 1
    } else if typeof T != [i32] && typeof v == (i32, bool) {
        return 2
    }

    return 0
}
