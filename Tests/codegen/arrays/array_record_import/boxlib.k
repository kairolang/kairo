// Imported by main.k: a generic that names no fixed array itself.

pub class <T> Box {
    pub var x: T

    pub fn peek(self) -> *T {
        return &self.x
    }
}

pub fn <T> first(b: *Box<T>) -> *T {
    return b->peek()
}
