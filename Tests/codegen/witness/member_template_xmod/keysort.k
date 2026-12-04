// Imported by use_site.k: a private comparator interface met by a generic
// extension with a parameter of its own (K), reached from a member template
// of a class template.

priv interface <T> Less {
    fn lt(const self, a: *const T, b: *const T) -> bool
}

priv class <T, K impl Ord> KeyLess {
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

priv fn <T, C impl Less<T>> sort3(v: [T;], const c: C) {
    for var i: usize = 1; i < v.size(); ++i {
        for var j: usize = i; j > 0 && c.lt(&v[j], &v[j - 1]); --j {
            var t: T = v[j]
            v[j]     = v[j - 1]
            v[j - 1] = t
        }
    }
}

pub fn <T, K impl Ord> sort_key(v: [T;], key: fn(*const T) -> K) {
    sort3<T, KeyLess<T, K>>(v, KeyLess<T, K>(key))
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
