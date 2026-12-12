// Shared by the core-start run tests (no RUN line): 16 threads each do 50
// rounds of work and note the core they ran on, as the processor names it
// (inputs/threads_smp.c); then the main thread prints how many cores ran
// some, and "cores: done". The cores the machine has are not all fit to run
// threads:
//   -DXSAVE   turns XSAVE on first on the boot core (inputs/threads_xsave.c),
//             so another core must have XSAVE and the boot core's XCR0 bits
//   -DXAPIC   puts the boot core's local APIC in xAPIC mode
//             (inputs/threads_x2apic.c), where an APIC id above 254 cannot
//             be the destination of an IPI

import sys::error::*
import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
}

eval if defined!(XSAVE) {
    ffi "c" {
        fn threads_enable_xsave() -> i32
    }
}

eval if defined!(XAPIC) {
    ffi "c" {
        fn threads_leave_x2apic() -> i32
    }
}

var seen: [u32; 512]
var work: u32 = 0

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn spin(arg: unsafe *void) {
    for var r: u32 = 0; r < 50; ++r {
        const id = unsafe threads_apic_id()
        if id < 512 {
            __builtin_atomic_fetch_add(&seen[id as usize], 1, MemoryOrder::Relaxed)
        }

        for var j: u32 = 0; j < 2000; ++j {
            __builtin_atomic_fetch_add(&work, 1, MemoryOrder::Relaxed)
        }
    }
}

fn run() panic(SpawnError!) {
    eval if defined!(XAPIC) {
        say(f"cores: x2apic was on {unsafe threads_leave_x2apic()}")
    }

    eval if defined!(XSAVE) {
        say(f"cores: xsave {unsafe threads_enable_xsave()}")
    }

    var ts: [osthread::Thread]
    for var k: usize = 0; k < 16; ++k {
        ts.push(unsafe osthread::create(spin, &null, osthread::Options {}))
    }

    while ts.size() > 0 {
        var t? = ts.pop()
        if t != null {
            osthread::join(t)
        }
    }

    var n: u32 = 0
    for var i: usize = 0; i < 512; ++i {
        if __builtin_atomic_load(const &seen[i], MemoryOrder::Relaxed) != 0 {
            n += 1
        }
    }

    say(f"cores: ran on {n}, work {__builtin_atomic_load(const &work, MemoryOrder::Relaxed)}")
}

fn main() -> i32 {
    try {
        run()
    } catch {
        say("cores: create failed")
    }

    say("cores: done")
    return 0
}
