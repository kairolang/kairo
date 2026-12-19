// --image=flat for 16-bit code: the file starts with a jump over its own
// size (bytes 3 to 6), for a loader that reads it in pieces. The code has
// a segment of its own, which holds 64 KiB at most: the legacy fs test's
// program (sys::fs with every operation, ../../sys/legacy_fs/inputs/fs_ops.k)
// has more and does not link. The zero-initialized statics lie under the
// stack, below the image, and must leave it 8 KiB.

static counter: [u32; 4]
static answer:  u32      = 0x4B41524F

eval if defined!(BIG_BSS) {
    static hoard: [u8; 24000]
}

fn main() -> i32 {
    counter[1] = answer
    eval if defined!(BIG_BSS) {
        hoard[100] = 1
    }

    return counter[1] as i32
}

// a bare no-OS build has no runtime to supply the crash path (SC392E)
@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// HEAD: e90400 True
// VALUE: 4f 52 41 4b
// BSS: error [L002E]: 16-bit code's zero-initialized statics leave less than 8 KiB of stack under the image
// CODE: error [L002E]: 16-bit code holds at most 64 KiB of code: one real-mode segment

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.img %t.bss %t.big %t.sys
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=flat -o %t.img
// RUN: python3 -c "import sys; d = open(sys.argv[1], 'rb').read(); print(d[:3].hex(), int.from_bytes(d[3:7], 'little') == len(d))" %t.img | %FileCheck %s --check-prefix=HEAD
// RUN: od -An -v -tx1 %t.img | %FileCheck %s --check-prefix=VALUE
// RUN: { %kairo %s -DBIG_BSS --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --image=flat -o %t.bss 2>&1 || true; } | %FileCheck %s --check-prefix=BSS
// RUN: test ! -e %t.bss
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --sys-dir %t.sys %S/../../sys/legacy_fs/inputs/fs_ops.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.big 2>&1 || true; } | %FileCheck %s --check-prefix=CODE
// RUN: test ! -e %t.big
