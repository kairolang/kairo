pub class Once {
    pub var v: i32 = 3
    priv fn Once(self) { }
    pub fn Once(self, v: i32) { self.v = v }
}

pub class Shelf {
    pub var n: i32 = 5
    prot fn Shelf(self) { }
}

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

// each form of the refused program, in the file of the constructor
pub fn own() -> i32 {
    var o: Once
    var two: [Once; 2]
    var p: Part
    var q  = Part { n: 1 }
    var a: Part = { .n: 1 }
    return o.v + two[1].v + p.o.v + q.o.v + a.o.v + Part().o.v + Plain().v + Field().o.v + Based().v +
           Held::one.v
}
