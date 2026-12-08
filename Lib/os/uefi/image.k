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
}
