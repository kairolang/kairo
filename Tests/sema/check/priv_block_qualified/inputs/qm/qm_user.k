// a file of the same module reaches through its prot block
import self::qm_src

pub fn reach() -> i32 { return qm_src::inside::q() + qm_src::inside::U().y }
