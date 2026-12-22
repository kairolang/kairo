// A module whose header has both, with a generic record that holds a type
// that may be zero-sized (emit_headers_dm_zst.k).

pub var drops: i32 = 0

pub class Z {
    pub fn Z(self) { }
    @move pub fn Z(self, other: Self) { }
    pub fn op finally(self) { drops += 1 }
}

pub class <T> Hold {
    pub var z: T
    pub var n: i32
    pub fn Hold(self, n: i32) { self.n = n }
}

pub fn <T> sink(x: T) -> i32 { return 1 }
