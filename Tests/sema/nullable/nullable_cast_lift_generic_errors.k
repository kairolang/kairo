// A cast to a nullable from a `T?` in a generic body is judged as `T as U?`,
// as it is for a concrete `T`: a conversion the value's bounds or its record
// lack is an error there, and one they have lifts. A `T` with no bound that
// declares the `op as` is the bound error; a record with none is SC027E.
// One diagnostic per `bad_*`, none per `ok_*`.

interface ToI64 {
    fn op as(self) -> i64
}

interface ToStr {
    fn op as(self) -> string
}

class <T> Plain {
    var v: T
}

class <T> Wrap {
    var v: T
    fn op as(self) -> i64 {
        return 7
    }
}

fn <T> bad_unbounded(x: T?) -> i64? {
    return x as i64?
}

fn <T impl ToStr> bad_other_bound(x: T?) -> i64? {
    return x as i64?
}

fn <T> bad_record_no_conversion(x: Plain<T>?) -> i64? {
    return x as i64?
}

fn <T impl ToI64> ok_bound(x: T?) -> i64? {
    return x as i64?
}

fn <T> ok_record(x: Wrap<T>?) -> i64? {
    return x as i64?
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: {{.*}}:27:12: error [R051E]: 'as i64?' on 'T' needs a bound that declares 'op as' returning 'i64'
// DIAG: {{.*}}:31:12: error [R025E]: 'as i64?' on 'T' needs a bound that declares 'op as' returning 'i64'
// DIAG: {{.*}}:35:12: error [SC027E]: no conversion from 'Plain<T>?' to 'i64?'
// DIAG-NOT: {{error|warning}}
