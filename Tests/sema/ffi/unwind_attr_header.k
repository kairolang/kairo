// A function that a header declares is `noexcept` exactly when the header says
// so, whatever its Kairo definition says. An `@unwind` or `@no_unwind` that
// says otherwise would be ignored, so it is an error; one that agrees, or none,
// is fine.

ffi "c++" import "unwind_attr_header.h"

fn lib::open(x: i32) -> i32 = x
@unwind fn lib::open2(x: i32) -> i32 = x
fn lib::sure(x: i32) -> i32 = x
@no_unwind fn lib::sure2(x: i32) -> i32 = x

@no_unwind fn lib::W::get(const self, x: i32) -> i32 = x
@unwind fn lib::W::keep(const self, x: i32) -> i32 = x
@unwind static fn lib::W::make(x: i32) -> i32 = x
@unwind ffi "c" fn c_sure(x: i32) -> i32 {
    return x
}

@unwind fn own(x: i32) -> i32 = x

fn main() -> i32 = own(0)

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="error ["
// CHECK: unwind_attr_header.k:13:1: error [SC267E]: '@no_unwind' contradicts the header's declaration of 'get', which is not 'noexcept'
// CHECK: unwind_attr_header.h:9:{{[0-9]+}}: note [SC267N]: declared here; a function that a header declares is 'noexcept' exactly when the header says so
// CHECK: unwind_attr_header.k:14:1: error [SC267E]: '@unwind' contradicts the header's declaration of 'keep', which is 'noexcept'
// CHECK: unwind_attr_header.k:15:1: error [SC267E]: '@unwind' contradicts the header's declaration of 'make', which is 'noexcept'
// CHECK: unwind_attr_header.k:16:1: error [SC267E]: '@unwind' contradicts the header's declaration of 'c_sure', which is 'noexcept'
