pub struct Point {
    pub var x: i32 = 0
}

pub fn make(x: i32) -> Point {
    var p = Point()
    p.x = x
    return p
}

pub fn twice(x: i32) -> i32 {
    return x * 2
}
