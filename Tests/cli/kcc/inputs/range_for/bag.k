// Records C++ ranges over: `Bag` iterates by address in both constnesses
// and has `c_ptr` / `size`, `Words` yields values through its const form
// only, and `Pair` has a `begin` of its own, which C++ reaches as `_begin`.

pub class Bag {
    priv var a: [i32; 3]

    pub fn Bag(self) { self.a = [1, 2, 3] }

    pub fn op in (self) -> yield *i32 {
        for *x in self.a { yield x }
    }

    pub fn op in (const self) -> yield *const i32 {
        for const *x in self.a { yield x }
    }

    pub fn c_ptr(const self) -> *const i32 { return &self.a[0] }
    pub fn size(const self) -> usize { return 3 }
}

pub class Words {
    pub fn op in (const self) -> yield i32 {
        yield 10
        yield 20
    }
}

pub class Pair {
    pub fn op in (self) -> yield i32 {
        yield 3
        yield 4
    }

    priv fn begin(self) -> i32 { return 100 }
    pub fn first(self) -> i32 { return self.begin() }
}
