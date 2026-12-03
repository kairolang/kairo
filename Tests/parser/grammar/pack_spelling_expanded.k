// A pack is expanded with '...' after it (`Box<T...>`, `fn(T...)`). Written
// before it, it is one S107E with a fix-it that moves the '...', and the type
// is read as the expansion, also in an expression's generic arguments.
// Sema runs past exact repairs: with every fix-it applied the program
// type-checks except the expansion over a pattern (`Box<T>...`), not supported
// yet, which is the one error after the slips.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

struct <...T> Box {}
class <...T> Base {}
fn <...T> r1(...xs: T) -> Box<...T> { return Box<T...>() }
fn <...T> r2(...xs: T) -> Box<i32, ...T> { return Box<i32, T...>() }
class <...T> D1 derives Base<...T> {}
fn <...T> r3(...xs: T, cb: fn(...T)) {}
fn <...T> r4(...xs: T) { var b = Box<...T>() }
fn <...T> r5(...xs: T, cb: fn(...Box<T>)) {}

// CHECK: pack_spelling_expanded.k:11:31: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{11:31-11:34}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{11:35-11:35}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:12:36: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{12:36-12:39}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{12:40-12:40}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:13:30: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{13:30-13:33}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{13:34-13:34}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:14:31: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{14:31-14:34}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{14:35-14:35}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:15:38: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{15:38-15:41}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{15:42-15:42}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:16:31: error [S107E]: a pack is expanded with '...' after it: 'Box<T>...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{16:31-16:34}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_expanded.k":{16:40-16:40}:"..."
// CHECK-NEXT: pack_spelling_expanded.k:16:31: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NOT: {{error|warning}}
