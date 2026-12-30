// A C++ program that includes a Kairo file and links a Kairo shared library has
// the runtime from two places: the objects of its own run, and the cached Kairo
// library. The link has one of each file. So it is with one shared library and
// with two, by path and by `-l`, with a static library beside it, with a
// `@handler` in the included file or in the library, and for a Kairo `main`. The
// suite turns the caches off; here the library cache is on

fn main() { }

// OK: status 0
// OWN: own handler: index 7 is out of bounds for length 2
// OWN: status 5
// SIG: fault handler: 11
// SIG: status 4
// LIB-NOT: library handler:
// LIB: index 7 is out of bounds for length 2
// LIB: status 134

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{kcc} = env KAIRO_NO_CACHE=0 %kcc -std=c++23 -I %S/inputs/cached_runtime
// DEFINE: %{in} = %S/inputs/cached_runtime
// DEFINE: %{rpath} = -Wl,-rpath,%t.d
// DEFINE: %{run} = { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s
// RUN: %{kcc} -shared -fPIC %{in}/one.k -o %t.d/libone.so
// RUN: %{kcc} -shared -fPIC %{in}/two.k -o %t.d/libtwo.so
// RUN: %{kcc} -shared -fPIC %{in}/lib_handler.k -o %t.d/libhandler.so
// RUN: %{kcc} -c %{in}/part.k -o %t.d/part.o && %llvm-ar rcs %t.d/libpart.a %t.d/part.o

// RUN: %{kcc} %{in}/host.cc -L %t.d -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK
// RUN: rm %t.d/app && %{kcc} %{in}/host.cc %t.d/libone.so %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK
// RUN: rm %t.d/app && %{kcc} %{in}/host.cc -L %t.d -lone -ltwo %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK
// RUN: rm %t.d/app && %{kcc} -DPART %{in}/host.cc -L %t.d -lpart -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK
// RUN: rm %t.d/app && %{kcc} -DPART %{in}/host.cc -L %t.d -lpart -o %t.d/app
// RUN: %{run} --check-prefix=OK

// The program in two steps, and one whose own file is the library's too
// RUN: rm %t.d/app && %{kcc} -c %{in}/host.cc -o %t.d/host.o && %{kcc} -c %{in}/own.k -o %t.d/own.o && %{kcc} %t.d/host.o %t.d/own.o -L %t.d -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK
// RUN: rm %t.d/app && %{kcc} %{in}/same.cc -L %t.d -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK

// A handler of the program, for a crash and for a fault. One of the library does
// not take the checks of a program with a runtime of its own
// RUN: rm %t.d/app && %{kcc} -DHANDLER %{in}/host.cc -L %t.d -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OWN
// RUN: rm %t.d/app && %{kcc} -DSIGNAL %{in}/host.cc -L %t.d -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=SIG
// RUN: rm %t.d/app && %{kcc} %{in}/lib_host.cc -L %t.d -lhandler %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=LIB

// A Kairo `main`, through each driver
// RUN: rm %t.d/app && %{kcc} %{in}/kairo_main.k -L %t.d -lone %{rpath} -o %t.d/app
// RUN: %{run} --check-prefix=OK
// RUN: rm %t.d/app && env KAIRO_NO_CACHE=0 %kairo %{in}/kairo_main.k -L %t.d -l one --linker-arg=-rpath --linker-arg=%t.d -o %t.d/app
// RUN: %{run} --check-prefix=OK
