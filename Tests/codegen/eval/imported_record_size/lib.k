// Imported by use.k: a record measured here and there is one number.
pub struct Pair {
    pub var a: u8
    pub var b: i64
    pub var c: u8
}

pub enum Mode { Off, On }

pub class <eval N: usize> Buf {
    pub fn Buf(self) { }
    pub fn size(const self) -> i32 {
        return N as i32
    }
}

pub fn make() -> Buf<sizeof Pair> {
    return Buf<16>()
}

pub fn <T> of(const v: T) -> Buf<sizeof T> {
    return Buf<sizeof T>()
}
