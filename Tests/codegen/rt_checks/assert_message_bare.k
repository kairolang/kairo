// A failed `assert` with a run-time message calls rt/check_fail.c, so under
// the bare flags, where a compile of the program takes only the runtime files
// its code calls, that message alone brings the file into the link. With no
// builtin library the message is any type with `as_ptr` and `length`.
//
// %kairo_bin finds the runtime beside the compiler (every_tier_bare.k).

class Text {
    var p: *const u8
    var n: usize

    fn as_ptr(const self) -> *const u8 {
        return self.p
    }

    fn length(const self) -> usize {
        return self.n
    }
}

ffi "c" fn check(n: u32, why: Text) {
    assert n < 4, why
}

fn main() -> i32 {
    return 0
}

// with no os layer nothing else ends a crash
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// OBJ: U kairo_rt_assert_fail
// IMAGE: T kairo_rt_assert_fail

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{bare} = %kairo_bin --error-format=basic --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib -fno-exceptions
// RUN: %{bare} %s -c --emit-scope=inputs --cache-dir %t.d/c -o %t.d/main.o
// RUN: %nm %t.d/main.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=kairo_rt_crash
// RUN: %{bare} %s --no-crt --no-default-libs --cache-dir %t.d/l -o %t.d/a.elf
// RUN: %nm %t.d/a.elf | %FileCheck %s --check-prefix=IMAGE
