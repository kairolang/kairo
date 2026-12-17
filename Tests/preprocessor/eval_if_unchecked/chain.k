// @unchecked on the head of an `eval if` chain covers every arm: the dead
// arms' imports are skipped and the taken arm's are checked as usual.

@unchecked eval if !defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import good
} else if defined!(__KAIRO_TEST_NO_SUCH_MACRO___2) {
    import m::bad::second
} else {
    import std::io::no_such_name
}

fn main() -> i32 {
    return good::ok() - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error [" --allow-empty
