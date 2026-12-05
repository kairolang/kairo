// Imports a and re-exports it; declares privates under a's private names.

pub import self::a
import self::a::*

priv eval K = 5
priv eval W = 7

pub fn bval() -> i32 {
    return a::val() + val() + K + ak() + W
}
