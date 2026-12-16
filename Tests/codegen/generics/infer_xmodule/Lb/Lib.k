pub fn <T> id(x: T) -> T = x
pub fn <T> sz(x: T) -> usize = sizeof T
pub class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
    pub fn sz(const self) -> usize = sizeof T
}
pub fn <T> unbox(const b: Box<T>) -> T = b.v
pub interface Named { fn name(const self) -> i32 }
pub fn <T impl Named> nm(const x: T) -> i32 = x.name()
pub fn <...T> count(...xs: T) -> i32 {
    var n = 0
    for x in xs { n += 1 }
    return n
}
