// Search directories that lie in one another have one answer for a pinned
// path, whichever of them the importing file is in: the files that pin it
// below the outermost.
//
//   geo/circle.k, src/geo/square.k   pin `shapes`
//   main.k, src/user.k, geo/near.k   import it and use both halves

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/geo %t.d/src/geo
// RUN: printf 'module shapes\n\npub fn circle() -> i32 { return 1 }\n' > %t.d/geo/circle.k
// RUN: printf 'module shapes\n\npub fn square() -> i32 { return 1 }\n' > %t.d/src/geo/square.k
// RUN: printf 'import shapes\n\nfn main() -> i32 { return shapes::circle() - shapes::square() }\n' > %t.d/main.k
// RUN: cp %t.d/main.k %t.d/src/user.k && cp %t.d/main.k %t.d/geo/near.k
//
// RUN: cd %t.d && %kairo main.k --type-check-only
// RUN: cd %t.d && %kairo main.k -I src --type-check-only
// RUN: cd %t.d && %kairo src/user.k -I src --type-check-only
// RUN: cd %t.d && %kairo geo/near.k -I src --type-check-only
// RUN: cd %t.d && %kairo geo/near.k -I geo --type-check-only
// RUN: cd %t.d && %kairo src/user.k -I geo -I src --type-check-only
