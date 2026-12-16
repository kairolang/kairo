module pack

pub module inner {
    pub fn f() -> i32 { return 1 }

    pub fn both(x: i32) -> i32 { return x }

    pub module deep {
        pub fn low() -> i32 { return 100 }
    }
}
