// The class: every member below is defined in shape_impl.k.

pub class Shape {
    pub var w: i32
    pub var h: i32

    pub fn Shape(self, w: i32, h: i32)
    pub fn area(const self) -> i32
    pub fn grow(self, by: i32)
    pub fn tag(self) -> i32
    pub static fn square(side: i32) -> Shape
}
