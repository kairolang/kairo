// A pack is expanded with '...' after it (`Box<T...>`, `fn(T...)`). Written
// before it, it is one S107E with a fix-it that moves the '...', and the type
// is read as the expansion, also in an expression's generic arguments.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

struct <...T> Box {}
class <...T> Base {}
fn <...T> r1(...xs: T) -> Box<...T> {}
fn <...T> r2(...xs: T) -> Box<i32, ...T> {}
class <...T> D1 derives Base<...T> {}
fn <...T> r3(...xs: T, cb: fn(...T)) {}
fn <...T> r4(...xs: T) { var b = Box<...T>() }
fn <...T> r5(...xs: T, cb: fn(...Box<T>)) {}

// CHECK: pack_spelling_expanded.k:8:31: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{8:31-8:34}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{8:35-8:35}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:9:36: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{9:36-9:39}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{9:40-9:40}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:10:30: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{10:30-10:33}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{10:34-10:34}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:11:31: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{11:31-11:34}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{11:35-11:35}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:12:38: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{12:38-12:41}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{12:42-12:42}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:13:31: error [S107E]: a pack is expanded with '...' after it: 'Box<T>...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{13:31-13:34}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{13:40-13:40}:"..."
// CHECK-NOT: {{error|warning}}
