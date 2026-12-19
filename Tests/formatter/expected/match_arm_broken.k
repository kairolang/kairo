// RUN: %kfmt --stdout %s | diff -u %S/expected/match_arm_broken.k -
// RUN: %kfmt --check %S/expected/match_arm_broken.k
//
// Rule 8.4: an arm with two statements, a comment, or a body that does not
// fit with its padding breaks, as does an arm written on several lines.

fn g(k: i32) {
    match k {
        case 1  { one() }
        case 2 {
            two()
            three()
        } case 3 {
            four()
        } case 4 {
            five() /* note */
        }
        case 5  { six() } // trailing
        case 6 {
            println("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx")
        }
        case 7  { seven() }
        default { other() }
    }
}
