// The files a link names in raw linker words are asked what they call as inputs
// are: an object, an archive under --whole-archive, a thin archive that `-l`
// finds, whose members are other files. So are those that a file of words or a
// linker script names, and one that another script includes, which the driver does
// not read: the linker is offered the runtime then.

fn main() { }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/thin %t.d/words
// RUN: %kairo %S/inputs/dash_l_panics.k -c --emit-scope=inputs -o %t.d/panics.o --cache-dir %t.d/c
// RUN: %llvm-ar rcs %t.d/words/libpanics.a %t.d/panics.o
// RUN: %llvm-ar rcsT %t.d/thin/libpanics.a %t.d/panics.o
// RUN: head -c 8 %t.d/thin/libpanics.a | grep thin
// DEFINE: %{link} = env KAIRO_NO_CACHE=0 %kcc %S/inputs/dash_l_plain_main.c -o %t.d/a.exe
// RUN: rm -f %t.d/a.exe && %{link} -Wl,%t.d/panics.o && %t.d/a.exe
// RUN: rm -f %t.d/a.exe && %{link} -Xlinker %t.d/panics.o && %t.d/a.exe
// RUN: rm -f %t.d/a.exe && %{link} -Wl,--whole-archive,%t.d/words/libpanics.a,--no-whole-archive && %t.d/a.exe
// RUN: rm -f %t.d/a.exe && %{link} -Wl,-L%t.d/words,-lpanics && %t.d/a.exe
// RUN: rm -f %t.d/a.exe && %{link} -Wl,--library-path,%t.d/words,--library,panics && %t.d/a.exe
// RUN: rm -f %t.d/a.exe && %{link} -L %t.d/thin -lpanics && %t.d/a.exe
// RUN: echo '%t.d/panics.o' > %t.d/words/list
// RUN: rm -f %t.d/a.exe && %{link} -Wl,@%t.d/words/list && %t.d/a.exe
// RUN: echo 'INPUT(%t.d/panics.o)' > %t.d/words/script.ld
// RUN: rm -f %t.d/a.exe && %{link} -Wl,%t.d/words/script.ld && %t.d/a.exe
// RUN: echo 'INCLUDE %t.d/words/script.ld' > %t.d/words/outer.ld
// RUN: rm -f %t.d/a.exe && %{link} -Wl,%t.d/words/outer.ld && %t.d/a.exe
//
// Nothing here is Kairo's: no file of the runtime is compiled, though
// --remap-inputs leaves open which library `-l` finds, and a word that starts with
// `@` names no file.
// RUN: %kcc -c %S/inputs/dash_l_plain.c -o %t.d/plain.o
// RUN: %llvm-ar rcs %t.d/words/libplain.a %t.d/plain.o
// RUN: rm -f %t.d/a.exe && env KAIRO_CACHE_DIR=%t.d/cache %{link} -L %t.d/words -Wl,--remap-inputs=none=none -lplain -Wl,-rpath,@none/lib && %t.d/a.exe
// RUN: mkdir -p %t.d/cache && find %t.d/cache -name '*.o' | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: {{check_fail|panic_sites|stack_limit|crash}}
