// The module main.k imports: every function it declares, the lifecycle
// code of its records included, is built with its line's features.

@set_file_target("avx2")

pub class Res {
    pub var n: i32 = 0

    pub fn Res(self, v: i32) { self.n = v }

    @move fn Res(self, other: Self) = default

    fn op finally(self) { self.n = 0 }
}

pub class Dup {
    pub var n: i32 = 0

    pub fn Dup(self, v: i32) { self.n = v }

    @copy fn Dup(self, const other: Self) { self.n = other.n }
}

pub struct Plain {
    pub var x: i32
}

pub fn keep(r: Res) -> i32 { return r.n }
