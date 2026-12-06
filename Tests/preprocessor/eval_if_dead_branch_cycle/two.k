import self::one::*

pub macro TWO! { 2 }

eval if !defined!(TWO) {
    pub macro EXTRA! { 100 }
} else {
    pub macro EXTRA! { 10 }
}

pub fn two_val() -> i32 {
    return PICK! + EXTRA!
}
