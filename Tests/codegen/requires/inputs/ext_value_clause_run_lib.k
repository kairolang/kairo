// A record with a member in each of two opposite blocks, used from another
// file (../ext_value_clause_run.k).

pub struct <T> Far {
    pub var v: T
}

extend <T> Far<T> requires sizeof T > 4 {
    pub fn reach(const self) -> string {
        return "far"
    }
}

extend <T> Far<T> requires sizeof T <= 4 {
    pub fn reach(const self) -> string {
        return "near"
    }
}
