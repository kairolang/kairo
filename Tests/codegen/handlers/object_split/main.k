// The handler's file and the program are compiled apart. The link finds the
// handler in the object or in an archive, with no -D, and so does a compile of
// the program that is given the object. A second handler in a source file beside
// it is refused by its symbol.

eval if defined!(SECOND) {
    @handler(crash)
    fn second(msg: *const u8, len: usize, code: i32) -> ! {
        while true {}
    }
}

fn main() -> i32 {
    crash!("boom")
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, llvm-ar
// RUN: rm -rf %t.d %t.h.o %t.m.o %t.h.a %t.o.exe %t.a.exe %t.s.exe %t.two.exe
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/handler.k -c --emit-scope=inputs -o %t.h.o --cache-dir %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.m.o --cache-dir %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.m.o %t.h.o --kairo-lib -o %t.o.exe --cache-dir %t.d
// RUN: { %t.o.exe 2>&1; echo "status $?"; } | %FileCheck %s
// RUN: %llvm-ar rcs %t.h.a %t.h.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.m.o %t.h.a --kairo-lib -o %t.a.exe --cache-dir %t.d
// RUN: { %t.a.exe 2>&1; echo "status $?"; } | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %t.h.o -o %t.s.exe --cache-dir %t.d
// RUN: { %t.s.exe 2>&1; echo "status $?"; } | %FileCheck %s
// CHECK: handler: {{.*}}boom
// CHECK-NEXT: status 7
// the scan for handlers skips an `eval if`, so SECOND comes with the define
// RUN: { env KAIRO_NO_CACHE=0 %kairo %s %t.h.o -DSECOND -D__KAIRO_CRASH_HANDLER_SET__ -o %t.two.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=TWO
// RUN: test ! -e %t.two.exe
// TWO: duplicate symbol: kairo_crash_handler
