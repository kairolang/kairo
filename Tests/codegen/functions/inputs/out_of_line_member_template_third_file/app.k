// Imports the class but not the file that defines its member template.

import meter::*
import user::*

fn main() -> i32 {
    var m = Meter { v: 4 }
    return m.conv<i32>(1) + m.conv<bool>(true) + zero() // 10 + 10
}
