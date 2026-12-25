pub struct R {
    pub var v: i32
    pub fn R(self) {
        crash!("stopped")
    }
}

@pure
@no_inline
pub fn written() -> i32 {
    var r: R
    return 1
}

@no_inline
pub fn plain() -> i32 {
    var r: R
    return 1
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
