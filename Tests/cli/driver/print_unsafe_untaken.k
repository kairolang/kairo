// A branch this target does not take is listed as written. Syntax decides every
// kind but one: which overload an ungrouped prefix on a call, a subscript or
// an @create would pick is not known there, so those are unchecked

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

class Box {
    pub var v: i32 = 0
    pub fn Box(self, x: i32) {
        self.v = x
    }

    pub fn Box(self, x: i32) unsafe {
        self.v = x + 100
    }
}

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    ffi "c" import "no_such_header.h"

    fn only_there() unsafe -> i32 {
        return 1
    }
}

fn main() -> i32 {
    var x = 1
    var v = [1, 2, 3]
    eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
        unsafe {
            x = 2
        }

        var a              = unsafe (w(1))
        var b              = unsafe w(1)
        var c              = unsafe v[0]
        var *d             = @create unsafe Box(1)
        var e              = unsafe x
        var f: unsafe *i32 = unsafe &x
    }

    return x
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_untaken.k:9:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:19:30: fn: pub fn Box(self, x: i32) unsafe {
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:25:5: ffi: ffi "c" import "no_such_header.h"
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:27:21: fn: fn only_there() unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:36:9: block: unsafe {
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:40:30: expr: var a              = unsafe (w(1))
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:41:30: unchecked: var b              = unsafe w(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:42:30: unchecked: var c              = unsafe v[0]
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:43:38: unchecked: var *d             = @create unsafe Box(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:44:30: prefix: var e              = unsafe x
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:45:16: pointer-type: var f: unsafe *i32 = unsafe &x
// CHECK-NEXT: {{.*[/]}}print_unsafe_untaken.k:45:30: address: var f: unsafe *i32 = unsafe &x
// CHECK-NEXT: 12 unsafe uses, 3 unchecked, 0 imports not read on this target
