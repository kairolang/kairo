// A safe pointer `*T` is never null (pointers.mdx), so null is no default
// for it: it has no default, as `bool` has none. A local of that type is
// built by its first assignment (delayed initialization): assigned on every
// path it is accepted, and a read on a path that has not assigned it is
// SC179E at the read. A local nothing reads is accepted. A field with no
// initializer in a record that declares no constructor stays unset until
// it is set (delayed_init_unset_field.k); with a constructor it must be set
// on every path, else SC173E. A tuple or an array of `*T` has no default.
// `*T?` and `unsafe *T` keep their null default.

struct Link { var next: *i32 }
class Set { pub var p: *i32
    fn Set(self, p: *i32) { self.p = p } }
class Misses { pub var p: *i32
    fn Misses(self) { } }
struct Fine { var o: *i32?  var r: unsafe *i32 }

fn read_first() -> i32 {
    var p: *i32
    return *p
}

fn delayed(c: bool, a: *i32, b: *i32) -> i32 {
    var p: *i32
    if c { p = a } else { p = b }
    return *p
}

fn one_branch(c: bool, a: *i32) -> i32 {
    var p: *i32
    if c { p = a }
    return *p
}

fn unread() -> i32 {
    var p: *i32
    return 0
}

fn tuple_read() -> i32 {
    var t: (*i32, i32)
    return t.1
}

fn array_read() -> i32 {
    var a: [*i32; 2]
    return *a[0]
}

fn defaults() -> bool {
    var o: *i32?
    var r: unsafe *i32
    return (o == null) && (r == &null)
}

fn main() -> i32 {
    var x = 1
    var s = Set(&x)
    var n = delayed(true, &x, &x) + *s.p + read_first() + one_branch(true, &x)
    n += unread() + tuple_read() + array_read()
    if defaults() { return n }
    return 0
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: safe_pointer_no_default.k:15:8: error [SC173E]: constructor of 'Misses' does not initialize field 'p', and '*i32' is a safe pointer, which is never null, so it has no default
// CHECK: safe_pointer_no_default.k:20:13: error [SC179E]: 'p' is used before it is initialized
// CHECK: safe_pointer_no_default.k:19:9: note [SC179N]: 'p' is declared here without an initializer, and '*i32' is a safe pointer, which is never null, so it has no default; assign it on every path before this use, or initialize it here
// CHECK: safe_pointer_no_default.k:32:13: error [SC179E]: 'p' is used before it is initialized on every path
// CHECK: safe_pointer_no_default.k:42:12: error [SC179E]: 't' is used before it is initialized
// CHECK: safe_pointer_no_default.k:41:9: note [SC179N]: 't' is declared here without an initializer, and element 0 of '(*i32, i32)' has no default ('*i32' is a safe pointer, which is never null, so it has no default)
// CHECK: safe_pointer_no_default.k:47:13: error [SC179E]: 'a' is used before it is initialized
// CHECK: safe_pointer_no_default.k:46:9: note [SC179N]: 'a' is declared here without an initializer, and '*i32' is a safe pointer, which is never null, so it has no default
