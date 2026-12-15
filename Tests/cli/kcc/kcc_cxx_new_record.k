// `@cxx::new` / `@cxx::delete` of a Kairo record use the heap C++'s `new` /
// `delete` of it use, the program's global allocator, so a block made on one
// side is freed on the other (Compiler/Spec/Codegen.md#c-allocation-operators).
// inputs/cxx_new_record/rec.k sets a counting global allocator: each step
// makes as many blocks as it frees, of the same size and alignment, for a
// single object, an array (trivially destroyed or not), an over-aligned
// struct, an ADT enum, a generic instance, a class with a C++ base, a class
// whose constructor is private, a nested class, and a type that is a generic
// body's parameter. A C++ type's never reach the Kairo allocator.
fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/cxx_new_record && %kcc main.cpp -o %t.d/app
// RUN: %t.d/app | %FileCheck %s --match-full-lines
// CHECK:      start allocs=0 frees=0 live=0 dtors=0
// CHECK-NEXT: plain 4 allocs=1
// CHECK-NEXT: plain allocs=1 frees=1 live=0 dtors=0
// CHECK-NEXT: plain-back allocs=2 frees=2 live=0 dtors=0
// CHECK-NEXT: plain-const allocs=3 frees=3 live=0 dtors=0
// CHECK-NEXT: plain-null allocs=3 frees=3 live=0 dtors=0
// CHECK-NEXT: plains 4 4 4
// CHECK-NEXT: plains allocs=4 frees=4 live=0 dtors=0
// CHECK-NEXT: plains-back allocs=5 frees=5 live=0 dtors=0
// CHECK-NEXT: tracked allocs=6 frees=6 live=0 dtors=3
// CHECK-NEXT: tracked-back allocs=7 frees=7 live=0 dtors=5
// CHECK-NEXT: struct allocs=9 frees=9 live=0 dtors=5
// CHECK-NEXT: over-aligned allocs=13 frees=13 live=0 dtors=5
// CHECK-NEXT: enum allocs=14 frees=14 live=0 dtors=5
// CHECK-NEXT: box 9
// CHECK-NEXT: generic allocs=16 frees=16 live=0 dtors=5
// CHECK-NEXT: based 3
// CHECK-NEXT: cxx-base allocs=18 frees=18 live=0 dtors=5
// CHECK-NEXT: hidden 7
// CHECK-NEXT: hidden allocs=20 frees=20 live=0 dtors=5
// CHECK-NEXT: nested allocs=22 frees=22 live=0 dtors=5
// CHECK-NEXT: generic-body allocs=28 frees=28 live=0 dtors=5
// CHECK-NEXT: gadget 2
// CHECK-NEXT: cxx-type allocs=28 frees=28 live=0 dtors=5
// CHECK-EMPTY:
//
// The module's own object: the records keep no operators there, and a C++
// type's forms are C++'s as written.
// RUN: cd %S/inputs/cxx_new_record && %kairo rec.k -c -o %t.d/rec.o --cache-dir %t.d/c --print-ir-no-deps 2>/dev/null > %t.d/rec.ir
// RUN: %FileCheck %s --check-prefix=OWN < %t.d/rec.ir
// OWN: struct __kairo_cxx_heap {
// OWN: operator delete(void
// OWN: class Plain {
// OWN-NOT: operator new
// OWN: class Tracked {
// OWN: (new{{ ?}}::Gadget( ::Gadget(2)))
