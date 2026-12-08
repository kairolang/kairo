// Every BIOS area of os::legacy imports and type-checks on the three x86
// targets with no OS: the constants and structures everywhere, the calls
// where the code is 32-bit x86. On a hosted target the areas declare nothing.

import os::legacy::int10
import os::legacy::int13
import os::legacy::int15
import os::legacy::int16
import os::legacy::int1a
import os::legacy::vbe
import os::legacy::bda

eval if defined!(__i386__) {
    fn calls() -> u32 {
        var e: int15::E820Entry
        var next: u32 = 0
        var vi: vbe::VbeInfoBlock
        var mi: vbe::ModeInfoBlock
        var dp: int13::DriveParameters
        var buf: [u8; 512]
        var unsafe *to = unsafe (unsafe &buf[0] as unsafe *void)
        unsafe {
            int10::set_mode(int10::MODE_TEXT_80X25)
            int10::teletype(int10::get_mode())
            int10::set_cursor(0, 1, 2)
            int10::get_cursor(0)
            vbe::get_info(unsafe &vi)
            vbe::get_mode_info(0x118, unsafe &mi)
            vbe::set_mode(0x118 | vbe::MODE_LINEAR)
            vbe::get_mode()
            var d = int13::boot_drive()
            int13::reset(d)
            int13::read_chs(d, 0, 0, 2, 1, to)
            int13::has_extensions(d)
            var p = int13::packet(1, 1, to)
            int13::read_ext(d, unsafe &p)
            int13::parameters(d)
            int13::ext_parameters(d, unsafe &dp)
            int15::e820(unsafe &e, unsafe &next)
            int15::ext_memory_kb()
            int15::memory_e801()
            int15::a20_enable()
            int15::a20_disable()
            int15::a20_status()
            int16::read_key()
            int16::peek_key()
            int16::shift_flags()
            int1a::ticks()
            int1a::rtc_time()
            int1a::rtc_date()
            int1a::pci_last_bus()
            int1a::pci_read_config(0, 0, 0)
            int15::apm_power_off()
        }

        return e.kind + mi.phys_base_ptr + dp.bytes_per_sector + vi.version
    }
}

fn main() -> i32 {
    var e: int15::E820Entry
    var mi: vbe::ModeInfoBlock
    var unsafe *b = unsafe bda::get()
    if int15::E820_USABLE != 1 || int15::E820_SMAP != 0x534D4150 { return 1 }
    if vbe::GET_MODE_INFO != 0x4F01 || vbe::STATUS_OK != 0x004F { return 2 }
    if int13::EXT_READ != 0x42 || int10::TELETYPE != 0x0E { return 3 }
    if int16::READ_KEY != 0 || int1a::PCI_SIGNATURE != 0x20494350 { return 4 }
    if bda::ADDRESS != 0x400 { return 5 }
    e.kind = int15::E820_RESERVED
    mi.bits_per_pixel = 32
    return unsafe b->video_columns
}

// HOSTED: error [R025E]: no type named 'E820Entry' in 'int15'

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --type-check-only 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding --type-check-only 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --type-check-only 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: rm -f %t.o && %kairo %s --target=i686-unknown-none-code16 --freestanding -c -o %t.o && test -s %t.o
// RUN: %if sysroot-x86_64-linux-musl %{ { %kairo %s --target=x86_64-linux-musl --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=HOSTED %}
// CLEAN-NOT: {{warning|error}}
