// A thread overruns its 64 KiB stack on a core UEFI's MP Services lent
// (no RUN line; threads_canary_smp_uefi.k builds it). -D picks the case:
//   AP      the thread first yields until it runs on a core other than the
//           boot core
//   YIELD   it overruns, then yields; main spins on the boot core, never
//           calling the scheduler
//   WAIT    it overruns, then sleeps; main waits in join
//   TWO     two threads overrun at once on two lent cores, then yield;
//           main spins until both run on lent cores, then waits in join
//           (a thread still on the boot core while main waits could keep
//           it: nothing moves a running thread to an idle lent core)
// The overrun's report comes from the boot core, once. The overrun writes
// every byte from the thread's first frame down to just under the canary,
// and stops there: the memory under the thread's block stays as it was,
// up to one frame. (../../legacy/inputs/threads_smp.c names the core,
// canary_smp.c fills a frame)

import sys::osthread
import sys::time

ffi "c" {
    fn threads_apic_id() -> u32
    fn canary_fill(p: unsafe *u8, n: usize, v: u32) -> u64
}

var boot_id: u32       = 0
var ready:   u32       = 0
var spun:    u64       = 0
var slots:   [u64; 4]

// Frames of 512 filled bytes down to `stop`: the canary sits 64 KiB
// under the thread's first frame, less what its entry used.
fn smash(stop: usize, n: u32) -> u64 {
    var buf: [u8; 512]
    const unsafe *p = unsafe &buf[0] as unsafe *u8
    var s = unsafe canary_fill(p, 512, n)
    if unsafe (p as usize) > stop {
        s += smash(stop, n + 1)
    }

    return s
}

fn overflow(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    eval if defined!(AP) {
        while unsafe threads_apic_id() == boot_id {
            osthread::yield_now()
        }
    }

    eval if defined!(WAIT) {
        __builtin_atomic_fetch_add(&ready, 1, MemoryOrder::SeqCst)
    }

    eval if defined!(TWO) {
        __builtin_atomic_fetch_add(&ready, 1, MemoryOrder::SeqCst)
        while __builtin_atomic_load(const &ready, MemoryOrder::SeqCst) < 2 { }
    }

    var top: u8 = 0
    const at = unsafe (&top as unsafe *u8) as usize
    slots[k] = smash(at - 65536, 0)
    eval if defined!(WAIT) {
        time::sleep_ns(5000000)
    } else {
        osthread::yield_now()
    }
}

fn run() {
    boot_id = unsafe threads_apic_id()
    try {
        var a = unsafe osthread::create(overflow, unsafe (1 as usize as unsafe *void), osthread::Options { stack_size: 65536 })
        eval if defined!(TWO) {
            var b = unsafe osthread::create(overflow, unsafe (2 as usize as unsafe *void), osthread::Options { stack_size: 65536 })
            while __builtin_atomic_load(const &ready, MemoryOrder::SeqCst) < 2 { }
            osthread::join(b)
        }

        eval if defined!(WAIT) {
            while __builtin_atomic_load(const &ready, MemoryOrder::SeqCst) < 1 { }
        }

        eval if defined!(YIELD) {
            while true {
                __builtin_atomic_fetch_add(&spun, 1, MemoryOrder::Relaxed)
            }
        }

        osthread::join(a)
    } catch {
        crash!("canary smp: create failed")
    }
}

eval if defined!(__UEFI__) {
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                        st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        run()
        return efi_base::EFI_SUCCESS
    }
}
