// A --freestanding BIOS program's own @handler(crash) replaces the os layer's
// default: the crash reaches it with the message and exit code 134, and
// nothing else prints. The handler writes through the os layer's serial
// writer (Lib/os/include/x86_rt.c), which the link still takes.

ffi "c" fn os_x86_say(msg: unsafe *const u8, len: usize)

static tag: [u8; 6] = ['m' as u8, 'i' as u8, 'n' as u8, 'e' as u8, ':' as u8, ' ' as u8]
static ok: [u8; 9] = [' ' as u8, 'c' as u8, 'o' as u8, 'd' as u8, 'e' as u8, ' ' as u8, '1' as u8, '3' as u8, '4' as u8]

fn say(msg: *const u8, len: usize) {
    unsafe os_x86_say(msg as unsafe *const u8, len)
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    say(const &tag[0], 6)
    say(msg, len)
    if code == 134 {
        say(const &ok[0], 9)
    }

    while true {}
}

fn pick(i: usize) -> u8 {
    var a: [u8; 2] = [1, 2]
    return a[i]
}

fn main() -> i32 {
    return pick(5)
}

// QUIET-NOT: {{warning|error}}
// CHECK-NOT: {{^}}index 5
// CHECK: mine: index 5 is out of bounds for length 2 code 134

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.s1 %t.s2
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=flat -o %t.s2 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "code 134" | %FileCheck %s
