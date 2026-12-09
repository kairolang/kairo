// RUN: rm -rf %t.h
// RUN: %kairo %s --type-check-only --target=x86_64-linux-musl --mcpu=baseline --emit-headers %t.h
// RUN: %FileCheck %s < %t.h/headers.hh
//
// `--emit-headers` prints the attribute: a C++ caller gets the
// backend's own target checks.

// CHECK: __attribute__((target("avx2,fma"))) {{.*}}kernel
@target("avx2,fma")
pub fn kernel(a: f64, b: f64) -> f64 { return a * b }

// CHECK: __attribute__((target("crc32,cx16,popcnt,sahf,sse3,ssse3,sse4.1,sse4.2,avx,avx2,bmi,bmi2,f16c,fma,lzcnt,movbe,xsave"))) {{.*}}by_level
@target("arch=x86-64-v3")
pub fn by_level(a: i32) -> i32 { return a }

fn main() -> i32 { return 0 }
