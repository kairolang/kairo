// A loop over the arguments of a type pack is unrolled at compile time and is
// written `eval for`: SC514W on the plain form, with the fix-it. A list of
// values of one type is iterated at run time by a plain `for`, and an
// `eval for` over it is SC190E.

fn <...T> plain(...args: T) -> i32 {
    var n: i32 = 0
    for a in args {
        n += sizeof a as i32
    }

    return n
}

fn <...T> marked(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        n += sizeof a as i32
    }

    return n
}

eval fn <...T> count(...args: T) -> i32 {
    var n: i32 = 0
    for _ in (args) {
        n += 1
    }

    return n
}

@no_warn(SC514W)
fn <...T> silenced(...args: T) {
    for _ in args { }
}

fn one_type(...xs: i32) -> i32 {
    var n: i32 = 0
    for x in xs {
        n += x
    }

    eval for x in xs {
        n += x
    }

    return n
}

fn main() -> i32 {
    silenced(1)
    return plain(1, true) + marked(1, true) + count(1, true) + one_type(1, 2)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -W SC514 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %kairo --explain SC514W | %FileCheck %s --check-prefix=EXPLAIN
// CHECK:      pack_loop_needs_eval.k:8:5: warning [SC514W]: the arguments of 'args' have different types, so this loop is unrolled at compile time; write 'eval for'
// CHECK:      fix-it:{{.*}}:{8:5-8:5}:"eval "
// CHECK:      pack_loop_needs_eval.k:6:17: note [SC514N]: declared as a pack here
// CHECK:      pack_loop_needs_eval.k:26:5: warning [SC514W]:
// CHECK:      fix-it:{{.*}}:{26:5-26:5}:"eval "
// CHECK:      pack_loop_needs_eval.k:44:19: error [SC190E]: {{.*}} this is '[i32;]'
// EXPLAIN: loop over a type pack not marked 'eval'
