/* --- The Kairo Project ----------------------- Lib/os/include/uefi.hh --- *
 *
 *   The C++ side of os::uefi and of os::legacy's EFI 1.x areas: EDK2's
 *   Uefi.h with every protocol and GUID header (uefi_headers.hh), the
 *   constants a macro read cannot give (uefi_values.hh), the GUIDs as values
 *   (uefi_guids.hh), the image's own handle and system table as the start
 *   code keeps them (uefi_start.c), and the runtime's ExitBootServices
 *   (uefi_rt.c).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#ifdef __UEFI__

#include "Uefi.h"

#include "uefi_headers.hh"

#include "uefi_guids.hh"
#include "uefi_values.hh"

extern "C" {
extern void *os_uefi_image;
extern void *os_uefi_system_table;
UINTN        os_uefi_exit_boot_services(void) noexcept;
void         os_uefi_gate(void (*fn)(void *), void *arg) noexcept;
}

namespace os {

/* Null in an image that names its own entry: only the default start code
 * fills them in. */
inline EFI_HANDLE        image_handle() noexcept { return static_cast<EFI_HANDLE>(os_uefi_image); }
inline EFI_SYSTEM_TABLE *system_table() noexcept { return static_cast<EFI_SYSTEM_TABLE *>(os_uefi_system_table); }

/* uefi_rt.c: ExitBootServices, then the heap takes the free memory. */
inline EFI_STATUS exit_boot_services() noexcept { return static_cast<EFI_STATUS>(os_uefi_exit_boot_services()); }

/* thread_rt.c: fn(arg) on the firmware gate's stack, one call at a time,
 * from a thread other than main; directly from main. */
inline void firmware_call(void (*fn)(void *), void *arg) noexcept { os_uefi_gate(fn, arg); }

} // namespace os

#endif /* __UEFI__ */
