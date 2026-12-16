// Imported by main.k.
pub class Base { }
pub fn <T impl Base> wants(x: T) -> i32 { return 1 }

pub class Cell {
    pub var v: string
    pub fn Cell(self, v: string) { self.v = v }
    pub fn op == (const self, o: Self) -> bool { return self.v == o.v }
}
