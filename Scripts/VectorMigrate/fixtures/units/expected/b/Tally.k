ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import a::Store::*

pub class Marks {
    pub var seen: [u32]

    pub fn Marks(self) = default

    pub fn mark(self, x: u32) {
        self.seen.push(x)
    }

    pub fn count(self) -> usize {
        return self.seen.size()
    }
}

pub fn fill(s: *Shared) {
    s->all.push(7)
}

pub fn sum_twice(x: u32) -> u32 {
    var pair = llvm::SmallVector<u32, 2>()
    pair.push_back(x)
    pair.push_back(x)
    return total(Slice<const u32>(pair.data(), pair.size()))
}
