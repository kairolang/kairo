ffi "c++" import "buf.hh"

pub struct Bad {
    pub var why: string
}

pub struct <A> Two {
    pub var a: A
    pub var b: A
}

/// No constructor is eval
pub class Log {
    pub var n: i32
    pub fn Log(self, n: i32) {
        self.n = n
    }
}

/// A Log a destructor ends
pub class Ended {
    pub var n: i32
    pub fn Ended(self, n: i32) {
        self.n = n
    }

    @copy pub fn Ended(self, const other: Self) = default
    fn op finally (self) { }
}

/// No type conforms: only the primary is written
pub interface Bare {
    eval(maybe) fn text(const self) -> string?
    eval(maybe) fn name(const self) -> string
    eval(maybe) fn log(const self) -> Log
    eval(maybe) fn ended(const self) -> Ended
    eval(maybe) fn eat(const self, a: Log) -> i32
    eval(maybe) fn cost(const self) panic(Bad) -> i32
    eval(maybe) fn run(const self) panic(Bad)
    eval(maybe) fn items(const self) -> yield i32
    eval(maybe) static fn make() -> Log
    eval(maybe) fn <U> tag(const self, a: U, b: Log) -> Log
}

pub interface Logged {
    eval(maybe) fn log(const self) -> Log
    eval(maybe) fn eat(const self, a: Log) -> i32
    eval(maybe) static fn make(n: i32) -> Log
    eval(maybe) fn <U> tag(const self, a: U, b: Log) -> Log
    eval(maybe) fn <U> back(const self, n: i32, p: Two<U>) -> i32
}

pub interface Joined {
    eval(maybe) fn op+(const self, const other: self) panic(Bad) -> self
}

pub interface Risky {
    eval(maybe) fn cost(const self) panic(Bad) -> i32
}

pub interface Items {
    eval(maybe) fn items(const self) -> yield i32
}

pub interface Len {
    eval(maybe) fn len(const self) -> i32
}

pub interface Dup {
    eval(maybe) fn dup(const self) -> self
}

pub interface Weighed {
    eval(maybe) fn plus(const self, a: self) -> self
    eval(maybe) fn count(const self) -> i32
}

pub struct Unit {
    pub var n: i32
}

extend Unit impl Logged {
    pub fn log(const self) -> Log = Log(self.n)
    pub fn eat(const self, a: Log) -> i32 = a.n + self.n
    pub static fn make(n: i32) -> Log = Log(n)
    pub fn <U> tag(const self, a: U, b: Log) -> Log = b
    pub eval(maybe) fn <U> back(const self, n: i32, p: Two<U>) -> i32 = n + self.n
}

/// Does not panic, where the requirement may
extend Unit {
    pub eval(maybe) fn cost(const self) -> i32 = self.n
    pub fn items(const self) -> yield i32 {
        yield self.n
    }
}

/// Literal: a result and a parameter by value of its own type are constant
pub class Mass {
    pub var n: i32
    pub eval(maybe) fn Mass(self) {
        self.n = 0
    }

    pub eval(maybe) fn Mass(self, n: i32) {
        self.n = n
    }

    pub eval(maybe) fn plus(const self, a: Mass) -> Mass = Mass(self.n + a.n)
    pub eval(maybe) fn count(const self) -> i32 = self.n
}

pub struct <T impl Logged> HoldLogged {
    pub var v: T
}

pub struct <T impl Joined> HoldJoined {
    pub var v: T
}

pub struct <T impl Risky> HoldRisky {
    pub var v: T
}

pub struct <T impl Items> HoldItems {
    pub var v: T
}

pub struct <T impl Len> HoldLen {
    pub var v: T
}

pub struct <T impl Dup> HoldDup {
    pub var v: T
}

pub struct <T impl Weighed> HoldWeighed {
    pub var v: T
}

/// The bound of each field type makes a specialization of its witness
pub struct Uses {
    pub var logged:  HoldLogged<Unit>
    pub var joined:  HoldJoined<i32>
    pub var risky:   HoldRisky<Unit>
    pub var items:   HoldItems<Unit>
    pub var len:     HoldLen<Buf<i32>>
    pub var dup:     HoldDup<Buf<i32>>
    pub var weighed: HoldWeighed<Mass>
}

pub fn <T impl Logged> logs(const a: T) -> i32 {
    var make: fn(i32) -> Log = T::make
    return a.log().n + a.eat(Log(2)) + make(3).n + a.tag(1, Log(4)).n
}

pub fn <T impl Len> length(const a: T) -> i32 = a.len()
pub eval(maybe) fn <T impl Weighed> twice(const a: T) -> i32 = a.plus(a).count()

/// 0 when every member gives its value
pub fn check() -> i32 {
    return logs(Unit { n: 1 }) + length(Buf<i32>()) - 16 + twice(Mass(1))
}
