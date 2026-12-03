// '..' is the range operator. Where a range cannot stand (a generic parameter
// or argument list, a parameter) it is read as the pack's '...': one S108E with
// a fix-it that writes '...' where it belongs.
// With every fix-it applied the program type-checks, and Sema runs past exact
// repairs, so the slips are the only diagnostics.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

struct <...T> Box {}
fn <..T> d1() {}
fn <T..> d2() {}
fn <...T> d3(xs: ..T) {}
fn <...T> d4(xs: T..) {}
fn <...T> d5(xs..: T) {}
fn <...T> d6(..xs: T) {}
fn <...T> e1(...xs: T) -> Box<T..> { return Box<T...>() }
fn <...T> e2(...xs: T) -> Box<..T> { return Box<T...>() }
fn <...T> e3(...xs: T) { var b = Box<T..>() }

// CHECK: pack_spelling_range.k:9:5: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{9:5-9:7}:"..."
// CHECK-NEXT: pack_spelling_range.k:10:6: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{10:5-10:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{10:6-10:8}:""
// CHECK-NEXT: pack_spelling_range.k:11:18: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{11:14-11:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{11:18-11:20}:""
// CHECK-NEXT: pack_spelling_range.k:12:19: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{12:14-12:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{12:19-12:21}:""
// CHECK-NEXT: pack_spelling_range.k:13:16: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{13:14-13:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{13:16-13:18}:""
// CHECK-NEXT: pack_spelling_range.k:14:14: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{14:14-14:16}:"..."
// CHECK-NEXT: pack_spelling_range.k:15:32: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{15:32-15:34}:"..."
// CHECK-NEXT: pack_spelling_range.k:16:31: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{16:31-16:33}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{16:34-16:34}:"..."
// CHECK-NEXT: pack_spelling_range.k:17:39: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{17:39-17:41}:"..."
// CHECK-NOT: {{error|warning}}
