// The header `--emit-headers` writes spells `@pack(N)` and `@fieldwidth(N)`
// as the compiled program does: the cap on each field aligned above N, and
// each bit-field's width after its name, so C++ that includes it sees the
// layout Kairo folds.

@pack(2) pub struct Capped {
    pub var a: u8
    pub var b: u32
    pub var c: u8
}

pub enum Level { Off, On }

pub struct Flags {
    @fieldwidth(3) pub var a: u8
    @fieldwidth(1) pub var on: bool
    @fieldwidth(1) pub var level: Level
    @fieldwidth(20) pub var n: u32
    pub var tail: u8
}

@pack(1) pub struct Tight {
    pub var a: u8
    pub var b: u64
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.out %t.src && mkdir -p %t.src
// RUN: cp %s %t.src/lay.k
// RUN: %kairo --emit-headers %t.out --type-check-only -I %t.src %t.src/lay.k
// RUN: %FileCheck %s --input-file=%t.out/lay.hh
// CHECK-LABEL: struct Capped {
// CHECK: unsigned char a {
// CHECK: __attribute__((packed, aligned(2))) unsigned int b {
// CHECK: unsigned char c {
// CHECK-LABEL: struct Flags {
// CHECK: unsigned char a : 3 {
// CHECK: bool on : 1 {
// CHECK: ::lay::Level level : 1 {
// CHECK: unsigned int n : 20 {
// CHECK: unsigned char tail {
// CHECK-LABEL: struct __attribute__((packed)) Tight {
