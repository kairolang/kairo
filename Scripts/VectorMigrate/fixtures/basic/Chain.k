ffi "c++" import "vector"

/// The even numbers below `n`.
pub fn evens(n: u32) -> cxx::std::vector<u32> {
    var out = cxx::std::vector<u32>()
    for var i: u32 = 0; i < n; i += 2 {
        out.push_back(i)
    }

    return out
}

pub fn total(const xs: cxx::std::vector<u32>) -> u32 {
    var sum: u32 = 0
    for x in xs {
        sum += x
    }

    return sum
}

pub fn append(@inout xs: cxx::std::vector<u32>, x: u32) {
    xs.push_back(x)
}

/// Doubles the first element through a pointer.
pub fn double_first(xs: unsafe *cxx::std::vector<u32>) {
    if xs == &null || xs->empty() {
        return
    }

    (*xs)[0] = xs->at(0) * 2
}
