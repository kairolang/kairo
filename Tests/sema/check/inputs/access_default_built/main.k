import lib::{
    Once,
    Shelf,
    own,
}

var shared: Once

class Field {
    pub var o: Once
    pub fn Field(self) { }
}

class Based derives Once {
    pub fn Based(self) { }
}

class Plain derives Once { }

class Held {
    pub static one: Once
}

struct Part {
    pub var o: Once
    pub var n: i32
}

class Case {
    pub var s: Shelf
    pub fn Case(self) { }
}

fn main() -> i32 {
    var o: Once
    var two: [Once; 2]
    var p: Part
    var q  = Part { n: 1 }
    var a: Part = { .n: 1 }
    var r  = Part()
    var s  = Plain()
    return own()
}
