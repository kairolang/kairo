// The interface PCH's Sema agreement walk can find a call in a body whose
// file is no TU of the PCH: gen.k, an interface with no object of its own,
// reached by aaa's stream and z1's. Such a finding goes to one carrier per
// file, whose key names every TU that reaches the file. In the program's
// PCH the carrier is the entry, so aaa and bbb keep one key in both graphs
// and only z1 and z2, each its own program's, hold the walk.
//
// The library's PCH has no entry: the first library TU that reaches such a
// file carries it. std::iter's stream reaches builtin::base::ops, which has no
// object; std::iter carries it, and the builtin module, the first library TU
// by path, keeps the key a program without std::iter stored.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: clang
//
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/pch_walk_outside %t.d/s
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/z1.k -o %t.d/a -v -fsema-agreement --interface-pch=on --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=Z1
// Z1-DAG: incremental: compiling aaa (not cached)
// Z1-DAG: incremental: compiling bbb (not cached)
// Z1-DAG: incremental: compiling z1 (not cached)
// RUN: %t.d/a; test $? -eq 4
//
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/z2.k -o %t.d/b -v -fsema-agreement --interface-pch=on --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=Z2
// Z2-DAG: incremental: reused aaa
// Z2-DAG: incremental: reused bbb
// Z2-DAG: incremental: compiling z2 (not cached)
// RUN: %t.d/b
//
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/z1.k -o %t.d/a -v -fsema-agreement --interface-pch=on --cache-dir %t.d/c 2>&1 | %FileCheck %s --check-prefix=AGAIN
// AGAIN-DAG: incremental: reused aaa
// AGAIN-DAG: incremental: reused bbb
// AGAIN-DAG: incremental: reused z1
//
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %t.d/s/lib/h.k -o %t.d/h -fsema-agreement --cache-dir %t.d/l
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo %t.d/s/lib/hi.k -o %t.d/hi -v -fsema-agreement --cache-dir %t.d/l 2>&1 | %FileCheck %s --check-prefix=LIB
// LIB-DAG: incremental: reused builtin ({{[0-9a-f]+}})
// LIB-DAG: incremental: compiling kairo::std::iter (not cached)
// RUN: %t.d/hi | %FileCheck %s --check-prefix=OUT
// OUT: hello
