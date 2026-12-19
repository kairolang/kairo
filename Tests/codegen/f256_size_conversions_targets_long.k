// n as f256 / f512 and back for isize and usize on one target of each C++ type shape
// (long, long long, int, and the two Apple and the wasm32 cases where
// ptrdiff_t / size_t is a third type).
// isize and usize get their own conversion overloads only where they are a
// distinct C++ type from the fixed-width integers (64-bit Apple, wasm32); on
// every other target the i64 / u64 or i32 / u32 overload takes them, and a
// third overload would be a redeclaration. Each line compiles the same
// source for one target, so a target that needs the overloads and lacks them
// fails with an ambiguous conversion in the generated code.

// REQUIRES: long-tests
// REQUIRES: sysroot-x86_64-linux-musl
// REQUIRES: sysroot-arm64-macosx
// REQUIRES: sysroot-i686-linux-musl
// REQUIRES: sysroot-wasm32-wasi
// REQUIRES: sysroot-x86_64-macosx
// REQUIRES: sysroot-x86_64-windows-msvc

// RUN: %kairo %s -c -o %t.x86_64-linux-musl.o --target x86_64-linux-musl
// RUN: %kairo %s -c -o %t.arm64-apple-macosx.o --target arm64-apple-macosx
// RUN: %kairo %s -c -o %t.i686-linux-musl.o --target i686-linux-musl
// RUN: %kairo %s -c -o %t.wasm32-wasi.o --target wasm32-wasi
// RUN: %kairo %s -c -o %t.x86_64-apple-macosx.o --target x86_64-apple-macosx
// RUN: %kairo %s -c -o %t.x86_64-windows-msvc.o --target x86_64-windows-msvc

fn from_isize(n: isize) -> f256 { return n as f256 }
fn from_usize(n: usize) -> f256 { return n as f256 }
fn to_isize(x: f256) -> isize { return x as isize }
fn to_usize(x: f256) -> usize { return x as usize }
fn from_isize_512(n: isize) -> f512 { return n as f512 }
fn from_usize_512(n: usize) -> f512 { return n as f512 }
fn to_isize_512(x: f512) -> isize { return x as isize }
fn to_usize_512(x: f512) -> usize { return x as usize }

fn main() -> i32 { return 0 }
