/* --- The Kairo Project ----------------------- Lib/os/include/uefi.hh --- *
 *
 *   The C++ side of os::uefi and of os::legacy's EFI 1.x areas: EDK2's
 *   Uefi.h with every protocol and GUID header (uefi_headers.hh), the
 *   constants a macro read cannot give (uefi_values.hh), the GUIDs as values
 *   (uefi_guids.hh), and the image's own handle and system table as the
 *   start code keeps them (uefi_start.c).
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
}

namespace os {

/* Null in an image that names its own entry: only the default start code
 * fills them in. */
inline EFI_HANDLE        image_handle() noexcept { return static_cast<EFI_HANDLE>(os_uefi_image); }
inline EFI_SYSTEM_TABLE *system_table() noexcept { return static_cast<EFI_SYSTEM_TABLE *>(os_uefi_system_table); }

} // namespace os

#endif /* __UEFI__ */
