// A Kairo program with no check of its own beside a shared library whose check
// fails: it ends in the program's runtime, not in the library's handler, also
// when the link names the library in a file of linker words, a linker script or
// an object's `#pragma comment`. An archive's member that holds the function a
// failed check calls beside one of the program's gives the program that copy, and
// the function is not defined twice: the link takes the member for the other one,
// or the archive whole. An object between --start-lib and --end-lib is a member
// too, which the link need not take.

ffi "c" fn own_add(a: i32) -> i32
ffi "c" fn shared_at(i: usize) -> i32

fn main() -> i32 {
    return unsafe (own_add(0)) + unsafe (shared_at(5))
}

// CHECK-NOT: handler:
// CHECK: index 5 is out of bounds for length 3
// CHECK: status 134

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{link} = rm -f %t.d/app && env KAIRO_NO_CACHE=0 %kcc -o %t.d/app -Wl,-rpath,%t.d
// DEFINE: %{runs} = { %t.d/app; echo "status $?"; } 2>&1 | %FileCheck %s
// RUN: %kairo %S/inputs/dash_l_shared.k --shared -o %t.d/libshared.so --cache-dir %t.d/c
// RUN: %kairo %s -c --emit-scope=inputs -o %t.d/main.o --cache-dir %t.d/c
// RUN: printf 'int own_add(int a) { return a; }\n' > %t.d/own.c && %kcc -c %t.d/own.c -o %t.d/own.o
// RUN: %kcc -c %S/../../../Lib/rt/check_fail.c -o %t.d/check_fail.o
// RUN: %kcc -nostdlib -no-pie -Wl,-r %t.d/own.o %t.d/check_fail.o -o %t.d/full.o && %llvm-ar rcs %t.d/libfull.a %t.d/full.o
//
// The archive in a file of words: taken for own_add, and whole.
// RUN: echo '-L%t.d -lfull' > %t.d/used
// RUN: %{link} %t.d/main.o -Wl,@%t.d/used %t.d/libshared.so && %{runs}
// RUN: echo '-L "%t.d" --whole-archive -lfull --no-whole-archive' > %t.d/whole
// RUN: %{link} %t.d/main.o -Wl,@%t.d/whole %t.d/libshared.so && %{runs}
// RUN: %{link} %t.d/main.o -Wl,-L%t.d,--push-state,--whole-archive,-lfull,--pop-state %t.d/libshared.so && %{runs}
//
// The library in a file of words that another names.
// RUN: echo '%t.d/libshared.so' > %t.d/inner && echo '@%t.d/inner' > %t.d/outer
// RUN: %{link} %t.d/main.o %t.d/own.o -Wl,@%t.d/outer && %{runs}
//
// The library in a linker script that is an input.
// RUN: echo 'INPUT(libshared.so)' > %t.d/libscript.so
// RUN: %{link} %t.d/main.o %t.d/own.o %t.d/libscript.so && %{runs}
//
// The library in an object's list of libraries, also of an archive's member and
// in bitcode.
// RUN: printf '#pragma comment(lib, "shared")\nint own_add(int a) { return a; }\n' > %t.d/dep.c && %kcc -c %t.d/dep.c -o %t.d/dep.o
// RUN: %{link} %t.d/main.o %t.d/dep.o -L %t.d && %{runs}
// RUN: %llvm-ar rcs %t.d/dep.a %t.d/dep.o
// RUN: %{link} %t.d/main.o %t.d/dep.a -L %t.d && %{runs}
// RUN: %kcc -flto -c %t.d/dep.c -o %t.d/dep.bc.o && %llvm-ar rcs %t.d/dep.bc.a %t.d/dep.bc.o
// RUN: %{link} %t.d/main.o %t.d/dep.bc.o -L %t.d && %{runs}
// RUN: %{link} %t.d/main.o %t.d/dep.bc.a -L %t.d && %{runs}
//
// A damaged list in bitcode that another build of LLVM wrote: the linker makes
// the list anew.
// RUN: env LLVM_OVERRIDE_PRODUCER=other %kcc -flto -c %t.d/dep.c -o %t.d/other.o
// RUN: python3 %S/inputs/object_files.py damaged-libraries %t.d/offset.o %t.d/other.o offset
// RUN: %{link} %t.d/main.o %t.d/offset.o -L %t.d && %{runs}
// RUN: python3 %S/inputs/object_files.py damaged-libraries %t.d/size.o %t.d/other.o size
// RUN: %{link} %t.d/main.o %t.d/size.o -L %t.d && %{runs}
// RUN: python3 %S/inputs/object_files.py damaged-libraries %t.d/string.o %t.d/other.o string
// RUN: %{link} %t.d/main.o %t.d/string.o -L %t.d && %{runs}
//
// The function in an object that need not be linked.
// RUN: %{link} %t.d/main.o %t.d/own.o -Wl,--start-lib,%t.d/check_fail.o,--end-lib %t.d/libshared.so && %{runs}
