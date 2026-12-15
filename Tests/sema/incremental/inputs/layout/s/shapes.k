import base

// Zero-sized, aligned as base::Pad is.
pub struct Al0 {
    pub var p: base::Pad
}

// 'y' cannot be placed after a zero-sized 'm' aligned above 1 (SC442E).
pub struct <T> Mid {
    pub var x: u8
    pub var m: T
    pub var y: u8
}
