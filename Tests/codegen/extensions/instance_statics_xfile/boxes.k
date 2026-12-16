// boxes.k: Box and the statics of two of its instances, which main.k calls
// from another file.

pub class <T> Box {
    pub var v: T
}

extend Box<i32> {
    pub static fn make(x: i32) -> i32 {
        return x + 104
    }
}

extend Box<i64> {
    pub static fn make(x: i64) -> i32 {
        return 201 + (x as i32)
    }
}
