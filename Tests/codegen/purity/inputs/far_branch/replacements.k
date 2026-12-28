import self::generic::*

eval if true {
    pub fn <> at_file<i64>(x: i32) -> i32 {
        tick()
        return x
    }

    extend Box<u8> {
        pub fn extended(const self) -> i32 {
            tick()
            return 2
        }
    }
}

eval if false {
    pub fn unused() { }
} else eval if false {
    pub fn unused() { }
} else {
    pub fn <> in_else<i64>(x: i32) -> i32 {
        tick()
        return x
    }
}

extend Box<u8> {
    eval if true {
        pub fn in_extension(const self) -> i32 {
            tick()
            return 2
        }
    }
}
