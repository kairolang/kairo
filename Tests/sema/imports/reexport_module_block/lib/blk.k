pub module Wrap {
    pub import self::bar::*

    pub module Inner {
        pub fn own() -> i32 {
            return 5
        }
    }
}
