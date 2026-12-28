// The index of the files that pin a module path (Resolution/ImportIndex.k),
// through its own Test(): after every one of a run of random edits (writes,
// renames, deletions, links, permissions, an edit that keeps size and time) an
// index without a store, one read from the store and one kept in memory name
// the same files, also when the stored bytes are damaged, and when several
// indexes write one store at once.

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit ImportIndex | %FileCheck %s
// CHECK-NOT: {{^}}FAIL
// CHECK: ok ImportIndex
