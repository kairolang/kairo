// A module whose header has the destructive-move trait and no zero-sized
// helper (emit_headers_dm_zst.k).

pub class A {
    pub var v: i32
    pub fn A(self, v: i32) { self.v = v }
    @move pub fn A(self, other: Self) { self.v = other.v; other.v = 0 }
    pub fn op finally(self) { }
}

pub fn take_a(a: A) -> i32 { return a.v }
