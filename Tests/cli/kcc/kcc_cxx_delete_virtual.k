// A C++ `delete` of a Kairo class with a virtual destructor runs the
// deleting destructor, which lives in the module's own object beside the
// vtable: that object gives the class the same class-scope operator delete
// the C++-facing text does (Compiler/Spec/Codegen.md#c-allocation-operators),
// so the block goes back to Kairo's global allocator it came from.
// inputs/cxx_delete_virtual/poly.k sets a counting global allocator: every
// new is matched by one free of the same size, through a base pointer or
// not, for a class that is virtual only through its base, a generic class at
// an instance the module names, a Kairo-created object, a `@cxx::new` in
// Kairo code (the same class operators), and a C++ class deriving a Kairo
// one. A class with no virtual destructor gets no operators
// in the object (C++ picks them at its own call).
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/cxx_delete_virtual && %kcc main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      start allocs=0 frees=0 size=0 dtors=0
// CHECK-NEXT: new-derived allocs=1 frees=0 size=32 dtors=0
// CHECK-NEXT: delete-through-base allocs=1 frees=1 size=32 dtors=11
// CHECK-NEXT: delete-derived allocs=2 frees=2 size=32 dtors=22
// CHECK-NEXT: delete-leaf allocs=3 frees=3 size=40 dtors=33
// CHECK-NEXT: holder 7
// CHECK-NEXT: delete-holder allocs=4 frees=4 size=24 dtors=34
// CHECK-NEXT: kairo-made allocs=5 frees=4 size=32 dtors=34
// CHECK-NEXT: delete-kairo-made allocs=5 frees=5 size=32 dtors=45
// CHECK-NEXT: cxx-new-in-kairo allocs=6 frees=5 size=32 dtors=45
// CHECK-NEXT: delete-cxx-new-in-kairo allocs=6 frees=6 size=32 dtors=56
// CHECK-NEXT: delete-cxx-derived allocs=7 frees=7 size=40 dtors=67
// CHECK-NEXT: delete-plain allocs=8 frees=8 size=4 dtors=67
// CHECK-EMPTY:
//
// The module's own object: the operators on each class with a virtual
// destructor, none on Plain. Each class body ends with make_derived's friend.
// RUN: cd %S/inputs/cxx_delete_virtual && %kairo poly.k -c -o %t.d/poly.o --cache-dir %t.d/c --print-ir-no-deps 2>/dev/null > %t.d/poly.ir
// RUN: %FileCheck %s --check-prefix=OWN < %t.d/poly.ir
// OWN: __kairo_cxx_got
// OWN: class Base {
// OWN-NOT: make_derived() noexcept;
// OWN: operator delete(void
// OWN: class Derived{{ ?}}:
// OWN-NOT: make_derived() noexcept;
// OWN: operator delete(void
// OWN: class Leaf{{ ?}}:
// OWN-NOT: make_derived() noexcept;
// OWN: operator delete(void
// OWN: class Holder{{ ?}}:
// OWN-NOT: make_derived() noexcept;
// OWN: operator delete(void
// OWN: class Plain {
// OWN-NOT: operator delete
// OWN: make_derived() noexcept;
