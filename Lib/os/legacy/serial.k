/// --- The Kairo Project ------------------- Lib/os/legacy/serial.k --- ///
///
///   os::legacy::serial: the first serial port (COM1) as the runtime's
///   console drives it, for output and for the bytes a terminal on the
///   other end types. Port I/O works in real, protected and long mode.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    ffi "c++" import "../include/legacy.hh" as c

    import os::arch::x86 as arch_x86

    /// COM1's I/O base.
    pub eval COM1: u16 = 0x3F8
    /// The line status register's bit for a received byte waiting.
    pub eval LSR_DATA_READY: u8 = 0x01

    /// Writes the `size` bytes at `msg` to COM1 and to port 0xE9 (QEMU's
    /// -debugcon), "\n" as "\r\n": the runtime's console. Its first call
    /// sets COM1 up (115200 baud, 8N1, FIFO on).
    pub inline fn say(msg: unsafe *const u8, size: usize) unsafe {
        c::os_x86_say(msg, size as c::os::bios_size)
    }

    /// The byte COM1 has received, or null when none waits. A machine with
    /// no COM1 reads 0xFF from every register: that is no byte either.
    pub fn read_byte() -> u8? {
        unsafe c::os_x86_say(&null, 0)
        const status = arch_x86::port_in8(COM1 + 5)
        if status == 0xFF || (status & LSR_DATA_READY) == 0 {
            return null
        }

        return arch_x86::port_in8(COM1)
    }
}
