import self::two::*

pub macro ON! { 1 }

eval if defined!(ON) {
    pub macro PICK! { 7 }
} else {
    pub macro PICK! { 1 }
}

pub fn one_val() -> i32 {
    return PICK! + TWO!
}
