ffi "c++" import "gauge.hh"

pub class <T> Shelf {
    pub var item:  T
    pub var label: string = "shelf"

    pub fn get(const self, unused: i32) -> T {
        return self.item
    }
}

pub fn <T> first(a: T, b: T) -> T {
    return a
}

pub fn name() -> string {
    return "shelf"
}

pub fn width() -> i32 {
    return gauge(4)
}

pub struct Empty {
    pub var at: i32
}

pub fn take(n: i32) panic(Empty) -> i32 {
    if n == 0 {
        panic Empty { at: 0 }
    }

    return n
}
