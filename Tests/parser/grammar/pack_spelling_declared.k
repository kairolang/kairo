// A pack is declared with '...' before its name (`<...T>`, `...xs: T`).
// The other order is one S106E with a fix-it that moves the '...', and the
// declaration is read as the fixed spelling: nothing after it cascades.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn <T...> f1() {}
struct <T...> S1 {}
class <A, T...> C1 {}
enum <T...> E1 { V }
interface <T...> I1 {}
type <T...> Al1 = S1<T...>
extend <T...> S1<T...> {}
fn <...T> f2(xs: T...) {}
fn <...T> f3(xs: ...T) {}
fn <...T> f4(xs...: T) {}
fn <...T> f5(const xs: ...T, n: i32) {}
fn <...T> f6() { var g = fn (xs: ...T) {} }

// CHECK: pack_spelling_declared.k:6:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{6:5-6:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{6:6-6:9}:""
// CHECK-NEXT: pack_spelling_declared.k:7:10: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{7:9-7:9}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{7:10-7:13}:""
// CHECK-NEXT: pack_spelling_declared.k:8:12: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{8:11-8:11}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{8:12-8:15}:""
// CHECK-NEXT: pack_spelling_declared.k:9:8: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{9:7-9:7}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{9:8-9:11}:""
// CHECK-NEXT: pack_spelling_declared.k:10:13: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{10:12-10:12}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{10:13-10:16}:""
// CHECK-NEXT: pack_spelling_declared.k:11:8: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{11:7-11:7}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{11:8-11:11}:""
// CHECK-NEXT: pack_spelling_declared.k:12:10: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{12:9-12:9}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{12:10-12:13}:""
// CHECK-NEXT: pack_spelling_declared.k:13:19: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{13:14-13:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{13:19-13:22}:""
// CHECK-NEXT: pack_spelling_declared.k:14:18: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{14:14-14:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{14:18-14:21}:""
// CHECK-NEXT: pack_spelling_declared.k:15:16: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{15:14-15:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{15:16-15:19}:""
// CHECK-NEXT: pack_spelling_declared.k:16:24: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{16:20-16:20}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{16:24-16:27}:""
// CHECK-NEXT: pack_spelling_declared.k:17:34: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{17:30-17:30}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_declared.k":{17:34-17:37}:""
// CHECK-NOT: {{error|warning}}
