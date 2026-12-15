// The header of a module whose records hold zero-sized fields lays them out
// as Kairo does, for an Itanium and an MSVC C++ compiler: a C++ file that
// includes it and asserts each record's size, alignment and byte-field
// offset compiles for x86_64 Linux (a Linux header) and x86_64 MSVC (an
// MSVC header, which spells the overlap the MSVC way).

pub struct Marker {}
pub struct Tagged { pub var a: Marker; pub var b: Marker; pub var x: u8 }
pub struct Mixed { pub var m1: Marker; pub var k: u64; pub var m2: Marker; pub var z: [Marker; 9] }
pub struct Al { pub var x: u8; pub var pad: [u64; 0] }
pub struct Aligned { pub var z: [u64; 0]; pub var x: u8 }
pub struct <K, V> Entry { pub var key: K; pub var val: V }
pub struct Holder { pub var e: Entry<u64, Marker>; pub var n: u32 }
pub struct Wide { pub var e: Entry<u64, u32>; pub var n: u32 }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: clang, sysroot-x86_64-windows-msvc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %kairo %s --type-check-only --emit-headers %t.d/w --target x86_64-pc-windows-msvc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %S/inputs/zst_header.cc
// RUN: %clangxx --target=x86_64-pc-windows-msvc -std=c++23 -fsyntax-only -I %t.d/w -I %S/../../Lib %S/inputs/zst_header.cc
