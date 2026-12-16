// Imported by crash_import.k: a crash two files away.
import self::ops

@no_inline pub fn div_twice(a: i32, b: i32) -> i32 {
    return ops::div(ops::div(a, b), b)
}
