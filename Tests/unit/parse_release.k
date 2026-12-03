// The tool API's release(), release_all() and reparse() over files Sema has
// checked (Tooling/ParseAPI.k), through its own Test().
//
// The build-wide stores (canonical types, instances, conformance rows) are
// keyed by declaration addresses. A release that resets a checked tree's
// arena in place, or frees it, hands those addresses to the file's next
// parse, and a new declaration then sits on the key of an old canonical
// type or instance. The test asks by address, so it needs no sanitizer:
//   - after a release no instance names the released tree
//   - every block of a released, checked tree stays allocated
//   - no arena of a released, checked tree is one a next parse fills
//   - no store names an address of a new, unchecked tree
//   - a file released and parsed again has the module path it was checked
//     under (the release takes its context, which held the path, out of the
//     table)
// and then the same instance checks two more entries against the files it
// kept: one clean, one with the error its text has.
//
// A released tree is a Kairo file's. The tree of the compiler's builtin
// names, which the first check adds to the table, is an imported header's:
// release() refuses it, and it is in the table before and after a release
// of everything.
//
// A graph that was only parsed is keyed by nothing: its Parsing release
// resets the tree in place and keeps nothing, and release_all returns.

// --- lit wiring -----------------------------------------------------------
// RUN: %kunit ParseRelease | %FileCheck %s
// CHECK-NOT: {{^}}FAIL
// CHECK: ok ParseRelease
