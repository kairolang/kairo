// The importer: its own build includes math.h, which declares `::sqrt`.
ffi "c" import "math.h" as cm
import self::sqrt

fn main() -> i32 { return sqrt::helper() + 2 }
