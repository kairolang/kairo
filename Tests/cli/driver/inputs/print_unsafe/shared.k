pub fn shared(p: *i32) -> i32 {
    var unsafe *q = unsafe &*p
    return unsafe (*q)
}
