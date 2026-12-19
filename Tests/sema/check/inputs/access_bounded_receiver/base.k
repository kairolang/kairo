// Corpus for sema/check/access_bounded_receiver.k: the bound, in another file.
pub class Base {
    priv var secret: i32 = 3
    pub var open: i32 = 4
    priv fn hid(self) -> i32 { return 1 }
}
