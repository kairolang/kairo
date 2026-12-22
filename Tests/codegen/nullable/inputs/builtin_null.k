// A builtin file that writes `T?` and imports nothing: the suite adds it to
// a copy of the builtin tree (lit: %overlay_builtins).

pub fn builtin_opt(x: i32) -> i32? {
    if x == 0 {
        return null
    }

    return x
}

pub fn builtin_use(x: i32) -> i32 {
    var r:        i32? = builtin_opt(x)
    var fallback: i32  = builtin_opt(x) ?? 7
    if r? {
        return r + fallback
    }

    return fallback
}
