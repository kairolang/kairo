// The header of a module with a zero-sized plain enum declares it as an
// empty class: a C++ includer reads its variant as a constant of the enum's
// type, switches and compares on it and casts it to an integer. C++ gives
// the class one byte on its own; a record field of it takes none, and
// `__kairo_sizeof` says 0 as Kairo does.

pub enum Plain { A }
pub enum Far { A = 300 }
pub struct Rec { pub var x: u32; pub var p: Plain }
pub fn pick(p: Plain) -> u32 = p as u32

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: tr -d '[:space:]' < %t.d/h/zst_enum_header.hh | %FileCheck %s
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %S/inputs/zst_enum_header.cc
// CHECK: structPlain;
// CHECK: structPlain{enumclass__k:unsignedchar{A=0};staticconstPlainA;
// CHECK: inlineconstexprPlainPlain::A{};
// CHECK: inlineconstexprbool__kairo_zst_mark<::zst_enum_header::Plain>=true;
// CHECK: structFar{enumclass__k:unsignedshort{A=300};
