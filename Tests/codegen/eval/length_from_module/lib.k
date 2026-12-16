// Imported by use.k.
pub class C {
    pub eval STEP: usize = 1
    fn C(self) { }
}

class <T> Cell {
    pub var v: T
    eval fn Cell(self, v: T) {
        self.v = v
    }
}

eval fn add(x: usize, y: usize = 1) -> usize {
    return x + y
}

pub eval fn field(x: usize) -> usize {
    return x + C::STEP
}

pub eval fn dflt(x: usize) -> usize {
    return add(x)
}

pub eval fn inst(x: usize) -> usize {
    var w = Cell<usize>(x)
    return w.v
}

pub fn a(const p: [i32; field(2)]) -> i32 {
    return p[2]
}

pub fn b(const p: [i32; dflt(2)]) -> i32 {
    return p[2]
}

pub fn c(const p: [i32; inst(3)]) -> i32 {
    return p[2]
}
