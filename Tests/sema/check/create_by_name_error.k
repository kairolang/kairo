// The functions the allocation attributes once stood for (`create`,
// `create_in`, `try_create`, `try_create_in`, `create_slice`,
// `create_slice_in`) are not called by name, even where alloc.k is
// imported: each call is an error whose fix-it is the attribute form. The
// attributes themselves, `@alloc(count: n)` included, are not reported.

import builtin::base::alloc::*

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
}

fn by_name() panic(AllocError) {
    var *a = create<Box>(1)
    var *b = create_in<Box, System>(2)
    var *c = try_create<Box>(3)
    var *d = try_create_in<Box, System>(4)
    var e? = create_slice<Box>(2)
    var f? = create_slice_in<Box, System>(2)
}

fn attributes() panic(AllocError) {
    var *a = @create Box(1)
    var *b = @create(in: System) Box(2)
    var *c = @try_create Box(3)
    var *d = @try_create(in: System) Box(4)
    var e? = @alloc(count: 2) Box
    var f? = @alloc(count: 2, in: System) Box
    @destroy a
    @destroy(in: System) b
    @destroy c
    @destroy(in: System) d
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: create_by_name_error.k:15:14: error [SC001E]: 'create' is not called by name; write '@create T(args)'
// CHECK-NEXT: fix-it:"{{.*}}create_by_name_error.k":{15:14-15:28}:"@create Box(1)"
// CHECK: create_by_name_error.k:16:14: error [SC001E]: 'create_in' is not called by name; write '@create(in: A) T(args)'
// CHECK-NEXT: fix-it:"{{.*}}create_by_name_error.k":{16:14-16:39}:"@create(in: System) Box(2)"
// CHECK: create_by_name_error.k:17:14: error [SC001E]: 'try_create' is not called by name; write '@try_create T(args)'
// CHECK-NEXT: fix-it:"{{.*}}create_by_name_error.k":{17:14-17:32}:"@try_create Box(3)"
// CHECK: create_by_name_error.k:18:14: error [SC001E]: 'try_create_in' is not called by name; write '@try_create(in: A) T(args)'
// CHECK-NEXT: fix-it:"{{.*}}create_by_name_error.k":{18:14-18:43}:"@try_create(in: System) Box(4)"
// CHECK: create_by_name_error.k:19:14: error [SC001E]: 'create_slice' is not called by name; write '@alloc(count: n) T'
// CHECK-NEXT: fix-it:"{{.*}}create_by_name_error.k":{19:14-19:34}:"@alloc(count: 2) Box"
// CHECK: create_by_name_error.k:20:14: error [SC001E]: 'create_slice_in' is not called by name; write '@alloc(count: n, in: A) T'
// CHECK-NEXT: fix-it:"{{.*}}create_by_name_error.k":{20:14-20:45}:"@alloc(count: 2, in: System) Box"
