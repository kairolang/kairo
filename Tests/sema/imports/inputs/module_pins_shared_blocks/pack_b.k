module pack

pub module inner {
    pub fn g() -> i32 { return 20 }

    pub fn both(x: f64) -> i32 { return 7 }

    pub module deep {
        pub fn high() -> i32 { return 1000 }
    }
}

pub module only_b {
    pub fn h() -> i32 { return 5 }
}
