// RUN: %kfmt --no-align --stdout %s | diff -u %S/expected/match_arm_no_align.k -
// RUN: %kfmt --no-align --check %S/expected/match_arm_no_align.k
//
// Rule 2.2 with 8.4: under --no-align the one-line arms stay on one line and
// nothing is padded or broken for its distance.

fn f(n: i32) {
    match n {
        case 1 { println("one") }
        case 22 {   println("two")   }
        case SomeVeryLongNamespace::Variant { println("long") }
        default { println("many") }
    }
}
