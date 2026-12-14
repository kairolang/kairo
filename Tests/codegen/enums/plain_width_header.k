// The module's C++ header (`--emit-headers`) declares a plain enum with
// the word Kairo stores it in: a closed one the narrowest unsigned type
// holding its values, an `@open` one u32. The forward declaration and the
// definition agree, so a C++ includer sees the size Kairo lays out.

pub enum Color { Red, Green, Blue }
@open pub enum Sig { Hup, Int }
pub enum Mid { A = 1, B = 4000 }
pub fn pick(c: Color) -> Color = c

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: tr -d '[:space:]' < %t.d/h/plain_width_header.hh | %FileCheck %s
// CHECK: enumclassColor:unsignedchar;
// CHECK: enumclassSig:unsignedint;
// CHECK: enumclassMid:unsignedshort;
// CHECK: enumclassColor:unsignedchar{
// CHECK: enumclassSig:unsignedint{
// CHECK: enumclassMid:unsignedshort{
