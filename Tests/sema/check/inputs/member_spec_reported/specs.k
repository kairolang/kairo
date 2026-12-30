import lib::*

extend <T> G<T> {
    pub fn <> m<usize>(self) -> i32 { return 2 }
}

extend G<u8> {
    pub fn <U> m(self) -> i32 { return 3 }
}

extend G<u8> {
    pub fn <> m<u64>(self) -> i32 { return 4 }
}

extend G<u8> {
    pub fn <> m<usize>(self) -> i32 { return 5 }
}
