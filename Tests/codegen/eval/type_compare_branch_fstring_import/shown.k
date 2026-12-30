pub fn <T> shown(const v: T) -> string {
    eval if T == i32 {
        return "int"
    } else {
        return f"{unwrap!(v)}"
    }
}
