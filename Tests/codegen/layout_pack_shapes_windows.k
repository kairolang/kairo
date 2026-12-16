// The records of layout_pack_shapes.k on both Windows targets: the sizes, the
// alignments and the field offsets are those of the C++ twins under
// `#pragma pack(N)`, on the Microsoft ABI and MinGW's.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-windows-msvc, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %S/layout_pack_shapes.k --type-check-only --target x86_64-windows-msvc --emit-headers %t.d/w/h
// RUN: %clangxx --target=x86_64-pc-windows-msvc -std=c++23 -fsyntax-only -Wno-invalid-offsetof -I %t.d/w -I %S/../../Lib %S/inputs/layout_pack_shapes.cc
// RUN: %kairo %S/layout_pack_shapes.k --type-check-only --target x86_64-windows-gnu --emit-headers %t.d/g/h
// RUN: %clangxx --target=x86_64-w64-windows-gnu -std=c++23 -fsyntax-only -Wno-invalid-offsetof -I %t.d/g -I %S/../../Lib %S/inputs/layout_pack_shapes.cc
