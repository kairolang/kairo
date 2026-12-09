// sys::watch's separation on the tiers with no OS (SYSGEN-4 R3 and R9): a
// program that uses sys::fs and never imports sys::watch links none of the
// stand-in. Its objects (UEFI) and its image (legacy BIOS) hold one hook
// static of sys::handle and the empty function its null case calls, and no
// path map, journal or watch code: every open, close and change pays one
// load of that hook and one branch. sys::watch sets the hook at start-up,
// so only a program that imports it tracks its handles. No generated
// module imports watch. The hook is a plain function pointer: handle's
// object has no start-up or exit code for it. Optimized, an open loads the
// hook once on each of its two paths (the file may be made, or not) and
// compares it with null; a close loads it once and compares it once.

import sys::fs
import sys::handle
import sys::os_str::*

eval if defined!(__UEFI__) {
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

fn work() -> i32 {
    try {
        var h = fs::open(OsStr::of("/a.txt"), fs::OpenOptions { write: true, create: true, truncate: true })
        handle::write(h.raw(), OsStr::of("x").bytes())
        fs::set_len(h.raw(), 0)
        handle::close(h)
        fs::create_dir(OsStr::of("/d"), 0o777)
        fs::rename(OsStr::of("/a.txt"), OsStr::of("/d/b.txt"), false)
        fs::remove_file(OsStr::of("/d/b.txt"))
    } catch {
    }

    return 0
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        work()
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        return work()
    }
}

// CHECK-NOT: kairo::sys::watch
// CHECK-NOT: {{sw_|track}}
// CHECK: kairo::sys::handle::watch_hook
// CHECK-NOT: kairo::sys::watch
// CHECK-NOT: {{sw_|track}}

// OPEN: watch_hook
// OPEN-NEXT: movq (%rax), %[[A:[a-z0-9]+]]
// OPEN-NEXT: testq %[[A]], %[[A]]
// OPEN: watch_hook
// OPEN-NEXT: movq (%rax), %[[B:[a-z0-9]+]]
// OPEN-NEXT: testq %[[B]], %[[B]]
// OPEN-NOT: watch_hook

// CLOSE: movq (%rip), %[[R:[a-z0-9]+]]
// CLOSE-NEXT: watch_hook
// CLOSE-NEXT: testq %[[R]], %[[R]]
// CLOSE-NOT: watch_hook

// INIT-NOT: {{global_var_init|_GLOBAL__sub|atexit|__dtor}}
// INIT: B {{.*}}watch_hook
// INIT-NOT: {{global_var_init|_GLOBAL__sub|atexit|__dtor}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, llvm-nm, llvm-objdump, sysroot-x86_64-uefi
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s --target=x86_64-unknown-uefi --save-temps -o %t/fs.efi
// RUN: find %t/fs.efi.kobj -name '*.o' -exec %nm -C {} + | sort -u | %FileCheck %s
// RUN: %kairo --sys-dir %t/sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t/fs.elf
// RUN: %nm -C %t/fs.elf | %FileCheck %s
// RUN: not grep -l "import module::watch" %t/sys/*.k %t/sys/standin/*.k
// RUN: %kairo --sys-dir %t/sys %s -O2 --target=x86_64-unknown-uefi --save-temps -o %t/o2.efi
// RUN: %nm %t/o2.efi.kobj/kairo/sys/handle.o | %FileCheck --check-prefix=INIT %s
// RUN: %objdump -d -r --no-show-raw-insn %t/o2.efi.kobj/kairo/sys/fs.o | awk '/<_ZN5kairo3sys2fs12open_at_uefi/{f=1} f&&/^$/{f=0} f' | %FileCheck --check-prefix=OPEN %s
// RUN: %objdump -d -r --no-show-raw-insn %t/o2.efi.kobj/kairo/sys/handle.o | awk '/<_ZN5kairo3sys6handle14close_raw_else/{f=1} f&&/^$/{f=0} f' | %FileCheck --check-prefix=CLOSE %s
