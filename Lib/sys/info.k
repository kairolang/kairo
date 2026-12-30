/// --- The Kairo Project ----------------------------- Lib/sys/info.k --- ///
///
///   sys::info: facts about the host: how many processors this process may
///   use, the OS version, the host's name, and the user it runs as: name,
///   home and temporary directories. A target with no OS reports one
///   processor, version 0.0.0, the name "localhost" and no user.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::ctypes::c_char
import builtin::ctypes::c_wchar
import module::cold
import module::env
import module::error::*
import module::os_str::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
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
    import os::freebsd::misc as freebsd_misc
    import os::freebsd::types as freebsd_types
}

eval if defined!(_WIN32) {
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winerror_error as winerror
    import os::windows::winnt_misc as winnt
}

/// An OS version. On Linux it is the kernel's; on macOS the product's.
pub struct OsVersion {
    /// The first number of the version.
    pub var major: u32
    /// The second number of the version.
    pub var minor: u32
    /// The third number of the version.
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

/// The home directory of the user this process runs as: HOME
/// (USERPROFILE on Windows) when it is set and not empty, else the user
/// database's entry (getpwuid_r of the effective user; the token's profile
/// directory on Windows). Null when neither has one, and with no OS.
//@ posix, windows: hand
//@ else:    => null
pub fn home_dir() -> OsString?

/// The login name of the user this process runs as (the effective user on
/// POSIX), from the user database (getpwuid_r; GetUserNameW). Null when the
/// database has no entry, and with no OS.
//@ posix, windows: hand
//@ else:    => null
pub fn user_name() -> OsString?

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32) || defined!(__wasi__) {
    /// The directory for temporary files: TMPDIR when it is set and not
    /// empty, else /tmp; on Windows GetTempPath2W (GetTempPathW before
    /// Windows 10 build 20348), which reads TMP, TEMP and USERPROFILE and
    /// ends in a separator. The directory may not exist.
    pub fn temp_dir() panic(FsError!) -> OsString {
        eval if defined!(_WIN32) {
            return temp_dir_windows()
        } else {
            var t: OsString? = env::get(OsStr::of("TMPDIR"))
            if t != null && t.size() > 0 {
                return t
            }

            return OsString::from_bytes(b"/tmp")
        }
    }
} else {
    /// The directory for temporary files. A target with no OS has none: naming
    /// it there is a compile error.
    @unavailable("a target with no OS has no file system to keep temporary files in")
    pub fn temp_dir() panic(FsError!) -> OsString {
        crash!("sys::info: temp_dir on a target with no OS")
    }
}

// --- by hand ----------------------------------------------------------------

// `name` from the environment, null when it is not set or empty
priv fn env_nonempty(name: string) -> OsString? {
    var v: OsString? = env::get(OsStr::of(name))
    if v == null || v.size() == 0 {
        return null
    }

    return v
}

// The leading "major.minor.patch" of `text`; a part that is missing is 0.
priv fn parse_version(text: [const u8;]) -> OsVersion {
    var parts: [u32; 3] = [0, 0, 0]
    var k:     usize    = 0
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
            var mask = [u64]::with_size(words)
            const r = unsafe linux_sys::sched_getaffinity(
                0,
                words * 8,
                unsafe (&mask[0] as unsafe *void as unsafe *linux_types::CpuSet),
            )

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

                if n == 0 {
                    return 1
                }

                return n
            }

            words = words * 4
        }

        return 1
    }
}

eval if defined!(__APPLE__) {
    priv fn cpu_count_darwin() -> usize {
        var n:    i32   = 0
        var size: usize = sizeof i32
        if unsafe darwin_libc::sysctlbyname(
            "hw.activecpu".c_str(),
            unsafe (&n as unsafe *void),
            unsafe &size,
            &null,
            0,
        ) != 0
            || n < 1 {
            return 1
        }

        return n as usize
    }
}

eval if defined!(__FreeBSD__) {
    priv fn cpu_count_freebsd() -> usize {
        var set: freebsd_types::CpuSet
        if unsafe freebsd_libc::cpuset_getaffinity(
            freebsd_misc::CPU_LEVEL_WHICH,
            freebsd_misc::CPU_WHICH_PID,
            -1,
            sizeof freebsd_types::CpuSet,
            unsafe &set,
        ) != 0 {
            return 1
        }

        const n = unsafe freebsd_types::cpu_count(unsafe &set)
        if n < 1 {
            return 1
        }

        return n as usize
    }
}

eval if defined!(__linux__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn os_version_posix() -> OsVersion {
        var u: posix_types::Utsname
        if unsafe posix_libc::uname(unsafe &u) != 0 {
            return OsVersion { major: 0, minor: 0, patch: 0 }
        }

        const unsafe *p       = unsafe (&u.release[0] as unsafe *void as unsafe *const u8)
        var          n: usize = 0
        unsafe {
            while n < 64 && *(p + n) != 0 {
                ++n
            }
        }

        return parse_version(unsafe Slice<const u8>(p, n))
    }
} else if defined!(__APPLE__) {
    // uname gives the Darwin kernel's version; the product version is a sysctl
    priv fn os_version_posix() -> OsVersion {
        var text: [u8; 64]
        var size: usize    = 63
        if unsafe darwin_libc::sysctlbyname(
            "kern.osproductversion".c_str(),
            unsafe (&text[0] as unsafe *void),
            unsafe &size,
            &null,
            0,
        ) != 0 {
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
        if unsafe win::RtlGetVersion(unsafe &v) < 0 {
            return OsVersion { major: 0, minor: 0, patch: 0 }
        }

        return OsVersion {
            major: v.dwMajorVersion,
            minor: v.dwMinorVersion,
            patch: v.dwBuildNumber,
        }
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
            var buf     = [u16]::with_size(cap as usize)
            var n:  u32 = cap
            if unsafe win::GetComputerNameExW(
                unsafe (DNS_HOSTNAME as win_types::COMPUTER_NAME_FORMAT),
                unsafe (&buf[0] as unsafe *void as unsafe *c_wchar),
                unsafe &n,
            ) != 0 {
                var view: [const u16;] = buf
                return OsString::from_wide(view[0..(n as usize)])
            }

            const code = cold::win_code()
            // too small: n is now the size needed, terminator included
            if code != winerror::ERROR_MORE_DATA as i32 {
                cold::fail_fs(code)
            }

            cap = n
        }
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn home_dir_posix() -> OsString? {
        var h? = env_nonempty("HOME")
        if h != null {
            return h
        }

        return passwd_entry(true)
    }

    priv fn user_name_posix() -> OsString? {
        return passwd_entry(false)
    }

    // The effective user's home directory (`dir`) or name from the user
    // database. The strings live in `buf`, which grows while ERANGE says
    // it is too small (1 MiB at most: an entry is never near that).
    priv fn passwd_entry(dir: bool) -> OsString? {
        var size: usize = 1024
        while size <= 1048576 {
            var buf                                = [u8]::with_size(size)
            var pw:    posix_types::Passwd
            var found: unsafe *posix_types::Passwd = &null
            const r = unsafe posix_libc::getpwuid_r(
                posix_libc::geteuid(),
                unsafe &pw,
                unsafe (&buf[0] as unsafe *void as unsafe *c_char),
                size,
                unsafe &found,
            )

            if r == posix_errno::EINTR {
                continue
            }

            if r == posix_errno::ERANGE {
                size = size * 4
                continue
            }

            if r != 0 || found == &null {
                return null
            }

            const unsafe *p = if dir => pw.pw_dir else => pw.pw_name
            if p == &null {
                return null
            }

            var s = unsafe OsString::from_c(p)
            if s.size() == 0 {
                return null
            }

            return s
        }

        return null
    }
}

eval if defined!(_WIN32) {
    // A string a W call writes into a buffer whose size it takes and
    // updates (wide characters, the terminator counted): `kind` 0 is
    // GetUserNameW, 1 GetUserProfileDirectoryW through `fn_ptr` for
    // `token`. Null when it fails.
    priv fn sized_wide(kind: u8, token: win_types::HANDLE, fn_ptr: unsafe *void) -> OsString? {
        var cap: u32 = 260
        loop {
            var          buf     = [u16]::with_size(cap as usize)
            var          n:  u32 = cap
            const unsafe *at     = unsafe (&buf[0] as unsafe *void as unsafe *c_wchar)
            var          ok: i32 = 0
            if kind == 0 {
                ok = unsafe win::GetUserNameW(at, unsafe &n)
            } else {
                ok = unsafe win::GetUserProfileDirectoryW(
                    fn_ptr,
                    token,
                    at,
                    unsafe &n,
                )
            }

            if ok != 0 {
                // n counts the terminator
                var view: [const u16;] = buf
                if n == 0 {
                    return null
                }

                return OsString::from_wide(view[0..((n - 1) as usize)])
            }

            if cold::win_code() != winerror::ERROR_INSUFFICIENT_BUFFER as i32 || n <= cap {
                return null
            }

            cap = n
        }
    }

    priv fn user_name_windows() -> OsString? {
        return sized_wide(0, &null, &null)
    }

    priv fn home_dir_windows() -> OsString? {
        var h? = env_nonempty("USERPROFILE")
        if h != null {
            return h
        }

        var name = WPath(OsStr::of("userenv.dll"))
        const unsafe *lib = unsafe win::LoadLibraryExW(
            unsafe name.c_ptr(),
            &null,
            win_misc::LOAD_LIBRARY_SEARCH_SYSTEM32,
        )

        if lib == &null {
            return null
        }

        const unsafe *f = unsafe win::GetProcAddress(
            lib,
            "GetUserProfileDirectoryW".c_str(),
        )

        var token: win_types::HANDLE = &null
        var out:   OsString?         = null
        if f != &null
            && unsafe win::OpenProcessToken(
                win::GetCurrentProcess(),
                winnt::TOKEN_QUERY as u32,
                unsafe &token,
            ) != 0 {
            out = sized_wide(1, token, f)
            unsafe win::CloseHandle(token)
        }

        unsafe win::FreeLibrary(lib)
        return out
    }

    priv fn temp_dir_windows() panic(FsError!) -> OsString {
        var          name = WPath(OsStr::of("kernel32.dll"))
        const unsafe *k32 = unsafe win::GetModuleHandleW(unsafe name.c_ptr())
        const unsafe *two = if k32 == &null => (&null as unsafe *void)
                            else => unsafe win::GetProcAddress(
                                k32,
                                "GetTempPath2W".c_str(),
                            )

        var cap: u32 = 261
        loop {
            var          buf     = [u16]::with_size(cap as usize)
            const unsafe *at     = unsafe (&buf[0] as unsafe *void as unsafe *c_wchar)
            var          n:  u32 = 0
            if two != &null {
                n = unsafe win::GetTempPath2W(two, cap, at)
            } else {
                n = unsafe win::GetTempPathW(cap, at)
            }

            if n == 0 {
                cold::fail_fs(cold::win_code())
            }

            // the size needed, terminator counted, when cap was too small
            if n < cap {
                var view: [const u16;] = buf
                return OsString::from_wide(view[0..(n as usize)])
            }

            cap = n
        }
    }
}
