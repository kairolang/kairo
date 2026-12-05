pub module inner {
    pub fn val() -> i32 { return 4 }
    pub eval BK = 3
    priv fn hidden() -> i32 { return 1 }
}

pub module inner {
    pub fn val2() -> i32 { return 20 }
}

pub fn outer() -> i32 { return 100 }
