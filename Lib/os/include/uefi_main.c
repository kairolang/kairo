/* --- The Kairo Project ------------------- Lib/os/include/uefi_main.c --- *
 *
 *   The efi_main of a UEFI program that defines main instead: the start
 *   code (uefi_start.c, uefi_rt.c's os_uefi_free_start) calls efi_main as
 *   always, and this one calls main and hands its status to firmware.
 *
 *   The driver links this object lazily, as an archive member: it joins the
 *   link only when nothing else defines efi_main. A program's own efi_main
 *   is the raw entry and wins, with no duplicate; a program with neither
 *   fails the link on main, as on every other target.
 *
 *   main's status: 0 is EFI_SUCCESS; any other value v is EFI_ERROR | v
 *   (the high bit, which the UEFI spec reserves for errors, over v's 32
 *   bits), so firmware and the shell see a failure and the low bits keep
 *   the program's own code. main gets the image's arguments (args.h, read
 *   by uefi_rt.c at the entry) and a null envp; os::uefi::image has the
 *   image handle and system table.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>

#include "args.h"

int main(int argc, char **argv, char **envp);

size_t efi_main(void *image, void *system_table) {
    (void)image;
    (void)system_table;
    int status = main(os_args_count(), os_args_vector(), 0);
    if (status == 0) {
        return 0;
    }
    return ((size_t)1 << (sizeof(size_t) * 8 - 1)) | (size_t)(uint32_t)status;
}
