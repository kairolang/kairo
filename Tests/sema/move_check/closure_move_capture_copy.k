// A closure that captures a MOVE value by copy holds it by move, so a `fn`
// value holding it cannot be copied (the copy traps at run time). A copy
// the check sees is SC182E, with a note at the capture and the
// `std::move(...)` fix-it where the value can be handed off: a store into
// a field or a vector, a by-value argument, a copy into another local, a
// by-copy capture, and a constructor that copies the parameter such a
// closure is passed to. The closure written where it is stored, and
// `std::move` of the local, are accepted (codegen/closures/
// move_capture_store_run.k).

import std

class Handle {
    pub var id: i32 = 0
    fn Handle(self, id: i32) { self.id = id }
    @move fn Handle(self, other: Self) { self.id = other.id; other.id = 0 }
}

class Holder {
    pub var f: fn() -> i32
    fn Holder(self, f: fn() -> i32) { self.f = f }
}

struct Slot { pub var f: fn() -> i32 }

fn call(f: fn() -> i32) -> i32 { return f() }

fn field_store() -> i32 {
    var h = Handle(1)
    var f = fn () -> i32 { return h.id }
    var s = Slot { f: fn () -> i32 { return 0 } }
    s.f = f
    return s.f()
}

fn push_store() -> i32 {
    var h = Handle(2)
    var f = fn () -> i32 { return h.id }
    var v: [fn() -> i32] = []
    v.push(f)
    return v[0]()
}

fn init_store() -> i32 {
    var h = Handle(3)
    var f = fn () -> i32 { return h.id }
    var s = Slot { f: f }
    return s.f()
}

fn by_value_arg() -> i32 {
    var h = Handle(4)
    var f = fn () -> i32 { return h.id }
    return call(f)
}

fn local_copy() -> i32 {
    var h = Handle(5)
    var f = fn () -> i32 { return h.id }
    var g = f
    return g()
}

fn reassign() -> i32 {
    var h = Handle(6)
    var f = fn () -> i32 { return h.id }
    var g = fn () -> i32 { return 0 }
    g = f
    return g()
}

fn capture_copy() -> i32 {
    var h = Handle(7)
    var f = fn () -> i32 { return h.id }
    var g = fn () -> i32 { return f() + 1 }
    return g()
}

fn one_branch(c: bool) -> i32 {
    var h = Handle(8)
    var f = fn () -> i32 { return 0 }
    if c {
        f = fn () -> i32 { return h.id }
    }

    return call(f)
}

fn param_copied() -> i32 {
    var h = Handle(9)
    var k = Holder(fn () -> i32 { return h.id })
    return k.f()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      closure_move_capture_copy.k:32:11: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:32:11: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:32:12: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{32:11-32:11}:"std::move("
// CHECK:      fix-it:"{{.*}}":{32:12-32:12}:")"
// CHECK:      closure_move_capture_copy.k:30:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:40:12: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:40:12: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:40:13: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{40:12-40:12}:"std::move("
// CHECK:      fix-it:"{{.*}}":{40:13-40:13}:")"
// CHECK:      closure_move_capture_copy.k:38:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:47:23: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:47:23: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:47:24: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{47:23-47:23}:"std::move("
// CHECK:      fix-it:"{{.*}}":{47:24-47:24}:")"
// CHECK:      closure_move_capture_copy.k:46:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:54:17: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:54:17: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:54:18: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{54:17-54:17}:"std::move("
// CHECK:      fix-it:"{{.*}}":{54:18-54:18}:")"
// CHECK:      closure_move_capture_copy.k:53:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:60:13: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:60:13: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:60:14: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{60:13-60:13}:"std::move("
// CHECK:      fix-it:"{{.*}}":{60:14-60:14}:")"
// CHECK:      closure_move_capture_copy.k:59:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:68:9: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:68:9: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:68:10: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{68:9-68:9}:"std::move("
// CHECK:      fix-it:"{{.*}}":{68:10-68:10}:")"
// CHECK:      closure_move_capture_copy.k:66:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:75:35: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:75:35: note [I900N]: the closure captures 'f' by copy
// CHECK:      closure_move_capture_copy.k:74:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:86:17: error [SC182E]: cannot copy a value of type '{{.*}}': 'f' holds a closure with a capture that can only be moved
// CHECK-NEXT: closure_move_capture_copy.k:86:17: note [I900N]: the transfer {{.*}} copies it
// CHECK-NEXT: closure_move_capture_copy.k:86:18: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{86:17-86:17}:"std::move("
// CHECK:      fix-it:"{{.*}}":{86:18-86:18}:")"
// CHECK:      closure_move_capture_copy.k:83:35: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
// CHECK:      closure_move_capture_copy.k:91:20: error [SC182E]: cannot copy a value of type '{{.*}}': this closure has a capture that can only be moved, and '{{.*}}' copies its parameter 'f'
// CHECK-NEXT: closure_move_capture_copy.k:21:48: note [I900N]: 'f' is copied here
// CHECK-NEXT: closure_move_capture_copy.k:21:49: note [I900N]: hand the closure off with 'std::move(f)' (from 'import std'); 'f' is moved-from after it
// CHECK:      fix-it:"{{.*}}":{21:48-21:48}:"std::move("
// CHECK:      fix-it:"{{.*}}":{21:49-21:49}:")"
// CHECK:      closure_move_capture_copy.k:91:42: note [I900N]: the closure captures 'h' by copy, and its type 'Handle' can only be moved, so the closure holds it by move
