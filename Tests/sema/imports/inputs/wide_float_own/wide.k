// A module whose own class is named F256, as the builtin one is.
pub class F256 {
    pub var v: i32 = 0

    pub static fn seven() -> F256 {
        var f = F256()
        f.v = 7
        return f
    }
}
