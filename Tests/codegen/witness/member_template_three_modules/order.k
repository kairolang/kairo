// Imported by the tests: the comparator that meets algo's Less through a
// generic extension, reached from a free function and from a member template.

import algo::{
    Less,
    sort3,
}

pub class <T, K impl Ord> KeyLess {
    var key: fn(*const T) -> K
    pub fn KeyLess(self, key: fn(*const T) -> K) {
        self.key = key
    }
}

extend <T, K impl Ord> KeyLess<T, K> impl Less<T> {
    pub fn lt(const self, a: *const T, b: *const T) -> bool {
        var ka: K = self.key(a)
        var kb: K = self.key(b)
        return (ka <=> kb) == Ordering::Less
    }
}

pub class <T> Holder {
    pub var s: [T;]
    pub fn Holder(self, s: [T;]) {
        self.s = s
    }

    pub fn <K impl Ord> sort_key(self, key: fn(*const T) -> K) {
        sort3<T, KeyLess<T, K>>(self.s, KeyLess<T, K>(key))
    }
}

pub fn <T, K impl Ord> sort_key(v: [T;], key: fn(*const T) -> K) {
    sort3<T, KeyLess<T, K>>(v, KeyLess<T, K>(key))
}
