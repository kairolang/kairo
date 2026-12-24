// A C++ virtual that returns a reference is overridden with a reference to the
// same type, and one that returns a value with a value: the base may be an
// instance of a template, and the error comes with its fix.

ffi "c++" import "override_template_types.h"

class Value derives Buffer<i32, 4> {
    pub override fn at(self, x: i32) -> i32 {
        return 5
    }
}

// CHECK: :[[#@LINE-5]]:41: error [SC294E]: 'at' returns 'i32', but the C++ virtual it overrides returns 'ffi::ref<i32>'
// CHECK-NEXT: fix-it:{{.*}}:{[[#@LINE-6]]:41-[[#@LINE-6]]:44}:"ffi::ref<i32>"

class Reference derives Buffer<i32, 4> {
    var n: i32 = 0

    pub override fn val(self, x: i32) -> ffi::ref<i32> {
        return self.n
    }
}

// CHECK: :[[#@LINE-5]]:42: error [SC294E]: 'val' returns 'ffi::ref<i32>', but the C++ virtual it overrides returns 'i32'
// CHECK-NEXT: fix-it:{{.*}}:{[[#@LINE-6]]:42-[[#@LINE-6]]:55}:"i32"

class Unrelated derives Buffer<i32, 4> {
    pub override fn at(self, x: i32) -> string {
        return "a"
    }
}

// CHECK: :[[#@LINE-5]]:41: error [SC294E]: 'at' returns 'string', but the C++ virtual it overrides returns 'ffi::ref<i32>'
// CHECK-NEXT: fix-it:{{.*}}:{[[#@LINE-6]]:41-[[#@LINE-6]]:47}:"ffi::ref<i32>"

class Nothing derives Buffer<i32, 4> {
    pub override fn at(self, x: i32) { }
}

// CHECK: :[[#@LINE-3]]:21: error [SC294E]: 'at' returns 'void', but the C++ virtual it overrides returns 'ffi::ref<i32>'
// CHECK-NEXT: fix-it:{{.*}}:{[[#@LINE-4]]:37-[[#@LINE-4]]:37}:" -> ffi::ref<i32>"

class Referee derives Buffer<i32, 4> {
    var n: i64 = 0

    pub override fn at(self, x: i32) -> ffi::ref<i64> {
        return self.n
    }
}

// CHECK: :[[#@LINE-5]]:41: error [SC294E]: 'at' returns 'ffi::ref<i64>', but the C++ virtual it overrides returns 'ffi::ref<i32>'
// CHECK-NEXT: fix-it:{{.*}}:{[[#@LINE-6]]:41-[[#@LINE-6]]:54}:"ffi::ref<i32>"

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
