// A Kairo shared library named in a raw linker word stands ahead of every input
// and holds a runtime of its own. The program's still installs the fault
// handlers, for its `@handler(signal)`: rt/crash.c's object is an object of the
// link then, and none when a relocatable input brings the file. A library that is
// an input does not serve the program either, with an archive behind it that
// holds the same file. An archive of that file built by itself installs no fault
// handlers, so it does not serve the program from any place. The link takes the
// file once: when an object or an archive's member among the raw words calls into
// that archive, or an object of the link holds the file, the program gets that
// copy.

fn main() { }

// CHECK: signal handler: 11
// CHECK-NEXT: status 8
// ENDS: status 5
// PLAN: {{ld.lld .*[^b] '<kairo-library>/crash\.o' .*main\.o}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, llvm-ar, system-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{kcc} = env KAIRO_NO_CACHE=0 %kcc
// DEFINE: %{runs} = { %t.d/a.exe; echo "status $?"; } 2>&1
// RUN: printf 'ffi "c" {\n    pub fn lib_add(a: i32, b: i32) -> i32 {\n        if a == 12345 { crash!("lib") }\n        return a + b\n    }\n}\n' > %t.d/lib.k
// RUN: %kairo %t.d/lib.k --shared -o %t.d/libk.so --cache-dir %t.d/c
// RUN: %kairo %S/object_shared_library_run.k -c --emit-scope=inputs -o %t.d/main.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/main.o --kairo-lib --linker-arg=%t.d/libk.so -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/a.exe && %{kcc} %t.d/main.o -Wl,%t.d/libk.so -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: %{kcc} '-###' %t.d/main.o -Wl,%t.d/libk.so 2>&1 | %FileCheck %s --check-prefix=PLAN
// RUN: %{kcc} -nostdlib -no-pie -Wl,-r %t.d/main.o -o %t.d/main.r.o
// RUN: rm %t.d/a.exe && %{kcc} %t.d/main.r.o %t.d/libk.so -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: %kcc -c %S/../../../Lib/rt/crash.c -o %t.d/crash.o && %llvm-ar rcs %t.d/crash.a %t.d/crash.o
// RUN: rm %t.d/a.exe && %{kcc} %t.d/main.o %t.d/libk.so %t.d/crash.a -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/a.exe && %{kcc} %t.d/main.o -Wl,%t.d/crash.a,%t.d/libk.so -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/a.exe && %{kcc} %t.d/main.o -Wl,%t.d/libk.so,%t.d/crash.a -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: rm %t.d/a.exe && %{kcc} %t.d/crash.a %t.d/main.o %t.d/libk.so -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
// RUN: printf 'int lib_add(int a, int b) { return a + b; }\n' > %t.d/add.c && %kcc -c %t.d/add.c -o %t.d/add.o
// RUN: rm %t.d/a.exe && %{kcc} %t.d/crash.a %t.d/main.o %t.d/add.o -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
//
// The runtime's checks, an object of the link beside a library, call into the
// archive too.
// RUN: rm %t.d/a.exe && %{kcc} -Wl,%t.d/crash.a %t.d/main.o %t.d/libk.so -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s
//
// The file is in the link already.
// RUN: printf '@handler(signal)\nfn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {\n    while true { }\n}\nfn main() -> i32 {\n    return 5\n}\n' > %t.d/five.k
// RUN: printf 'ffi "c" {\n    pub fn div_two(a: i32, b: i32) -> i32 {\n        return a / b\n    }\n}\n' > %t.d/div.k
// RUN: %kairo %t.d/five.k -c --emit-scope=inputs -o %t.d/five.o --cache-dir %t.d/c
// RUN: %kairo %t.d/div.k -c --emit-scope=inputs -o %t.d/div.o --cache-dir %t.d/c
// RUN: rm %t.d/a.exe && %{kcc} %t.d/five.o -Wl,%t.d/div.o,%t.d/crash.a -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s --check-prefix=ENDS
// RUN: %kcc -nostdlib -no-pie -Wl,-r %t.d/add.o %t.d/crash.o -o %t.d/plus.o
// RUN: rm %t.d/a.exe && %{kcc} %t.d/crash.a %t.d/plus.o %t.d/five.o -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s --check-prefix=ENDS
//
// A member that an object among the raw words takes calls into the archive.
// RUN: printf 'int div_two(int a, int b);\nint user_two(void) { return div_two(10, 2); }\n' > %t.d/user.c && %kcc -c %t.d/user.c -o %t.d/user.o
// RUN: %llvm-ar rcs %t.d/libdiv.a %t.d/div.o
// RUN: rm %t.d/a.exe && %{kcc} %t.d/five.o -Wl,%t.d/user.o,%t.d/libdiv.a,%t.d/crash.a -o %t.d/a.exe
// RUN: %{runs} | %FileCheck %s --check-prefix=ENDS
