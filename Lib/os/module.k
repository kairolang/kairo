/// --- The Kairo Project ---------------------------- Lib/os/module.k --- ///
///
///   os: the raw platform layer, one folder per OS family, each present only
///   when compiling for that OS. A family's module holds nothing: its areas are
///   submodules, os::<family>::<area>::<name> (os::linux::fcntl::AT_EMPTY_PATH).
///   It returns what the OS returns (an error code, never a panic or an
///   allocation) and leaves policy to its callers. Freestanding targets get no os.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

module kairo::os

/// The processor's own instructions (counters, CPUID, hardware random sources), as
/// `arch::<area>::name`. No operating system is involved.
pub import self::arch

eval if defined!(__linux__) {
    /// Linux: raw syscalls, libc, constants and types, as `linux::<area>::name`.
    pub import self::linux
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    /// What Linux (glibc and musl), macOS, FreeBSD and NetBSD share, through their libc.
    pub import self::posix
}

eval if defined!(__APPLE__) {
    /// macOS: libSystem beyond `posix`.
    pub import self::darwin
}

eval if defined!(__FreeBSD__) {
    /// FreeBSD: libc beyond `posix`.
    pub import self::freebsd
}

eval if defined!(__NetBSD__) {
    /// NetBSD: libc beyond `posix`.
    pub import self::netbsd
}

eval if defined!(_WIN32) {
    /// Windows: the Win32, NT and Winsock API, as `windows::<area>::name`.
    pub import self::windows
    /// The CRT calls that must go through the C runtime (err, set_err, exit).
    pub import self::windows_crt
}

eval if defined!(__UEFI__) {
    /// What EFI 1.x called things UEFI 2.x renamed, as `legacy::efi_<area>::name`.
    pub import self::legacy
    /// UEFI: the firmware interface (system table, boot and runtime services,
    /// protocols, GUIDs), as `uefi::<area>::name`.
    pub import self::uefi
}

eval if defined!(__wasi__) {
    /// WASI: the raw preview1 imports, as `wasi::<area>::name`.
    pub import self::wasi
}

eval if (defined!(__i386__) || defined!(__x86_64__)) && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__UEFI__) {
    /// x86 with no OS: the BIOS services and data, as `legacy::<area>::name`.
    pub import self::legacy
}
