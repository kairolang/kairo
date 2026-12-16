// wide.k: a third instance's static, in a file that does not declare Box.

import self::boxes::Box

extend Box<i16> {
    pub static fn make(x: i16) -> i32 {
        return 400 + (x as i32)
    }
}
