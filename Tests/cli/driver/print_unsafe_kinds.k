// One line of --print-unsafe for each kind, at the place the use is written

ffi "c" import "stdlib.h"

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

fn plain(x: i32) -> i32 {
    return x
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

class Row {
    pub var v: i32 = 7
    pub fn op [](const self, i: i32) -> i32 {
        return self.v
    }

    pub fn op [](const self, i: i32) unsafe -> i32 {
        return self.v + i
    }
}

fn raw(p: unsafe *i32) -> i32 {
    return unsafe *p
}

fn main() -> i32 {
    var x = 1
    unsafe {
        x = 2
    }

    var a  = unsafe (w(1))
    var b  = unsafe w(1)
    var c  = unsafe plain(1)
    var *d = @create unsafe Box(1)
    @destroy d
    var unsafe *q  = unsafe &x
    var        v   = Row()
    var        f   = unsafe v[0]
    var        g   = v[1]
    var        arr = [1, 2, 3]
    var        h   = unsafe arr[1]
    var        s   = f"{unsafe w(2)}"
    return raw(q) + abs(a + b + c + f + g + h)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_kinds.k:3:1: ffi: ffi "c" import "stdlib.h"
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:9:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:23:30: fn: pub fn Box(self, x: i32) unsafe {
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:34:38: fn: pub fn op [](const self, i: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:39:11: pointer-type: fn raw(p: unsafe *i32) -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:40:12: prefix: return unsafe *p
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:45:5: block: unsafe {
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:49:14: expr: var a  = unsafe (w(1))
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:50:14: select: var b  = unsafe w(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:51:14: prefix: var c  = unsafe plain(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:52:22: select: var *d = @create unsafe Box(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:54:9: pointer-type: var unsafe *q  = unsafe &x
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:54:22: address: var unsafe *q  = unsafe &x
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:56:22: select: var        f   = unsafe v[0]
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:59:22: prefix: var        h   = unsafe arr[1]
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:60:25: select: var        s   = f"{unsafe w(2)}"
// CHECK-NEXT: {{.*[/]}}print_unsafe_kinds.k:61:21: ffi: return raw(q) + abs(a + b + c + f + g + h)
// CHECK-NEXT: 17 unsafe uses, 0 unchecked, 0 imports not read on this target
