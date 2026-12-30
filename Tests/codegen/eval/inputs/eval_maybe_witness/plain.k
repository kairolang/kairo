pub struct Bad {
    pub var code: i32
}

pub struct Worse {
    pub var code: i32
}

pub interface Named {
    eval(maybe) fn weight(const self) -> i32
    eval(maybe) static fn unit() -> i32
}

pub interface Risky {
    eval(maybe) fn cost(const self) panic(Bad, Worse) -> i32
}

pub interface Joined {
    eval(maybe) fn op+(const self, const other: self) panic(Bad) -> self
}

/// Neither method is constexpr, and neither reads anything before it calls
pub struct Plain {
    pub var n: i32
}

extend Plain impl Named {
    pub fn weight(const self) -> i32 = 3
    pub static fn unit() -> i32 = 4
}

/// Does not panic, where the requirement may
pub struct Calm {
    pub var n: i32
}

extend Calm {
    pub eval(maybe) fn cost(const self) -> i32 = self.n
}

/// Panics with fewer types than the requirement
pub class Few {
    pub var n: i32
    pub eval(maybe) fn Few(self) {
        self.n = 3
    }

    pub eval(maybe) fn cost(const self) panic(Bad) -> i32 = self.n
}

pub struct <T impl Risky> Priced {
    pub var v: T
}

pub struct <T impl Joined> Sum {
    pub var v: T
}

pub struct Uses {
    pub var calm: Priced<Calm>
    pub var few:  Priced<Few>
    pub var sum:  Sum<i32>
}

pub eval(maybe) fn <T impl Named> weigh(const a: T) -> i32 = a.weight() + T::unit()
pub fn total() -> i32 = weigh(Plain { n: 1 })
