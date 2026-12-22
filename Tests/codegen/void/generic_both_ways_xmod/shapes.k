pub struct <T> Span {
    pub var p: *T
    pub var n: usize
}

pub class <T> Pair {
    pub var v: T
    pub var p: *T
    pub fn Pair(self, v: T, p: *T) {
        self.v = v
        self.p = p
    }

    pub fn aim(self, q: *T) {
        self.p = q
    }
}

pub fn <T> count(const s: Span<T>, d: T) -> usize {
    var held: T = d
    return s.n
}

pub inline fn <T> first(const v: [*T], d: T) -> *T {
    var held: T = d
    return v[0]
}
