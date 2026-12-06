// Generators that may panic in one file, driven from another (app.k). This
// file lowers first: each generator's error type is formed here, and the
// importer declares the generator with it, so both files name one promise.

pub struct IOError { pub var code: i32 }
pub struct Closed {}

pub fn read(p: i32) panic(IOError) -> i32 {
    if p > 2 { panic IOError { code: p } }
    return p
}

// Declared set.
pub fn entries(n: i32) panic(IOError) -> yield i32 {
    for var i: i32 = 0; i < n; ++i { yield read(i) }
}

// Inferred, through the call: {IOError}.
pub fn doubled(n: i32) panic -> yield i32 {
    for x in entries(n) { yield x * 2 }
}

pub class Dir {
    pub var fd: i32
    pub fn Dir(self, fd: i32) { self.fd = fd }
    pub fn op in (self) panic(IOError, Closed) -> yield i32 {
        if self.fd < 0 { panic Closed {} }
        yield self.fd
        panic IOError { code: self.fd }
    }
}
