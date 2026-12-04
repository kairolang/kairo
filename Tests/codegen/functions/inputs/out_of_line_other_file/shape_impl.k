// Shape's members, defined out of line in a file of their own.

import shape::*
import scale::*

fn Shape::Shape(self, w: i32, h: i32) {
    self.w = w
    self.h = h
}

fn Shape::area(const self) -> i32 {
    var a = self.w * self.h
    return a
}

fn Shape::grow(self, by: i32) {
    self.w = scaled(self.w, by)
}

// names no member: Shape is still complete where this is defined
fn Shape::tag(self) -> i32 {
    return 7
}

static fn Shape::square(side: i32) -> Shape {
    return Shape(side, side)
}

fn Tally::Tally(self, hits: *i32) {
    self.hits = hits
}

fn Tally::op + (const self, k: i32) -> i32 {
    return scaled(k, 2)
}

fn Tally::op finally(self) {
    *self.hits = scaled(*self.hits, 3)
}

fn Outer::Inner::Inner(self, v: i32) {
    self.v = v
}

fn Outer::Inner::m(const self) -> i32 {
    return scaled(self.v, 2)
}
