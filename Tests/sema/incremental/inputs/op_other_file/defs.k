import lib::{
    C,
    E1,
    E2,
}

fn C::op +(self, o: i32) panic -> C {
    if o > 3 {
        panic E1 {}
    }

    self.v += o
    return self
}

fn C::op -(self) panic -> i32 {
    if self.v > 3 {
        panic E1 {}
    }

    return 0 - self.v
}

fn C::op [](self, i: i32) panic -> i32 {
    if i > 3 {
        panic E1 {}
    }

    return self.v + i
}

fn C::op *=(self, o: i32) panic {
    if o > 3 {
        panic E1 {}
    }

    self.v = self.v * o
}

fn C::op r++(self) panic -> C {
    if self.v > 3 {
        panic E1 {}
    }

    self.v = self.v + 1
    return self
}

fn C::op in(self, x: i32) panic -> bool {
    if x > 3 {
        panic E1 {}
    }

    return x == self.v
}

fn C::op as(self) panic -> i64 {
    if self.v > 3 {
        panic E1 {}
    }

    return self.v
}
