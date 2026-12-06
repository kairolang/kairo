// An ffi import with no `pub` or `prot` is the file's own: an importer of
// that file gets none of the header's names, qualified or through a
// wildcard. A visibility keyword before an ffi import belongs to the import
// and never to the declaration after it, so pubkos.k's `after` stays
// private.
import plainkos
import plainkos::*
import pubkos

fn qualified() -> i32 { return plainkos::kos::f() + plainkos::top() }
fn wildcard() -> i32 { return top() }
fn after_pub_ffi() -> i32 { return pubkos::after() }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: plain_not_reexported.k:10:42: error [R025E]: no member named 'kos' in module 'plainkos'
// CHECK-DAG: plain_not_reexported.k:10:63: error [R025E]: no member named 'top' in module 'plainkos'
// CHECK-DAG: plain_not_reexported.k:11:31: error [R020E]: use of undeclared identifier 'top'
// CHECK-DAG: plain_not_reexported.k:12:42: error [SC242E]: 'after' is private to its file
