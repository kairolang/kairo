// What the CMOS clock's registers mean, for register values QEMU's clock
// does not show: BCD and binary, 12 and 24 hours, a flat battery, a clock
// that is not there (all ones). And the calendar all file times and the
// wall clock go through, at its edges

import sys::handle
import sys::standin::calendar
import sys::standin::calendar::Civil
import sys::standin::clock
import sys::tty

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), line.bytes())
    } catch { }
}

fn show(const c: Civil) -> string {
    return f"{c.year}-{c.month}-{c.day} {c.hour}:{c.minute}:{c.second}"
}

// seconds, minutes, hours, day, month, year, century
fn rtc(const name: string, const r: [u8; 7], status_b: u8, status_d: u8) {
    var c = Civil()
    if !clock::rtc_civil(r, status_b, status_d, &c) {
        say(f"{name}: none")
        return
    }

    say(
        f"{name}: {if calendar::civil_ns(c, 0) == null => string("out of range") else => show(c)}",
    )
}

fn valid(year: u32, month: u32, day: u32) -> bool {
    return calendar::civil_ns(Civil { year: year, month: month, day: day }, 0) != null
}

fn after(c: Civil, seconds: i64, zone: i32) -> string {
    var d = Civil()
    calendar::civil_of(
        (calendar::civil_ns(c, 0) ?? 0) + seconds * 1000000000,
        zone,
        &d,
    )

    return show(d)
}

fn main() -> i32 {
    rtc("bcd 24", [0x59, 0x58, 0x23, 0x31, 0x12, 0x27, 0x20], 0x02, 0x80)
    rtc("binary 24", [59, 58, 23, 31, 12, 27, 20], 0x06, 0x80)
    rtc("bcd 12 am", [0x00, 0x30, 0x12, 0x01, 0x01, 0x28, 0x20], 0x00, 0x80)
    rtc("bcd 12 pm", [0x00, 0x30, 0x92, 0x01, 0x01, 0x28, 0x20], 0x00, 0x80)
    rtc("bcd 11 pm", [0x00, 0x30, 0x91, 0x01, 0x01, 0x28, 0x20], 0x00, 0x80)
    rtc("binary 1 am", [0, 30, 1, 1, 1, 28, 20], 0x04, 0x80)
    rtc("binary 1 pm", [0, 30, 0x81, 1, 1, 28, 20], 0x04, 0x80)
    rtc("century 19", [0x00, 0x00, 0x00, 0x01, 0x01, 0x99, 0x19], 0x02, 0x80)
    rtc("century 21", [0x00, 0x00, 0x00, 0x28, 0x02, 0x00, 0x21], 0x02, 0x80)
    rtc("no century", [0x00, 0x00, 0x00, 0x01, 0x01, 0x27, 0xFF], 0x02, 0x80)
    rtc("flat battery", [0x00, 0x00, 0x00, 0x01, 0x01, 0x27, 0x20], 0x02, 0x00)
    rtc("hour 0 of 12", [0x00, 0x00, 0x00, 0x01, 0x01, 0x27, 0x20], 0x00, 0x80)
    rtc("no clock", [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], 0xFF, 0xFF)
    rtc("not bcd", [0x3A, 0x00, 0x00, 0x01, 0x01, 0x27, 0x20], 0x02, 0x80)
    rtc("month 0", [0x00, 0x00, 0x00, 0x01, 0x00, 0x27, 0x20], 0x02, 0x80)

    say(
        f"29 February 2027 {valid(2027, 2, 29)}, 2028 {valid(2028, 2, 29)}, 2100 {valid(2100, 2, 29)}, 2000 {valid(2000, 2, 29)}",
    )

    say(
        f"31 April {valid(2027, 4, 31)}, 31 December {valid(2027, 12, 31)}, month 13 {valid(2027, 13, 1)}",
    )

    say(
        after(
            Civil { year: 2027, month: 12, day: 31, hour: 23, minute: 59, second: 59 },
            1,
            0,
        ),
    )

    say(after(Civil { year: 2028, month: 2, day: 28, hour: 23 }, 3600, 0))
    say(after(Civil { year: 2028, month: 1, day: 1, hour: 2 }, 0, -300))
    say(after(Civil { year: 1970, month: 1, day: 1 }, -1, 0))
    const berlin = Civil { year: 2027, month: 1, day: 1, zone: 60 }
    say(after(berlin, 0, 0))
    say("decode done")
    return 0
}

// CHECK:      bcd 24: 2027-12-31 23:58:59
// CHECK-NEXT: binary 24: 2027-12-31 23:58:59
// CHECK-NEXT: bcd 12 am: 2028-1-1 0:30:0
// CHECK-NEXT: bcd 12 pm: 2028-1-1 12:30:0
// CHECK-NEXT: bcd 11 pm: 2028-1-1 23:30:0
// CHECK-NEXT: binary 1 am: 2028-1-1 1:30:0
// CHECK-NEXT: binary 1 pm: 2028-1-1 13:30:0
// CHECK-NEXT: century 19: 1999-1-1 0:0:0
// CHECK-NEXT: century 21: 2100-2-28 0:0:0
// CHECK-NEXT: no century: 2027-1-1 0:0:0
// CHECK-NEXT: flat battery: none
// CHECK-NEXT: hour 0 of 12: none
// CHECK-NEXT: no clock: none
// CHECK-NEXT: not bcd: out of range
// CHECK-NEXT: month 0: out of range
// CHECK-NEXT: 29 February 2027 false, 2028 true, 2100 false, 2000 true
// CHECK-NEXT: 31 April false, 31 December true, month 13 false
// CHECK-NEXT: 2028-1-1 0:0:0
// CHECK-NEXT: 2028-2-29 0:0:0
// CHECK-NEXT: 2027-12-31 21:0:0
// CHECK-NEXT: 1969-12-31 23:59:59
// CHECK-NEXT: 2026-12-31 23:0:0
// CHECK-NEXT: decode done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --until "decode done" | %FileCheck %s
