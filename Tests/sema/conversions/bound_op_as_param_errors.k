// A cast in a generic body is judged against the bounds of its source. A
// bound that declares `op as` returning the target, through its own
// arguments (`T impl To<U>`), grants it; one that returns another
// parameter, or no bound at all, is the bound error. One diagnostic per
// `bad_*`, none per `ok_*`.

interface <U> To {
    fn op as(self) -> U
}

fn <T impl To<U>, U> ok_plain(x: T) -> U {
    return x as U
}

fn <T impl To<U>, U> ok_nullable_target(x: T) -> U? {
    return x as U?
}

fn <T impl To<U>, U> ok_lifted(x: T?) -> U? {
    return x as U?
}

fn <T impl To<i64>> ok_concrete(x: T) -> i64 {
    return x as i64
}

fn <T impl To<V>, U, V> bad_other_parameter(x: T) -> U {
    return x as U
}

fn <T impl To<V>, U, V> bad_other_parameter_lifted(x: T?) -> U? {
    return x as U?
}

fn <T impl To<i64>, U> bad_concrete_argument(x: T) -> U {
    return x as U
}

fn <T, U> bad_unbounded(x: T) -> U {
    return x as U
}

fn <T, U> bad_unbounded_lifted(x: T?) -> U? {
    return x as U?
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: {{.*}}:28:12: error [R025E]: 'as U' on 'T' needs a bound that declares 'op as' returning 'U'
// DIAG: {{.*}}:32:12: error [R025E]: 'as U?' on 'T' needs a bound that declares 'op as' returning 'U'
// DIAG: {{.*}}:36:12: error [R025E]: 'as U' on 'T' needs a bound that declares 'op as' returning 'U'
// DIAG: {{.*}}:40:12: error [R051E]: 'as U' on 'T' needs a bound that declares 'op as' returning 'U'
// DIAG: {{.*}}:44:12: error [R051E]: 'as U?' on 'T' needs a bound that declares 'op as' returning 'U'
// DIAG: {{.*}}:43:5: note [R051N]: 'T' is declared with no bound
// DIAG-NOT: {{: (error|warning) \[}}
