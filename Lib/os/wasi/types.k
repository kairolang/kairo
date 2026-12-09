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

    eval if defined!(__wasip2__) {
        /// `socklen_t`.
        pub type SockLen = c::os::socklen_t_alias
        /// `nfds_t`.
        pub type NfdsT = c::os::nfds_t_alias
        /// `struct pollfd`.
        pub type PollFd = c::os::pollfd_s
        /// `struct iovec`, for readv and writev (os::wasi::api::IoVec is fd_read's).
        pub type IoVec = c::os::iovec_s
        /// `struct timeval`.
        pub type Timeval = c::os::timeval_s
        /// `struct sockaddr`: aligned to 16 bytes on WASI, so a sockaddr_in6 is 32.
        pub type SockAddr = c::os::sockaddr_s
        /// `struct sockaddr_storage`.
        pub type SockAddrStorage = c::os::sockaddr_storage_s
        /// `struct addrinfo`.
        pub type AddrInfo = c::os::addrinfo_s
    }
}
