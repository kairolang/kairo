// A `requires` conjunct that is a disjunction of conformances
// (`T impl Loud || T impl Quiet`) binds a generic body's parameter as a
// single bound does: the caller's bounds must grant one of its operands.
// With none granted it is R051E for an unbounded parameter and R025E for
// one bounded by something else. A negation or a value predicate in the
// clause is left to each instance, as no bound can promise it.

interface Loud {
    fn loud(const self) -> i32
}

interface Quiet {
    fn quiet(const self) -> i32
}

interface Other {
    fn other(const self) -> i32
}

fn <T> either(x: T) -> i32 requires T impl Loud || T impl Quiet {
    return 0
}

fn <T> wide(x: T) -> i32 requires T impl Loud || sizeof T > 4 {
    return 0
}

class <T> Box requires (T impl Loud || T impl Quiet) {
    pub var n: i32 = 0
}

fn <U> fwd(u: U) -> i32 = either(u)
fn <U impl Other> fwd_other(u: U) -> i32 = either(u)
fn <U> build() -> i32 = Box<U>().n

// Granted: either operand, or a clause only an instance can decide.
fn <U impl Quiet> fwd_quiet(u: U) -> i32 = either(u)
fn <U impl Loud> build_loud() -> i32 = Box<U>().n
fn <U> fwd_wide(u: U) -> i32 = wide(u)

fn main() -> i32 {
    return 0
}

// A `derives` bound is taken on trust, as for a single bound.
class Base impl Loud {
    pub fn loud(const self) -> i32 = 1
}

fn <U derives Base> fwd_base(u: U) -> i32 = either(u)

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:32:27: error [R051E]: 'either' needs 'U' to meet this part of its 'requires' clause
// DIAG: {{.*}}:20:37: note [I900N]: required by this part of the clause
// DIAG: {{.*}}:32:5: note [R051N]: 'U' is declared with no bound
// DIAG: {{.*}}:33:44: error [R025E]: 'either' needs 'U' to meet this part of its 'requires' clause; none of the bounds of 'U' grants it
// DIAG: {{.*}}:34:25: error [R051E]: 'Box' needs 'U' to meet this part of its 'requires' clause
