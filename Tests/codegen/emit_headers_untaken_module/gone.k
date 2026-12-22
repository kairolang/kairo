// The one declaration sits in an `eval if` branch no target takes.
eval if defined!(__NO_SUCH_TARGET__) {
    pub fn f() -> i32 {
        return 1
    }
}
