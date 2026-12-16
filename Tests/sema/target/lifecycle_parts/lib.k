// The module main.k imports, built with its line's features.

@set_file_target("avx2")

pub class Res {
    pub var n: i32 = 0

    pub fn Res(self) { }

    @move fn Res(self, other: Self) = default

    pub fn op finally(self) { self.n = 0 }
}

pub struct Holder {
    pub var r: Res = Res()
}

pub class <T> Own {
    pub var v: T

    @move fn Own(self, other: Self) = default

    pub fn op finally(self) { }
}

pub struct Plain {
    pub var x: i32
}
