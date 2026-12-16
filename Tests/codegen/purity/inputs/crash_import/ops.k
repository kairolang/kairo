// Imported by crash_import.k: functions of their inputs that make no written
// promise, one that can crash and one that cannot.
@no_inline pub fn div(a: i32, b: i32) -> i32 {
    return a / b
}

@no_inline pub fn add(a: i32, b: i32) -> i32 {
    return a + b
}
