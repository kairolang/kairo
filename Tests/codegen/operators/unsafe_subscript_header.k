// The unsafe forms of a subscript in an emitted header. Each is a named
// member, `__kairo_unsafe___kairo_op_get` / `__kairo_unsafe___kairo_op_set`,
// beside the safe forms' own, on a split subscript and on a type with one
// `op []`. Only the safe forms get `operator[]`, so C++ code subscripts the
// type as it does without the unsafe forms, and reaches those by name. clang
// compiles a C++ file that does both.

pub class Buf {
    pub var d: [i32; 4]
    pub fn Buf(self) { self.d = [1, 2, 3, 4] }
    pub fn op [] (const self, i: usize) -> *const i32 { return &self.d[i] }
    pub fn op []= (self, i: usize) -> *i32 { return &self.d[i] }
    pub fn op [] (const self, i: usize) unsafe -> *const i32 { return &self.d[i] }
    pub fn op []= (self, i: usize) unsafe -> *i32 { return &self.d[i] }
}

pub class One {
    pub var d: [i32; 4]
    pub fn One(self) { self.d = [1, 2, 3, 4] }
    pub fn op [] (self, i: usize) -> *i32 { return &self.d[i] }
    pub fn op [] (self, i: usize) unsafe -> *i32 { return &self.d[i] }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/unsafe_subscript_header.hh
// HDR: class Buf
// HDR-DAG: const signed int& __kairo_op_get(decltype(sizeof(0)) i) const noexcept;
// HDR-DAG: signed int& __kairo_op_set(decltype(sizeof(0)) i) noexcept;
// HDR-DAG: const signed int& __kairo_unsafe___kairo_op_get(decltype(sizeof(0)) i) const noexcept;
// HDR-DAG: signed int& __kairo_unsafe___kairo_op_set(decltype(sizeof(0)) i) noexcept;
// HDR-DAG: const signed int& operator[](decltype(sizeof(0)) i) const noexcept;
// HDR-DAG: signed int& operator[](decltype(sizeof(0)) i) noexcept;
// HDR: class One
// HDR-DAG: signed int& operator[](decltype(sizeof(0)) i) noexcept;
// HDR-DAG: signed int& __kairo_unsafe___kairo_op_get(decltype(sizeof(0)) i) noexcept;
// RUN: printf '#include "h/unsafe_subscript_header.hh"\nint f() { unsafe_subscript_header::Buf b; b[2] = 6; b.__kairo_unsafe___kairo_op_set(1) = 5; const unsafe_subscript_header::Buf& c = b; unsafe_subscript_header::One o; o[0] = 1; o.__kairo_unsafe___kairo_op_get(1) = 2; return c[1] + c.__kairo_unsafe___kairo_op_get(2) + o[1]; }\n' > %t.d/use.cc
// RUN: { %clangxx -std=c++23 -fsyntax-only %t.d/use.cc 2>&1 || true; } | %FileCheck %s --check-prefix=CXX --allow-empty
// CXX-NOT: error
