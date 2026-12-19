// Only `maybe` goes inside `eval( )` before a function: another word is S121E
// with a fix-it, and the function still parses as `eval(maybe)` so nothing
// after it cascades. A function that is not `eval(maybe)` is not affected.

eval(mabye) fn first_word() -> i32 {
    return 1
}
// ERR:      eval_maybe_word_errors.k:[[#@LINE-3]]:6: error [S121E]: 'eval(...)' before a function takes 'maybe', not 'mabye'
// ERR-NEXT: fix-it:"{{.*}}eval_maybe_word_errors.k":{[[#@LINE-4]]:6-[[#@LINE-4]]:11}:"maybe"

class Holder {
    pub eval(never) fn member_word(self) -> i32 {
        return 2
    }
    // ERR:      eval_maybe_word_errors.k:[[#@LINE-3]]:14: error [S121E]: 'eval(...)' before a function takes 'maybe', not 'never'
    // ERR-NEXT: fix-it:"{{.*}}eval_maybe_word_errors.k":{[[#@LINE-4]]:14-[[#@LINE-4]]:19}:"maybe"
}

eval fn plain_eval() -> i32 {
    return 3
}

eval(maybe) fn right_word() -> i32 {
    return 4
}

fn main() -> i32 {
    return first_word() + plain_eval() + right_word()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ERR --implicit-check-not="error [" --implicit-check-not="warning ["
