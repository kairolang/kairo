import std::io

pub class M {
    pub var v: i32

    pub fn M(self, v: i32) {
        self.v = v
    }

    @move pub fn M(self, other: Self) = default

    pub fn op finally(self) {
        io::print(f"~{self.v} ")
    }
}

@no_inline
pub fn take(m: M) -> i32 = m.v

@no_inline
pub fn on_one_path(m: M, call: bool) {
    if call {
        var f = take
        f(m)
    }
}

@no_inline
pub fn cast_on_one_path(m: M, call: bool) {
    if call {
        var f = take
        f(m as M)
    }
}
