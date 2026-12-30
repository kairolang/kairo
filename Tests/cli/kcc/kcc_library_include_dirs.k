// The Kairo library is compiled on the line of the run that builds it, so a
// header in a directory of the user's takes the place of the one a library
// file includes. Each run links the library its own directories ask for,
// whichever run came first: kcc in one step, kcc on finished objects, and
// kairo --kairo-lib
import std::io

fn main() -> i32 {
    io::println("hello")
    io::flush()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// DEFINE: %{env} = cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c
// DEFINE: %{in} = %S/inputs/library_include_dirs
// RUN: rm -rf %t.d && mkdir -p %t.d/p1/inc %t.d/p2/inc
// The library of the runs with the directory is there first
// RUN: %{env} %kcc -std=c++23 -I%{in}/shadow %{in}/use.cc -o %t.d/a.exe
// RUN: %t.d/a.exe | %FileCheck %s --check-prefix=SHADOW
// RUN: %{env} %kairo --kairo-lib -I%{in}/shadow %s -o %t.d/b.exe
// RUN: %t.d/b.exe | %FileCheck %s --check-prefix=SHADOW
//
// RUN: %{env} %kcc -std=c++23 %{in}/use.cc -o %t.d/d.exe
// RUN: %t.d/d.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
// RUN: %{env} %kcc -std=c++23 -c %{in}/use.cc -o %t.d/use.o
// RUN: %{env} %kcc -c %{in}/say.k -o %t.d/say.o
// RUN: %{env} %kcc %t.d/use.o %t.d/say.o -o %t.d/e.exe
// RUN: %t.d/e.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
// RUN: %{env} %kairo -c --emit-scope=inputs %s -o %t.d/m.o
// RUN: %{env} %kairo --kairo-lib %t.d/m.o -o %t.d/f.exe
// RUN: %t.d/f.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
//
// The directory on the compile steps and not on the link: the link's words
// choose the library
// RUN: %{env} %kcc -std=c++23 -I%{in}/shadow -c %{in}/use.cc -o %t.d/use2.o
// RUN: %{env} %kcc -I%{in}/shadow -c %{in}/say.k -o %t.d/say2.o
// RUN: %{env} %kcc %t.d/use2.o %t.d/say2.o -o %t.d/g.exe
// RUN: %t.d/g.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
//
// Two libraries for each of the two compilers, and the same words again
// build none
// RUN: ls -d %t.d/c/lib/*/ | grep -c . | grep -x 4
//
// Two projects with the same relative words: each means its own directory
// RUN: cp %{in}/shadow/unistd.h %t.d/p1/inc
// RUN: %{env} env --chdir=p1 %kcc -Iinc %t.d/use.o %t.d/say.o -o %t.d/k.exe
// RUN: %t.d/k.exe | %FileCheck %s --check-prefix=SHADOW
// RUN: %{env} env --chdir=p2 %kcc -Iinc %t.d/use.o %t.d/say.o -o %t.d/l.exe
// RUN: %t.d/l.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
// RUN: %{env} env --chdir=p1 CPATH=inc %kcc %t.d/use.o %t.d/say.o -o %t.d/m.exe
// RUN: %t.d/m.exe | %FileCheck %s --check-prefix=SHADOW
// RUN: %{env} env --chdir=p2 CPATH=inc %kcc %t.d/use.o %t.d/say.o -o %t.d/n.exe
// RUN: %t.d/n.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
// RUN: touch %t.d/stamp
// RUN: %{env} %kcc -std=c++23 -I%{in}/shadow %{in}/use.cc -o %t.d/h.exe
// RUN: %t.d/h.exe | %FileCheck %s --check-prefix=SHADOW
// RUN: %{env} %kcc %t.d/use.o %t.d/say.o -o %t.d/i.exe
// RUN: %t.d/i.exe | %FileCheck %s --check-prefix=CLEAN --implicit-check-not=shadowed
// RUN: %{env} %kairo --kairo-lib -I%{in}/shadow %s -o %t.d/j.exe
// RUN: test -z "$(find %t.d/c/lib -name manifest -newer %t.d/stamp)"
// SHADOW: hello
// SHADOW: [shadowed]
// CLEAN: hello
// RUN: rm -rf %t.d
