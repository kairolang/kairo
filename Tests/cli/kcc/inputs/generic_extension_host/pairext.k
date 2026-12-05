// pairext.k: the Kairo side of pair_main.cpp. A generic class with its
// methods in a generic extension of the same file.

pub class <T> Pair {
    pub var a: T
    pub var b: T

    pub fn Pair(self, a: T, b: T) {
        self.a = a
        self.b = b
    }
}

extend <T> Pair<T> {
    pub fn first(const self) -> T {
        return self.a
    }

    pub fn is_empty(const self) -> bool {
        return false
    }

    pub fn first_ptr(const self) -> *const T? {
        return &self.a
    }
}

pub fn make(x: i32, y: i32) -> Pair<i32> {
    return Pair<i32>(x, y)
}

pub fn sum(p: Pair<i32>) -> i32 {
    return p.first() + p.b
}
