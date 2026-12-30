pub interface Calc {
    eval(maybe) fn op+(const self, const other: self) -> self
    eval(maybe) fn op==(const self, const other: self) -> bool
    eval(maybe) fn twice(const self) -> self
    eval(maybe) static fn unit() -> i32
    eval(maybe) fn <U> pick(const self, a: U, b: U) -> U
}

pub interface Native {
    eval(maybe) fn op+(const self, const other: self) -> self
    eval(maybe) fn op/(const self, const other: self) -> self
    eval(maybe) fn op%(const self, const other: self) -> self
    eval(maybe) fn op<(const self, const other: self) -> bool
}

pub interface Named {
    eval(maybe) fn weight(const self) -> i32
}

pub interface Loud {
    fn noise(const self) -> i32
}

pub class Own {
    pub var n: i32
    pub eval(maybe) fn Own(self, n: i32) {
        self.n = n
    }

    pub eval(maybe) fn weight(const self) -> i32 = self.n
    pub eval(maybe) fn noise(const self) -> i32 = self.n
}

pub struct Ext {
    pub var n: i32
}

extend Ext impl Named {
    pub eval(maybe) fn weight(const self) -> i32 = self.n * 10
}

extend i32 impl Named {
    pub eval(maybe) fn weight(const self) -> i32 = self + 1
}

pub struct <T> Box {
    pub var v: T
}

extend <T> Box<T> impl Named {
    pub eval(maybe) fn weight(const self) -> i32 = 5
}

pub struct <T> Crate {
    pub var v: T
}

extend <T> Crate<T> {
    pub eval(maybe) fn weight(const self) -> i32 = 6
}

pub struct <T impl Named> Holder {
    pub var v: T
}

pub struct <T impl Native> Pair {
    pub var v: T
}

/// The bound of each field type makes a specialization of its witness
pub struct Uses {
    pub var crate: Holder<Crate<i32>>
    pub var small: Pair<i32>
    pub var wide:  Pair<i128>
}

pub eval(maybe) fn <T impl Calc> all(a: T, b: T) -> T {
    if a == b {
        return a.twice()
    }

    return a.pick(a + b, a)
}

pub eval(maybe) fn <T impl Calc> unit() -> i32 = T::unit()

pub eval(maybe) fn <T impl Native> top(a: T, b: T) -> T {
    if a < b {
        return a + b
    }

    return a / b + a % b
}

pub eval(maybe) fn <T impl Named> weigh(const a: T) -> i32 = a.weight()
pub fn <T impl Loud> hear(const a: T) -> i32 = a.noise()

pub fn keep() -> i32 {
    return weigh(Own(1)) + weigh(Ext { n: 1 }) + weigh(3) + weigh(
        Box<i32> { v: 1 },
    ) + weigh(Crate<i32> { v: 1 }) + hear(Own(1)) + top(1, 2)
}
