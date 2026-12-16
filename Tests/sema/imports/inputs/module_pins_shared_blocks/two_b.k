module two

pub class T {
    pub var b: i32 = 2
}

pub fn same() -> i32 { return 2 }

pub module inner {
    pub class U {
        pub var b: i32 = 2
    }

    pub fn twice() -> i32 { return 2 }
}
