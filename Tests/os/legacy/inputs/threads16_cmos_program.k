// The CMOS register the boot core selected stays selected while the other
// cores start (no RUN line; threads16_cmos_run.k builds it). Register 32h is
// the century, 20h in BCD; a start that selects a register of its own leaves
// another one to read.

import os::arch::x86 as arch_x86
import os::legacy::cmos
import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn os_thread_cores() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn nothing(arg: unsafe *void) { }

fn main() -> i32 {
    const century = cmos::read(cmos::REG_CENTURY)
    arch_x86::port_out8(cmos::INDEX_PORT, cmos::NMI_DISABLE | cmos::REG_CENTURY)
    try {
        // the first thread starts the cores
        var t = unsafe osthread::create(nothing, &null, osthread::Options {})
        const after = arch_x86::port_in8(cmos::DATA_PORT)
        osthread::join(t)
        say(f"cmos: {unsafe os_thread_cores()} cores, century {century}, after the start {after}")
    } catch {
        say("cmos: create failed")
    }

    say("cmos: done")
    return 0
}
