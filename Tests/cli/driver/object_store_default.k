// Without --cache-dir the object cache keeps its store under the cache root
// ($KAIRO_CACHE_DIR here, a directory of the test's own), so a build reuses
// the library objects an earlier build stored: the same program again, then
// other programs, whose builtin units are the same objects. Empty.k after
// Hello.k checks that a builtin unit's key does not follow which modules the
// program imports. The library's units always compile under the library's
// interface PCH, whatever the program's size: Hello.k's cold build makes it,
// a build that reuses every library unit does not, and OsLinux.k, which
// imports 25 os modules, compiles those under it and reuses the builtin units.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/hello -v 2>&1 | %FileCheck %s --check-prefix=COLD
// COLD: incremental: compiling builtin::
// COLD: InterfacePCH: {{[0-9]+}} TU(s)
// COLD: linked {{.*}}hello
// RUN: test -d "$(echo %t.d/store/kairo-cache-v*)"
// RUN: rm -f %t.d/hello
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Hello.k -o %t.d/hello -v 2>&1 | %FileCheck %s --check-prefix=WARM --implicit-check-not='incremental: compiling' --implicit-check-not=InterfacePCH
// WARM: incremental: reused builtin::
// WARM: linked {{.*}}hello
// RUN: %t.d/hello | %FileCheck %s --check-prefix=OUT
// OUT: hello
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/Empty.k -o %t.d/empty -v 2>&1 | %FileCheck %s --check-prefix=OTHER --implicit-check-not='incremental: compiling builtin::'
// OTHER: incremental: reused builtin::
// OTHER: linked {{.*}}empty
// RUN: %t.d/empty
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/store %kairo %S/inputs/object_store/OsLinux.k -o %t.d/os -v 2>&1 | %FileCheck %s --check-prefix=OS --implicit-check-not='incremental: compiling builtin::'
// OS-DAG: incremental: reused builtin::
// OS-DAG: incremental: compiling kairo::os::
// OS: InterfacePCH: {{[0-9]+}} TU(s)
// OS: linked {{.*}}os
// RUN: %t.d/os
// RUN: rm -rf %t.d
