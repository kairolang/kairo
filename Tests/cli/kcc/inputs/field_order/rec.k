// Records a C++ file reaches through `#include "rec.k"`: C++ sees each in
// the order Kairo stores it and uses it by member name.

pub struct S { var a: u8; var b: u64; var c: u8 }

pub class Node {
    pub var tag:  u8
    pub var id:   u64
    pub var flag: bool = false
    pub var hash: u32
}

pub fn make(a: u8, b: u64, c: u8) -> S {
    return S { a: a, b: b, c: c }
}

pub fn sum(const s: S) -> u64 {
    return (s.a as u64) * 100 + s.b * 10 + (s.c as u64)
}

pub fn weigh(const n: Node) -> u64 {
    return (n.tag as u64) + n.id + (n.hash as u64)
}

pub fn size_of_s() -> usize {
    return sizeof S
}

pub fn size_of_node() -> usize {
    return sizeof Node
}
