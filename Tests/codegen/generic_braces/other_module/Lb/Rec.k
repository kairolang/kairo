pub struct <T> F {
    var a: u32 = 0
    var b: u32 = 0
    fn F(self, n: i32) {
        self.a = 9
        self.b = 9
    }
}

pub fn <T> build(p: T) -> F<T> {
    return F<T> { a: 1, b: 2 }
}

struct <T> F<*T> {
    var b: u32 = 0
    var a: u32 = 0
    fn F(self, n: i32) {
        self.a = 9
        self.b = 9
    }
}
