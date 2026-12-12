// A library unit's object is the same in every program that imports it, so its
// key is too. Iter.k imports std::iter, whose `Copied` clause names `I::Target`
// of builtin::base::iter's `PointerItems`, an interface that derives Iterator.
// Finding that associated type reads base::iter's `derives` edge as base::iter
// resolved it; resolving it again from std::iter's scope would rewrite
// base::iter's tree with std::iter's imports and move its key with them. After
// Hello.k stored every builtin unit, Iter.k reuses all of them. A flag that
// changes the object (-O1) still moves the key.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/hello
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/builtin_key_std_iter/Iter.k -o %t.d/iter -v 2>&1 | %FileCheck %s --check-prefix=SAME --implicit-check-not='incremental: compiling builtin::'
// SAME-DAG: incremental: reused builtin::base::iter (
// SAME-DAG: incremental: compiling kairo::std::iter (not cached)
// SAME: linked {{.*}}iter
// RUN: %t.d/iter
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/builtin_key_std_iter/Iter.k -O1 -o %t.d/iter_o1 -v 2>&1 | %FileCheck %s --check-prefix=FLAG
// FLAG: incremental: compiling builtin::base::iter (not cached)
// FLAG: linked {{.*}}iter_o1
// RUN: %t.d/iter_o1
// RUN: rm -rf %t.d
