/// --- The Kairo Project ----------------------- Lib/os/uefi/image.k --- ///
///
///   os::uefi::image: what firmware handed this image when it started it.
///
///   The start code keeps the image handle and the system table before it
///   runs static constructors and efi_main, so any function can reach the
///   console, the boot services and the runtime services without having the
///   two arguments passed down to it. A program that names its own entry
///   (--entry) has no start code, and both come back null.
///
///   exit_boot_services ends boot services the way the runtime's heap
///   expects: a program that calls ExitBootServices itself leaves the heap
///   asking for pages from boot services that are gone.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__UEFI__) {
    ffi "c++" import "../include/uefi.hh" as c

    /// The handle of this image, as firmware passed it to the entry.
    pub fn image_handle() -> c::EFI_HANDLE {
        return c::os::image_handle()
    }

    /// The system table. After ExitBootServices its console and boot
    /// services fields are null; the runtime services stay.
    pub fn system_table() -> unsafe *c::EFI_SYSTEM_TABLE {
        return c::os::system_table()
    }

    /// Ends boot services: takes the memory map, calls ExitBootServices
    /// with its key (again with a fresh map when firmware changed it in
    /// between), and gives every EfiConventionalMemory range of the map to
    /// the heap. From then on the program owns the machine: the console and
    /// the boot services are gone, the heap grows no more, a crash writes to
    /// the serial port (on x86) and halts, and the runtime services stay.
    ///
    /// Returns EFI_SUCCESS, also when boot services already ended, or the
    /// firmware's error, with boot services still running.
    pub fn exit_boot_services() -> c::EFI_STATUS {
        return c::os::exit_boot_services()
    }

    /// Runs `f(arg)` where firmware may be called: from a thread other than
    /// main, on the firmware gate's stack of 128 KiB (what UEFI gives an
    /// application; a thread's own may be 64 KiB), one such call at a time;
    /// from main, directly. Every call into Boot Services, Runtime Services
    /// or a protocol from code that may run on a thread goes through it.
    pub fn firmware_call(f: unsafe fn(unsafe *void), arg: unsafe *void) unsafe {
        c::os::firmware_call(f, arg)
    }
}
