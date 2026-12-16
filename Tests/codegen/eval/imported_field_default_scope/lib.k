// Field defaults that measure a type only this file names.
struct Two {
    pub var a: u8
    pub var b: u8
}

pub struct One {
    pub var v: usize = sizeof Two
}

pub struct List {
    pub var v: [usize; 2] = [sizeof Two, alignof Two]
}

pub struct Written {
    pub var s: One = One { }
}

pub struct Unwritten {
    pub var s: One
}

pub struct <T> Of {
    pub var v: usize = sizeof Two + sizeof T
}
