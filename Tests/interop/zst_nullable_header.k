// The header of a module whose records hold a nullable of a zero-sized type:
// a C++ includer sees `Marker?` as one byte, the tag alone, on both ABIs,
// builds it present and null, reads the value back and copies it. A record
// field of it is one byte; a nullable of a sized type keeps its payload.

pub struct Marker {}
pub struct Rec { pub var m: Marker?; pub var x: u8 }
pub struct Wide { pub var m: u32?; pub var x: u8 }
pub fn some() -> Marker? = Marker {}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// REQUIRES: clang, sysroot-x86_64-windows-msvc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %kairo %s --type-check-only --emit-headers %t.d/w --target x86_64-pc-windows-msvc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %S/inputs/zst_nullable_header.cc
// RUN: %clangxx --target=x86_64-pc-windows-msvc -std=c++23 -fsyntax-only -I %t.d/w -I %S/../../Lib %S/inputs/zst_nullable_header.cc
