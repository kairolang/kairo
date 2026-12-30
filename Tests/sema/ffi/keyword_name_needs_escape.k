// A keyword written bare as the name after `::` says so and offers the `#`
// escape, in an expression, a type path and an import. The name is then read as
// meant, so no second error follows.

import cxx::std::atomic as Atomic

fn work() {}

fn expr() {
    var t = cxx::std::thread(work)
    var n = cxx::std::atomic<i32>(0)
}

fn type_path(t: cxx::std::thread) {}

// --- lit wiring ---
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: keyword_name_needs_escape.k:5:18: error [S046E]: 'atomic' is a Kairo keyword; a name spelled like it is written '#atomic'
// CHECK: fix-it:"{{.*}}":{5:18-5:18}:"#"
// CHECK: keyword_name_needs_escape.k:10:23: error [S054E]: 'thread' is a Kairo keyword; a name spelled like it is written '#thread'
// CHECK: fix-it:"{{.*}}":{10:23-10:23}:"#"
// CHECK: keyword_name_needs_escape.k:11:23: error [S054E]: 'atomic' is a Kairo keyword; a name spelled like it is written '#atomic'
// CHECK: fix-it:"{{.*}}":{11:23-11:23}:"#"
// CHECK: keyword_name_needs_escape.k:14:27: error [S053E]: 'thread' is a Kairo keyword; a name spelled like it is written '#thread'
// CHECK: fix-it:"{{.*}}":{14:27-14:27}:"#"
