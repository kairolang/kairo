// The classes: every member below is defined in shape_impl.k.

pub class Shape {
    pub var w: i32
    pub var h: i32

    pub fn Shape(self, w: i32, h: i32)
    pub fn area(const self) -> i32
    pub fn grow(self, by: i32)
    pub fn tag(self) -> i32
    pub static fn square(side: i32) -> Shape
}

// an operator and a destructor, spelled apart from plain methods
pub class Tally {
    pub var hits: *i32

    pub fn Tally(self, hits: *i32)
    @copy fn Tally(self, const other: Self) = delete
    pub fn op + (const self, k: i32) -> i32
    pub fn op finally(self)
}

pub class Outer {
    pub class Inner {
        pub var v: i32

        pub fn Inner(self, v: i32)
        pub fn m(const self) -> i32
    }
}
