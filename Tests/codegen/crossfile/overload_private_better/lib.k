// The better overload of each set is private to the class.

pub class Box {
    pub var tag: i32 = 0
    pub fn Box(self) { }

    priv fn <T> Box(self, x: T, y: i32?) {
        self.tag = 1
    }

    pub fn Box(self, x: i32?, y: i32?) {
        self.tag = 2
    }

    priv fn <T> m(const self, x: T, y: i32?) -> i32 {
        return 1
    }

    pub fn m(const self, x: i32?, y: i32?) -> i32 {
        return 2
    }

    pub fn inside(const self, n: i32) -> i32 {
        return self.m(n, n)
    }
}
