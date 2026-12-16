module two

pub class T {
    pub var a: i32 = 1
}

pub fn same() -> i32 { return 1 }

pub module inner {
    pub class U {
        pub var a: i32 = 1
    }

    pub fn twice() -> i32 { return 1 }
}
