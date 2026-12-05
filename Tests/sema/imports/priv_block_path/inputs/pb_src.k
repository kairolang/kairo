priv module cache {
    pub fn f() -> i32 { return 1 }

    pub module deep {
        pub fn g() -> i32 { return 2 }
    }
}

prot module guarded {
    pub fn p() -> i32 { return 5 }
}

pub module open {
    pub fn h() -> i32 { return 3 }
}

// the file's own use of its priv block
pub fn own() -> i32 { return cache::f() + cache::deep::g() }
