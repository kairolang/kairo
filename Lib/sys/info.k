/// --- The Kairo Project ----------------------------- Lib/sys/info.k --- ///
///
///   sys::info: facts about the host: how many processors this process may
///   use, the OS version, the host's name. A target with no OS reports one
///   processor, version 0.0.0 and the name "localhost".
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::error::*
import module::os_str::*
import module::cold
import builtin::ctypes::c_wchar

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}
eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__APPLE__) {
    import os::darwin::libc as darwin_libc
}
eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as freebsd_libc
    import os::freebsd::types as freebsd_types
    import os::freebsd::misc as freebsd_misc
}
eval if defined!(_WIN32) {
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winerror_error as winerror
}

/// An OS version. On Linux it is the kernel's; on macOS the product's.
pub struct OsVersion {
    pub var major: u32
    pub var minor: u32
    pub var patch: u32
}

/// The number of processors this process may run on, at least 1: its
/// affinity where the OS has one (Linux, FreeBSD), else the processors
/// online. A limit set by a container's CPU quota is not applied.
//@ linux, darwin, freebsd: hand
//@ netbsd:  sysconf(SC_NPROCESSORS_ONLN) => r as usize
//@ windows: GetActiveProcessorCount(ALL_PROCESSOR_GROUPS) => r as usize
//@ else:    => 1
//@ on any => 1
pub fn cpu_count() -> usize

/// The version of the running OS; 0.0.0 where it cannot be read.
//@ posix, windows: hand
//@ else:    => OsVersion { major: 0, minor: 0, patch: 0 }
pub fn os_version() -> OsVersion

/// The host's name on the network.
//@ posix:   gethostname(out buf[], cap)
//@ windows: hand
//@ else:    => OsString::from_bytes(b"localhost")
pub fn hostname() panic(FsError!) -> OsString

// --- by hand ----------------------------------------------------------------

// The leading "major.minor.patch" of `text`; a part that is missing is 0.
priv fn parse_version(text: [const u8;]) -> OsVersion {
    var parts: [u32; 3] = [0, 0, 0]
    var k: usize = 0
    for var i: usize = 0; i < text.size() && k < 3; ++i {
        const c = text[i]
        if c >= 0x30 && c <= 0x39 {
            parts[k] = parts[k] * 10 + (c - 0x30) as u32
        } else if c == 0x2E {
            ++k
        } else {
            break
        }
    }
    return OsVersion { major: parts[0], minor: parts[1], patch: parts[2] }
}

eval if defined!(__linux__) {
    // The kernel's mask can be longer than a cpu_set_t (1024 bits), and then
    // the call with a cpu_set_t fails with EINVAL: the buffer grows until the
    // mask fits.
    priv fn cpu_count_linux() -> usize {
        var words: usize = 16
        while words <= 16384 {
            var mask = [u64]::with_len(words)
            const r = unsafe linux_sys::sched_getaffinity(0, words * 8, unsafe (&mask[0] as unsafe *void as unsafe *linux_types::CpuSet))
            if (r as usize) < cold::ERR_MIN {
                // the call returns the bytes it wrote
                var n: usize = 0
                for var i: usize = 0; i < (r as usize) / 8; ++i {
                    var w = mask[i]
                    while w != 0 {
                        w = w & (w - 1)
                        ++n
                    }
                }
                if n == 0 { return 1 }
                return n
            }
            words = words * 4
        }
        return 1
    }
}

eval if defined!(__APPLE__) {
    priv fn cpu_count_darwin() -> usize {
        var n: i32 = 0
        var size: usize = sizeof i32
        if unsafe darwin_libc::sysctlbyname("hw.activecpu".c_str(), unsafe (&n as unsafe *void), unsafe &size, &null, 0) != 0 || n < 1 {
            return 1
        }
        return n as usize
    }
}

eval if defined!(__FreeBSD__) {
    priv fn cpu_count_freebsd() -> usize {
        var set: freebsd_types::CpuSet
        if unsafe freebsd_libc::cpuset_getaffinity(freebsd_misc::CPU_LEVEL_WHICH, freebsd_misc::CPU_WHICH_PID, -1, sizeof freebsd_types::CpuSet, unsafe &set) != 0 {
            return 1
        }
        const n = unsafe freebsd_types::cpu_count(unsafe &set)
        if n < 1 { return 1 }
        return n as usize
    }
}

eval if defined!(__linux__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn os_version_posix() -> OsVersion {
        var u: posix_types::Utsname
        if unsafe posix_libc::uname(unsafe &u) != 0 { return OsVersion { major: 0, minor: 0, patch: 0 } }
        const unsafe *p = unsafe (&u.release[0] as unsafe *void as unsafe *const u8)
        var n: usize = 0
        unsafe { while n < 64 && *(p + n) != 0 { ++n } }
        return parse_version(unsafe Slice<const u8>(p, n))
    }
} else if defined!(__APPLE__) {
    // uname gives the Darwin kernel's version; the product version is a sysctl
    priv fn os_version_posix() -> OsVersion {
        var text: [u8; 64]
        var size: usize = 63
        if unsafe darwin_libc::sysctlbyname("kern.osproductversion".c_str(), unsafe (&text[0] as unsafe *void), unsafe &size, &null, 0) != 0 {
            return OsVersion { major: 0, minor: 0, patch: 0 }
        }
        var view: [const u8;] = text[0..size]
        return parse_version(view)
    }
}

eval if defined!(_WIN32) {
    priv fn os_version_windows() -> OsVersion {
        var v: win_types::RTL_OSVERSIONINFOW
        v.dwOSVersionInfoSize = sizeof win_types::RTL_OSVERSIONINFOW as u32
        if unsafe win::RtlGetVersion(unsafe &v) < 0 { return OsVersion { major: 0, minor: 0, patch: 0 } }
        return OsVersion { major: v.dwMajorVersion, minor: v.dwMinorVersion, patch: v.dwBuildNumber }
    }

    // ComputerNameDnsHostname of COMPUTER_NAME_FORMAT
    // The enum's backing type is the C compiler's choice: int for MSVC,
    // unsigned for MinGW.
    eval if defined!(_MSC_VER) {
        priv eval DNS_HOSTNAME: i32 = 1
    } else {
        priv eval DNS_HOSTNAME: u32 = 1
    }

    priv fn hostname_windows() panic(FsError!) -> OsString {
        var cap: u32 = 260
        loop {
            var buf = [u16]::with_len(cap as usize)
            var n: u32 = cap
            if unsafe win::GetComputerNameExW(unsafe (DNS_HOSTNAME as win_types::COMPUTER_NAME_FORMAT), unsafe (&buf[0] as unsafe *void as unsafe *c_wchar), unsafe &n) != 0 {
                var view: [const u16;] = buf
                return OsString::from_wide(view[0..(n as usize)])
            }
            const code = cold::win_code()
            // too small: n is now the size needed, terminator included
            if code != winerror::ERROR_MORE_DATA as i32 { cold::fail_fs(code) }
            cap = n
        }
    }
}
