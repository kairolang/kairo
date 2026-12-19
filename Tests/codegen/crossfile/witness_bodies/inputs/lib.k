// The module main.k imports: an enum with payloads and a record with its
// own `==`, used in `x in c` here as well, so the witness members for them
// may be built by this TU and written by main's.

pub enum Shape {
    Circle { r: f64 },
    Square { s: i32 },
    Empty,
}

pub struct Point {
    pub var x: i32 = 0
    pub var y: i32 = 0

    fn op == (const self, const o: Point) -> bool = self.x == o.x // y is not compared
}

pub fn has_empty(const v: [Shape]) -> bool {
    return Shape::Empty in v
}

pub fn pair_in(const v: [(Shape, Point)], const p: (Shape, Point)) -> bool {
    return p in v
}
