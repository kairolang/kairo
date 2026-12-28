// A record and an extension with a value predicate, for the test that uses
// them from another file (../ext_value_clause_errors.k).

pub struct <T> Far {
    pub var v: T
}

extend <T> Far<T> requires sizeof T > 100 {
    pub fn far(const self) -> i32 {
        return 1
    }
}
