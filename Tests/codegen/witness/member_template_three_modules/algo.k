// Imported by order.k and the tests: the interface and the algorithm bounded by
// it. This module names no conforming type.

pub interface <T> Less {
    fn lt(const self, a: *const T, b: *const T) -> bool
}

pub fn <T, C impl Less<T>> sort3(v: [T;], const c: C) {
    for var i: usize = 1; i < v.size(); ++i {
        for var j: usize = i; j > 0 && c.lt(&v[j], &v[j - 1]); --j {
            var t: T = v[j]
            v[j]     = v[j - 1]
            v[j - 1] = t
        }
    }
}
