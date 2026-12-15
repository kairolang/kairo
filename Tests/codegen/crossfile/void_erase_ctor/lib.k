// A class whose constructor and virtual method take a `void` parameter,
// built, derived from and called in main.k.
pub class Shape {
    pub var v: i32

    pub fn Shape(self, a: void, v: i32, w: i32) {
        self.v = v * w
    }

    pub virtual fn area(const self, a: void, x: i32) -> i32 {
        return self.v + x
    }
}
