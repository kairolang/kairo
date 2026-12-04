// One of two files that declare the same names; wb.k is the other.
pub class C { pub var x: i32 = 1 }
pub struct S { pub var x: i32 }
pub enum E { A, B }
pub interface I { fn get(self) -> i32; }
pub eval LIMIT = 1
pub const SCALE: i32 = 1
pub var counter: i32 = 1
pub type T = i32
pub module Mod { pub fn one() -> i32 { return 1 } }
pub fn f(x: i32) -> i32 { return 10 }
pub fn same(x: i32) -> i32 { return 1 }
pub macro m! { 1 }
