// RUN: %kfmt --stdout %s | diff -u %S/expected/match_arm_value.k -
// RUN: %kfmt --check %S/expected/match_arm_value.k
//
// Rule 8.4: the `=>` of the value arms of one match stand in one column;
// an arm far from the median head is left unpadded.

fn h(k: i32) -> i32 {
    match k {
        case 1      => one()
        case 22     => two()
        case 333, 4 => three()
        default     => other()
    }

    return match k {
        case 1  => 10
        case 22 => 20
        case SomeVeryLongNamespace::SomeVeryLongKindNameForThis => 30
        default => 0
    }
}
