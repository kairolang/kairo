/// --- The Kairo Project ------------------------ Lib/os/wasi/types.k --- ///
///
///   os::wasi::types: the C types of wasi-libc's calls, as aliases.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__wasi__) {
    ffi "c++" import "../include/wasi.hh" as c

    /// `mode_t`.
    pub type ModeT = c::os::mode_t_alias
    /// `struct stat`. WASI keeps no permission bits: `st_mode` holds the file type only.
    pub type Stat = c::os::stat_t
    /// `struct timespec`.
    pub type Timespec = c::os::timespec_s
    /// `DIR`, the directory stream of fdopendir and readdir.
    pub type Dir = c::os::DIR_alias
    /// `struct dirent`, as readdir returns it.
    pub type Dirent = c::os::dirent_s
}
