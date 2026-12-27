pub eval(maybe) fn <T> either(a: T, b: T, first: bool) -> T {
    if first {
        return a
    }

    return b
}

pub eval fn <T> second(a: T, b: T) -> T = b
pub fn <T> plain(a: T, b: T) -> T = b

pub class Kit {
    pub var n: i32 = 0
    pub eval(maybe) fn Kit(self) = default
    pub eval(maybe) fn <T> pass(const self, a: T) -> T = a
    pub static eval(maybe) fn <T> make(a: T) -> T = a
}
