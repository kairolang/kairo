// zst/partial_spec_header/store.k -- imported by app.k: a primary and a
// partial specialization, each with a field typed by a parameter.
pub struct Marker { }
pub class <T, U> Store {
    pub var a: T
    pub var n: i32
    pub fn Store(self, a: T, n: i32) { self.a = a; self.n = n }
    pub fn tag(const self) -> i32 = self.n
}
pub class <U> Store<i32, U> {
    pub var u: U
    pub var k: i64
    pub fn Store(self, u: U, k: i64) { self.u = u; self.k = k }
    pub fn tag(const self) -> i32 = self.k as i32
}
