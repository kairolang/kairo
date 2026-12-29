import lib::{
    Once,
    Shelf,
    own,
}

class Field {
    pub var o: Once = Once(1)
    pub fn Field(self) { }
}

class Slot {
    pub var   o: Once
    pub const c: i32
    pub fn Slot(self) {
        self.o = Once(2)
        self.c = 4
    }
}

class Based derives Once {
    pub fn Based(self) { Once::Once(self, 8) }
}

struct Part {
    pub var o: Once
    pub var n: i32
}

class Book derives Shelf {
    pub fn Book(self) { }
}

fn main() -> i32 {
    var p = Part { o: Once(16), n: 32 }
    var s = Slot()
    if own() != 30 {
        return 1
    }

    return Field().o.v + s.o.v + s.c + Based().v + p.o.v + p.n + Book().n
}
