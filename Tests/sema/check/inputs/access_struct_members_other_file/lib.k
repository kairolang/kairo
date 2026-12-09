pub struct P {
    var x: i32
    var y: i32 = 2
    fn op +(self, o: Self) -> Self { return P { x: self.x + o.x, y: self.y + o.y } }
}

pub struct Q {
    var n: i32
    fn Q(self, n: i32) { self.n = n }
}

pub struct Kept {
    var open: i32
    priv var shut: i32
}
