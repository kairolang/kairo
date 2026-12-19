// RUN: %kfmt --stdout %s | diff -u %s -
// RUN: %kfmt --check %s
//
// Rule 8.4: kfmt output with one-line arms is a fixed point.

fn f(n: i32) {
    match n {
        case 1  { println("one") }
        case 22 { println("two") }
        default { println("many") }
    }
}
