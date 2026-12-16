// Imported by use.k, which has another type at each of these names.
struct Two {
    pub var a: u8
    pub var b: u8
}

type Short = Two

pub eval SIZE:  usize = sizeof Two
pub eval ALIAS: usize = sizeof Short

pub class <T> Of {
    pub eval K: usize = sizeof Two + sizeof T
    pub static eval fn s() -> usize {
        return sizeof Short + sizeof T
    }
}
