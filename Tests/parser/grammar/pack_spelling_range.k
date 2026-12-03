// '..' is the range operator. Where a range cannot stand (a generic parameter
// or argument list, a parameter) it is read as the pack's '...': one S108E with
// a fix-it that writes '...' where it belongs.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

struct <...T> Box {}
fn <..T> d1() {}
fn <T..> d2() {}
fn <...T> d3(xs: ..T) {}
fn <...T> d4(xs: T..) {}
fn <...T> d5(xs..: T) {}
fn <...T> d6(..xs: T) {}
fn <...T> e1(...xs: T) -> Box<T..> {}
fn <...T> e2(...xs: T) -> Box<..T> {}
fn <...T> e3(...xs: T) { var b = Box<T..>() }

// CHECK: pack_spelling_range.k:7:5: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{7:5-7:7}:"..."
// CHECK-NEXT: pack_spelling_range.k:8:6: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{8:5-8:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{8:6-8:8}:""
// CHECK-NEXT: pack_spelling_range.k:9:18: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{9:14-9:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{9:18-9:20}:""
// CHECK-NEXT: pack_spelling_range.k:10:19: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{10:14-10:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{10:19-10:21}:""
// CHECK-NEXT: pack_spelling_range.k:11:16: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{11:14-11:14}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{11:16-11:18}:""
// CHECK-NEXT: pack_spelling_range.k:12:14: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{12:14-12:16}:"..."
// CHECK-NEXT: pack_spelling_range.k:13:32: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{13:32-13:34}:"..."
// CHECK-NEXT: pack_spelling_range.k:14:31: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{14:31-14:33}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{14:34-14:34}:"..."
// CHECK-NEXT: pack_spelling_range.k:15:39: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_range.k":{15:39-15:41}:"..."
// CHECK-NOT: {{error|warning}}
