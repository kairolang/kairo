// Generators that may panic in one file, held and stepped in another
// (app.k). The importer types a call of `entries` as the handle that
// carries its set, and `open` returns one it made here.

pub struct IOError { pub var code: i32 }

pub fn read(p: i32) panic(IOError) -> i32 {
    if p > 2 { panic IOError { code: p } }
    return p
}

pub fn entries(n: i32) panic(IOError) -> yield i32 {
    for var i: i32 = 0; i < n; ++i { yield read(i) }
}

pub fn open(n: i32) -> PanicYield<i32, IOError> {
    return entries(n)
}

pub fn drain(g: PanicYield<i32, IOError>) panic(IOError) -> i32 {
    var s: i32 = 0
    for x in g { s += x }
    return s
}
