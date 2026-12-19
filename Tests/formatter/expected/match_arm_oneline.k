// RUN: %kfmt --stdout %s | diff -u %S/expected/match_arm_oneline.k -
// RUN: %kfmt --check %S/expected/match_arm_oneline.k
//
// Rule 8.4 (decided 2026-12-19): an arm of a `match` statement written on
// one line with one statement stays on one line while it fits, and the `{` of
// the one-line arms of one match stand in one column, `default` included.

fn count(n: i32) {
    match n {
        case 1  { println("one") }
        case 22 { println("two") }
        default { println("many") }
    }
}

fn name(k: Kind) -> string {
    match k {
        case Kind::A          { return "a" }
        case Kind::Bee        { return "bee" }
        case Kind::C, Kind::D { return "cd" }
        default               { return "?" }
    }
}

fn mixed(k: i32) {
    match k {
        case 1  { a() }
        case 2 {
            b()
        }
        case 3  { c() }
        default { d() }
    }
}
