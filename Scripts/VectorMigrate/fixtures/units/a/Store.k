ffi "c++" import "vector"

pub class Store {
    pub var ids: cxx::std::vector<u32>

    pub fn Store(self) = default

    pub fn add(self, x: u32) {
        self.ids.push_back(x)
    }

    pub fn count(self) -> usize {
        return self.ids.size()
    }
}

pub class Shared {
    pub var all: cxx::std::vector<u32>

    pub fn Shared(self) = default
}

pub fn total(const xs: cxx::std::vector<u32>) -> u32 {
    var sum: u32 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        sum += xs[i]
    }

    return sum
}
