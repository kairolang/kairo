import self::protkos
import self::privkos

pub fn inside() -> i32 { return protkos::kos::f() + protkos::top() + privkos::sibling() }
