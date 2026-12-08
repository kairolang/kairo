// Fails to type-check: a test that imports it only from an untaken branch
// passes only if the module is never checked.
pub fn bad() -> i32 {
    return "not an int"
}
