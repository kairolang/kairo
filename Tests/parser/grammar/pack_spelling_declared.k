// A pack is declared with '...' before its name (`<...T>`, `...xs: T`).
// The other order is one S106E with a fix-it that moves the '...', and the
// declaration is read as the fixed spelling: nothing after it cascades.
// With every fix-it applied the program type-checks, and Sema runs past exact
// repairs, so the slips are the only diagnostics.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn <T...> f1() {}
struct <T...> S1 {}
class <A, T...> C1 {}
enum <T...> E1 { V { x: T }... }
interface <T...> I1 { fn size(self) -> i32 }
type <T...> Al1 = S1<T...>
extend <T...> S1<T...> {}
fn <...T> f2(xs: T...) {}
fn <...T> f3(xs: ...T) {}
fn <...T> f4(xs...: T) {}
fn <...T> f5(const xs: ...T, n: i32) {}
fn <...T> f6() { var g = fn (xs: ...T) {} }

// CHECK: pack_spelling_declared.k:8:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{8:5-8:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{8:6-8:9}:""
// CHECK-NEXT: pack_spelling_declared.k:9:10: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{9:9-9:9}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{9:10-9:13}:""
// CHECK-NEXT: pack_spelling_declared.k:10:12: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{10:11-10:11}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{10:12-10:15}:""
// CHECK-NEXT: pack_spelling_declared.k:11:8: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{11:7-11:7}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{11:8-11:11}:""
// CHECK-NEXT: pack_spelling_declared.k:12:13: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{12:12-12:12}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{12:13-12:16}:""
// CHECK-NEXT: pack_spelling_declared.k:13:8: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{13:7-13:7}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{13:8-13:11}:""
// CHECK-NEXT: pack_spelling_declared.k:14:10: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{14:9-14:9}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{14:10-14:13}:""
// CHECK-NEXT: pack_spelling_declared.k:15:19: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{15:14-15:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{15:19-15:22}:""
// CHECK-NEXT: pack_spelling_declared.k:16:18: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{16:14-16:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{16:18-16:21}:""
// CHECK-NEXT: pack_spelling_declared.k:17:16: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{17:14-17:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{17:16-17:19}:""
// CHECK-NEXT: pack_spelling_declared.k:18:24: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{18:20-18:20}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{18:24-18:27}:""
// CHECK-NEXT: pack_spelling_declared.k:19:34: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{19:30-19:30}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{19:34-19:37}:""
// CHECK-NOT: {{error|warning}}
