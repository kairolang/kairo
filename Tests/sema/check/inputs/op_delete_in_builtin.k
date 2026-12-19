// A library file carrying the old destructor spelling, placed into a copy of the builtin tree.

pub class OldDtorProbe {
    var n: i32 = 0
    @move fn OldDtorProbe(self, other: Self) = default
    fn op delete(self) { self.n = 0 }
}
