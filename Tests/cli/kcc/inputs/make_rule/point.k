ffi "c++" import "units.h"

pub struct Point {
    pub var x: i32
    pub var y: i32
}

pub fn scale() -> i32 {
    return units::scale()
}
