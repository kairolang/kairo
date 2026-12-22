// Names 'f_' itself, so the name is one this file knows.
import self::own::{
    Fin,
    peek,
}

fn main() -> i32 {
    var f_ = 0
    var f  = Fin()
    return peek(&f) + f_ - 3
}
