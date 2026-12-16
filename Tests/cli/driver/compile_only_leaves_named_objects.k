// A run that does not link and has no --cache-dir leaves the objects of the
// Kairo files the command line names, and nothing else. builtin, std, the
// runtime and an import the command line does not name are compiled into a
// directory the run removes: nothing a link could use, since it takes the
// library from --kairo-lib and an import from its own -c run. --cache-dir
// and --save-temps keep them all.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/cwd %t.d/o %t.d/ll %t.d/s %t.d/two %t.d/c %t.d/st
//
// -o names the one object: nothing else is left, in the working directory or beside it.
// RUN: cd %t.d/cwd && %kairo -c %S/inputs/compile_only_named/main.k -I %S/inputs/compile_only_named -o %t.d/o/main.o
// RUN: test -s %t.d/o/main.o
// RUN: test -z "$(find %t.d/cwd %t.d/o -mindepth 1 ! -name main.o)"
//
// The import has its own run, and the link takes the library from --kairo-lib.
// RUN: cd %t.d/cwd && %kairo -c %S/inputs/compile_only_named/m0.k -I %S/inputs/compile_only_named -o %t.d/o/m0.o
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
// RUN: cd %t.d/cwd && env KAIRO_NO_CACHE=0 %kairo %t.d/o/main.o %t.d/o/m0.o --kairo-lib -o %t.d/o/app
// RUN: %t.d/o/app; test $? -eq 42
//
// -S and --emit llvm-ir: the named file's output only.
// RUN: cd %t.d/cwd && %kairo -c --emit llvm-ir %S/inputs/compile_only_named/main.k -I %S/inputs/compile_only_named -o %t.d/ll/main.ll
// RUN: test -s %t.d/ll/main.ll
// RUN: test -z "$(find %t.d/ll -mindepth 1 ! -name main.ll)"
// RUN: cd %t.d/cwd && %kairo -S %S/inputs/compile_only_named/main.k -I %S/inputs/compile_only_named -o %t.d/s/main.s
// RUN: test -s %t.d/s/main.s
// RUN: test -z "$(find %t.d/s -mindepth 1 ! -name main.s)"
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
//
// Two files named, no -o: an object for each in the working directory, and no other.
// RUN: cd %t.d/two && %kairo -c %S/inputs/compile_only_named/main.k %S/inputs/compile_only_named/m0.k -I %S/inputs/compile_only_named
// RUN: test -s %t.d/two/main.o && test -s %t.d/two/m0.o
// RUN: test -z "$(find %t.d/two -mindepth 1 ! -name main.o ! -name m0.o)"
//
// --cache-dir keeps every object in it.
// RUN: cd %t.d/cwd && %kairo -c %S/inputs/compile_only_named/main.k -I %S/inputs/compile_only_named -o %t.d/c/main.o --cache-dir %t.d/c
// RUN: test -s %t.d/c/m0.o && test -s %t.d/c/builtin.o
//
// --save-temps keeps them under <output>.kobj, as a link does.
// RUN: cd %t.d/cwd && %kairo -c %S/inputs/compile_only_named/main.k -I %S/inputs/compile_only_named -o %t.d/st/main.o --save-temps
// RUN: test -s %t.d/st/main.o.kobj/m0.o && test -s %t.d/st/main.o.kobj/builtin.o
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
