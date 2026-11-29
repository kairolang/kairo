ffi "c++" import "vector"

import a::Store::*

pub class Marks {
    pub var seen: cxx::std::vector<u32>

    pub fn Marks(self) = default

    pub fn mark(self, x: u32) {
        self.seen.push_back(x)
    }

    pub fn count(self) -> usize {
        return self.seen.size()
    }
}

pub fn fill(s: *Shared) {
    s->all.push_back(7)
}

pub fn sum_twice(x: u32) -> u32 {
    var pair = cxx::std::vector<u32>()
    pair.push_back(x)
    pair.push_back(x)
    return total(pair)
}
