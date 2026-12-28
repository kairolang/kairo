// The record of main.k, with a wider field in the specialization.

pub struct Alone { pub var k: i64 }
pub struct <T> Pair { pub var v: T; pub var k: i32 }
pub struct <> Pair<bool> { pub var v: bool; pub var k: i64 }
