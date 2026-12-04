// R051E on a parameter with no bound: its note says where a bound seems
// to be and is not. A `T impl I` on one side of `||` or under `!` in the
// `requires` clause grants the body nothing (only a conjunct does), and
// neither does an `eval if` that tests the parameter: each branch is
// checked against the bounds declared for it. With neither, the note is
// at the parameter. The member lookup form of the error is
// requires_or_bound_member_note.k.

fn <...T> print(...args: T) requires T impl ToString || __builtin_is_same<T, string>() {
    for arg in args {
        var s = arg as string
    }
}

fn <T> negated(x: T) requires !(T impl ToString) {
    var s = x as string
}

fn <T> plain(x: T) {
    var s = x as string
}

fn <T> branch(x: T) {
    eval if T impl ToString {
        var s = x as string
    }
}

fn <T> both(x: T) requires T impl ToString || __builtin_is_same<T, string>() {
    eval if __builtin_is_same<T, string>() {
        var n = 1
    } else {
        var s = x as string
    }
}

// A conjunct is a bound: nothing to report.
fn <T> conjunct(x: T) requires T impl ToString && __builtin_is_same<T, T>() {
    var s = x as string
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ALL --implicit-check-not="error ["
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DISJ
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PLAIN
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=EVAL
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// ALL-DAG: {{.*}}requires_or_bound_note.k:11:17: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// ALL-DAG: {{.*}}requires_or_bound_note.k:16:13: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// ALL-DAG: {{.*}}requires_or_bound_note.k:20:13: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// ALL-DAG: {{.*}}requires_or_bound_note.k:25:17: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// ALL-DAG: {{.*}}requires_or_bound_note.k:33:17: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// DISJ: {{.*}}requires_or_bound_note.k:11:17: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// DISJ-NEXT: {{.*}}requires_or_bound_note.k:9:38: note [R051N]: this bound of 'T' is one side of '||', so the body cannot rely on it; only a conjunct of the 'requires' clause bounds 'T'
// NEG: {{.*}}requires_or_bound_note.k:16:13: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// NEG-NEXT: {{.*}}requires_or_bound_note.k:15:33: note [R051N]: this bound of 'T' is under '!', so the body cannot rely on it; only a conjunct of the 'requires' clause bounds 'T'
// PLAIN: {{.*}}requires_or_bound_note.k:20:13: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// PLAIN-NEXT: {{.*}}requires_or_bound_note.k:19:5: note [R051N]: 'T' is declared with no bound
// EVAL: {{.*}}requires_or_bound_note.k:25:17: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// EVAL-NEXT: {{.*}}requires_or_bound_note.k:24:13: note [R051N]: a branch of an 'eval if' on 'T' does not give 'T' a bound; the body is checked against the bounds declared for 'T'
// BOTH: {{.*}}requires_or_bound_note.k:33:17: error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
// BOTH-NEXT: {{.*}}requires_or_bound_note.k:30:13: note [R051N]: a branch of an 'eval if' on 'T' does not give 'T' a bound; the body is checked against the bounds declared for 'T'
// BOTH-NEXT: {{.*}}requires_or_bound_note.k:29:28: note [R051N]: this bound of 'T' is one side of '||', so the body cannot rely on it; only a conjunct of the 'requires' clause bounds 'T'
