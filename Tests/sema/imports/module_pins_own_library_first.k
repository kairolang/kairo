// A file of a library that no search directory registers imports its own
// library's files before a file pinned elsewhere in the working directory, as
// a file of a registered library does.
//
//   deep/lib/geo/module.k   module geo
//   deep/lib/geo/shapes.k   the library's `shapes`
//   deep/lib/geo/user.k     import shapes
//   other/x.k               pins `shapes` in the working directory

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/deep/lib/geo %t.d/other
// RUN: printf 'module geo\n' > %t.d/deep/lib/geo/module.k
// RUN: printf 'pub fn area() -> i32 { return 40 }\n' > %t.d/deep/lib/geo/shapes.k
// RUN: printf 'import shapes\n\npub fn twice() -> i32 { return shapes::area() * 2 }\n' > %t.d/deep/lib/geo/user.k
// RUN: printf 'module shapes\n\npub fn other() -> i32 { return 1 }\n' > %t.d/other/x.k
// RUN: cd %t.d && %kairo deep/lib/geo/user.k --type-check-only
