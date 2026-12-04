// Imports the class but not the file that defines its eval members.

import pt::*
import user::*

eval A: Pt  = Pt(3)
eval B: Pt  = Pt(4)
eval C: i32 = (A + B).x

fn main() -> i32 {
    return C + A.scaled() + Pt::sq(2) + zero() // 11 + 6 + 5
}
