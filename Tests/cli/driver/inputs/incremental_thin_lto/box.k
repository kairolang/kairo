pub fn next(by: i32) -> i32 {
    static total: i32 = by
    total += by
    return total
}
