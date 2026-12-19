// RUN: %kfmt --stdout %s | diff -u %S/expected/match_arm_nested.k -
// RUN: %kfmt --check %S/expected/match_arm_nested.k
//
// Rule 8.4: a match inside an arm aligns its own arms; the arm that holds
// it breaks.

fn n(a: i32, b: i32) {
    match a {
        case 1 {
            match b {
                case 1  { x() }
                case 22 { y() }
            }
        }
        case 2  { z() }
        default { w() }
    }
}
