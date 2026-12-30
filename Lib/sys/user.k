/// --- The Kairo Project ------------------------------ Lib/sys/user.k --- ///
///
///   sys::user: the user and group database. A user or group by name or by
///   identity, with its name, primary group, home directory, shell and
///   members, and the record of the user this process runs as.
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
import module::error::*
import module::os_str::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}

eval if defined!(_WIN32) {
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winerror_error as winerror
    import os::windows::winnt_misc as winnt
}

/// The identity of a user or a group: the number (uid, gid) on POSIX, the
/// SID on Windows. A plain value, copied freely.
pub struct Id {
    eval if backend!(windows) {
        // SECURITY_MAX_SID_SIZE bytes, the SID as the OS lays it out
        priv var _len: u8 = 0
        priv var _sid: [u8; 68]
    } else {
        priv var _n: u32 = 0
    }
}

extend Id {
    eval if backend!(windows) {
        /// The identity whose SID is `sid`, as the OS lays it out; null
        /// when that is not a SID.
        pub static fn from_sid(sid: [const u8;]) -> Id? {
            if sid.size() < 8 || sid[0] != 1 || sid[1] > 15 {
                return null
            }

            const n = 8 + 4 * (sid[1] as usize)
            if sid.size() != n {
                return null
            }

            var id: Id
            for var i: usize = 0; i < n; ++i {
                id._sid[i] = sid[i]
            }

            id._len = n as u8
            return id
        }

        /// The SID's bytes, as the OS lays it out.
        pub fn sid(const self) -> [const u8;] {
            return self._sid[0..(self._len as usize)]
        }

        /// Windows names a user or group by its SID: use `from_sid`.
        @unavailable("Windows identifies users and groups by SID: use Id::from_sid")
        pub static fn from_number(n: u32) -> Id {
            crash!("sys::user: Id::from_number on Windows")
        }

        /// The uid or gid. Windows has none: naming it there is a compile
        /// error.
        @unavailable("Windows identifies users and groups by SID: use Id::sid")
        pub fn number(const self) -> u32 {
            crash!("sys::user: Id::number on Windows")
        }

        /// The SID's text, `S-1-5-21-...`.
        pub fn to_string(const self) -> string {
            return sid_text(self._sid[0..(self._len as usize)])
        }

        /// True when both name the same user or group.
        pub fn same(const self, other: Id) -> bool {
            if self._len != other._len {
                return false
            }

            for var i: usize = 0; i < (self._len as usize); ++i {
                if self._sid[i] != other._sid[i] {
                    return false
                }
            }

            return true
        }
    } else {
        /// The identity numbered `n`: a uid for a user, a gid for a group.
        pub static fn from_number(n: u32) -> Id {
            var id: Id
            id._n = n
            return id
        }

        /// The uid or gid.
        pub fn number(const self) -> u32 {
            return self._n
        }

        /// POSIX names a user or group by number: use `from_number`.
        @unavailable("POSIX identifies users and groups by number: use Id::from_number")
        pub static fn from_sid(sid: [const u8;]) -> Id? {
            crash!("sys::user: Id::from_sid off Windows")
        }

        /// The SID's bytes. POSIX has none: naming it there is a compile error.
        @unavailable("POSIX identifies users and groups by number: use Id::number")
        pub fn sid(const self) -> [const u8;] {
            crash!("sys::user: Id::sid off Windows")
        }

        /// The number in decimal.
        pub fn to_string(const self) -> string {
            return f"{self._n}"
        }

        /// True when both name the same user or group.
        pub fn same(const self, other: Id) -> bool {
            return self._n == other._n
        }
    }
}

/// A user database entry.
pub struct User {
    /// The login name.
    pub var name: OsString
    /// The numeric or SID identity of the entry.
    pub var id: Id
    /// The primary group. Null where the OS gives none: a Windows domain
    /// account this machine cannot ask its controller about.
    pub var group: Id?
    /// The home directory; null when the entry has none. On Windows the
    /// profile directory, which an account that never signed in does not
    /// have.
    pub var home: OsString?
    /// The login shell; null when the entry has none, and always on
    /// Windows.
    pub var shell: OsString?
}

/// A group database entry.
pub struct Group {
    /// The name of the group.
    pub var name: OsString
    /// The numeric or SID identity of the entry.
    pub var id: Id
    /// The names the database lists as members. On POSIX that leaves out
    /// a user whose primary group this is, whom the user's own entry names.
    /// On Windows the members of a local group, spelled `DOMAIN\name`; a
    /// domain group lists none here.
    pub var members: [OsString]
}

/// The user called `name`, or null when there is none. `name` is the login
/// name (on Windows a bare name or `DOMAIN\name`). Not on WASI.
//@ posix:   hand
//@ windows: hand
//@ wasi:    unavailable "WASI has no users"
pub fn user_by_name(name: OsStr) panic(FsError!) -> User?

/// The user whose identity is `id`, or null when there is none. Not on
/// WASI.
//@ posix:   hand
//@ windows: hand
//@ wasi:    unavailable "WASI has no users"
pub fn user_by_id(id: Id) panic(FsError!) -> User?

/// The group called `name`, or null when there is none. Not on WASI.
//@ posix:   hand
//@ windows: hand
//@ wasi:    unavailable "WASI has no users"
pub fn group_by_name(name: OsStr) panic(FsError!) -> Group?

/// The group whose identity is `id`, or null when there is none. Not on
/// WASI.
//@ posix:   hand
//@ windows: hand
//@ wasi:    unavailable "WASI has no users"
pub fn group_by_id(id: Id) panic(FsError!) -> Group?

/// The entry of the user this process runs as (the effective user on
/// POSIX, the process token's user on Windows); null when the database
/// has none, as a container running a uid with no line in its passwd file.
/// Not on WASI.
//@ posix:   hand
//@ windows: hand
//@ wasi:    unavailable "WASI has no users"
pub fn current_user() panic(FsError!) -> User?

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // An entry's strings live in the buffer the call fills, which grows
    // while ERANGE says it is too small (1 MiB at most: an entry is never
    // near that).
    priv eval LIMIT: usize = 1048576

    eval if defined!(KAIRO_SYS_TEST) {
        priv static start: usize = 1024

        /// Test builds only: the size of the first buffer a lookup tries,
        /// so a small one makes it grow.
        pub fn test_first_size(n: usize) {
            start = n
        }

        priv fn first_size() -> usize {
            return start
        }
    } else {
        priv inline fn first_size() -> usize {
            return 1024
        }
    }

    // What the four calls return for a key the database does not hold,
    // besides 0 with a null result.
    priv fn absent(code: i32) -> bool {
        return match code {
            case posix_errno::ENOENT, posix_errno::ESRCH, posix_errno::EBADF, posix_errno::EPERM => true
            default => false
        }
    }

    // null for a field the entry leaves empty
    priv fn text(p: unsafe *const c_char) unsafe -> OsString? {
        if p == &null {
            return null
        }

        var s = unsafe OsString::from_c(p)
        if s.size() == 0 {
            return null
        }

        return s
    }

    // The user `name` (when `by_name`, else the uid `n`).
    priv fn passwd(name: OsStr, by_name: bool, n: u32) panic(FsError!) -> User? {
        var key = CPath(name)
        if by_name && key.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var size = first_size()
        loop {
            var buf = [u8]::with_size(size)
            var pw:    posix_types::Passwd
            var found: unsafe *posix_types::Passwd = &null
            const unsafe *at     = unsafe (&buf[0] as unsafe *void as unsafe *c_char)
            var          r:  i32 = 0
            if by_name {
                r = unsafe posix_libc::getpwnam_r(
                    unsafe key.c_ptr(),
                    unsafe &pw,
                    at,
                    size,
                    unsafe &found,
                )
            } else {
                r = unsafe posix_libc::getpwuid_r(
                    n,
                    unsafe &pw,
                    at,
                    size,
                    unsafe &found,
                )
            }

            if r == posix_errno::EINTR {
                continue
            }

            if r == posix_errno::ERANGE {
                if size >= LIMIT {
                    cold::fail_fs(r)
                }

                size = size * 4
                continue
            }

            if r != 0 && !absent(r) {
                cold::fail_fs(r)
            }

            if r != 0 || found == &null || pw.pw_name == &null {
                return null
            }

            return User {
                name:  unsafe OsString::from_c(pw.pw_name),
                id:    Id::from_number(pw.pw_uid),
                group: Id::from_number(pw.pw_gid),
                home:  unsafe text(pw.pw_dir),
                shell: unsafe text(pw.pw_shell),
            }
        }
    }

    // The group `name` (when `by_name`, else the gid `n`).
    priv fn group_entry(name: OsStr, by_name: bool, n: u32) panic(FsError!) -> Group? {
        var key = CPath(name)
        if by_name && key.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var size = first_size()
        loop {
            var buf = [u8]::with_size(size)
            var gr:    posix_types::Group
            var found: unsafe *posix_types::Group = &null
            const unsafe *at     = unsafe (&buf[0] as unsafe *void as unsafe *c_char)
            var          r:  i32 = 0
            if by_name {
                r = unsafe posix_libc::getgrnam_r(
                    unsafe key.c_ptr(),
                    unsafe &gr,
                    at,
                    size,
                    unsafe &found,
                )
            } else {
                r = unsafe posix_libc::getgrgid_r(
                    n,
                    unsafe &gr,
                    at,
                    size,
                    unsafe &found,
                )
            }

            if r == posix_errno::EINTR {
                continue
            }

            if r == posix_errno::ERANGE {
                if size >= LIMIT {
                    cold::fail_fs(r)
                }

                size = size * 4
                continue
            }

            if r != 0 && !absent(r) {
                cold::fail_fs(r)
            }

            if r != 0 || found == &null || gr.gr_name == &null {
                return null
            }

            var members: [OsString]
            if gr.gr_mem != &null {
                unsafe {
                    for var i: usize = 0; *(gr.gr_mem + i) != &null; ++i {
                        members.push(OsString::from_c(*(gr.gr_mem + i)))
                    }
                }
            }

            return Group {
                name:    unsafe OsString::from_c(gr.gr_name),
                id:      Id::from_number(gr.gr_gid),
                members: members,
            }
        }
    }

    priv fn user_by_name_posix(name: OsStr) panic(FsError!) -> User? {
        return passwd(name, true, 0)
    }

    priv fn user_by_id_posix(id: Id) panic(FsError!) -> User? {
        return passwd(OsStr::of(""), false, id.number())
    }

    priv fn group_by_name_posix(name: OsStr) panic(FsError!) -> Group? {
        return group_entry(name, true, 0)
    }

    priv fn group_by_id_posix(id: Id) panic(FsError!) -> Group? {
        return group_entry(OsStr::of(""), false, id.number())
    }

    priv fn current_user_posix() panic(FsError!) -> User? {
        return passwd(OsStr::of(""), false, posix_libc::geteuid())
    }
}

eval if defined!(_WIN32) {
    // SID_NAME_USE, winnt.h
    priv eval SID_USER:             i32 = 1
    priv eval SID_GROUP:            i32 = 2
    priv eval SID_ALIAS:            i32 = 4
    priv eval SID_WELL_KNOWN_GROUP: i32 = 5

    // TokenPrimaryGroup (5) or TokenUser (1) of TOKEN_INFORMATION_CLASS. An
    // enum's backing type is the C compiler's choice: int for MSVC, unsigned
    // for MinGW.
    priv fn token_class(primary: bool) -> win_types::TOKEN_INFORMATION_CLASS {
        eval if defined!(_MSC_VER) {
            var n: i32 = 1
            if primary {
                n = 5
            }

            return n as win_types::TOKEN_INFORMATION_CLASS
        } else {
            var n: u32 = 1
            if primary {
                n = 5
            }

            return n as win_types::TOKEN_INFORMATION_CLASS
        }
    }

    // a SID_NAME_USE as the number winnt.h gives it
    priv fn kind_code(k: win_types::SID_NAME_USE) -> i32 {
        eval if defined!(_MSC_VER) {
            return k as i32
        } else {
            return (k as u32) as i32
        }
    }

    // lmerr.h: NERR_Success is 0; MAX_PREFERRED_LENGTH is (DWORD)-1
    priv eval MAX_PREFERRED_LENGTH: u32 = 0xFFFFFFFF

    // An account the OS knows: its SID, its name without the domain and what
    // kind of account it is.
    priv struct Account {
        var id:   Id
        var name: OsString
        var kind: i32
    }

    // "S-1-5-21-...": the revision, the identifier authority (decimal, hex
    // above 2^32) and each sub-authority
    priv fn sid_text(sid: [const u8;]) -> string {
        if sid.size() < 8 {
            return ""
        }

        var authority: u64 = 0
        for var i: usize = 2; i < 8; ++i {
            authority = (authority << 8) | (sid[i] as u64)
        }

        var   s     = f"S-{sid[0]}-{authority}"
        const count = sid[1] as usize
        for var i: usize = 0; i < count && 8 + 4 * i + 4 <= sid.size(); ++i {
            const at = 8 + 4 * i
            const sub = (sid[at] as u32) | ((sid[at + 1] as u32) << 8) | ((sid[at + 2] as u32) << 16) | ((sid[at + 3] as u32) << 24)
            s.push_string(f"-{sub}")
        }

        return s
    }

    priv fn wide_text(p: unsafe *const u16) unsafe -> OsString {
        var n: usize = 0
        while *(p + n) != 0 {
            ++n
        }

        return OsString::from_wide(Slice<const u16>(p, n))
    }

    // The account `sid` names, null when no account has it
    priv fn account_by_sid(id: Id) panic(FsError!) -> Account? {
        var sid_copy      = id
        var name_cap: u32 = 256
        var dom_cap:  u32 = 256
        loop {
            var name = [u16]::with_size(name_cap as usize)
            var dom = [u16]::with_size(dom_cap as usize)
            var name_n                         = name_cap
            var dom_n                          = dom_cap
            var kind:  win_types::SID_NAME_USE
            if unsafe win::LookupAccountSidW(
                &null,
                unsafe (&sid_copy._sid[0] as unsafe *u8 as unsafe *void),
                unsafe (&name[0] as unsafe *u16 as unsafe *c_wchar),
                unsafe &name_n,
                unsafe (&dom[0] as unsafe *u16 as unsafe *c_wchar),
                unsafe &dom_n,
                unsafe &kind,
            ) != 0 {
                var view: [const u16;] = name
                return Account {
                    id:   id,
                    name: OsString::from_wide(view[0..(name_n as usize)]),
                    kind: kind_code(kind),
                }
            }

            const code = cold::win_code()
            if code == (winerror::ERROR_NONE_MAPPED as i32) {
                return null
            }

            if code != (winerror::ERROR_INSUFFICIENT_BUFFER as i32)
                || (name_n <= name_cap && dom_n <= dom_cap) {
                cold::fail_fs(code)
            }

            name_cap = name_n
            dom_cap  = dom_n
        }
    }

    // The SID of the account `name` (a bare name or DOMAIN\name), null when
    // no account has it
    priv fn sid_by_name(name: OsStr) panic(FsError!) -> Id? {
        var w = WPath(name, true)
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
        }

        var sid_cap: u32 = 68
        var dom_cap: u32 = 256
        loop {
            var sid = [u8]::with_size(sid_cap as usize)
            var dom = [u16]::with_size(dom_cap as usize)
            var sid_n                         = sid_cap
            var dom_n                         = dom_cap
            var kind: win_types::SID_NAME_USE
            if unsafe win::LookupAccountNameW(
                &null,
                unsafe w.c_ptr(),
                unsafe (&sid[0] as unsafe *u8 as unsafe *void),
                unsafe &sid_n,
                unsafe (&dom[0] as unsafe *u16 as unsafe *c_wchar),
                unsafe &dom_n,
                unsafe &kind,
            ) != 0 {
                var view: [const u8;] = sid
                return Id::from_sid(view[0..(8 + 4 * (sid[1] as usize))])
            }

            const code = cold::win_code()
            if code == (winerror::ERROR_NONE_MAPPED as i32) {
                return null
            }

            if code != (winerror::ERROR_INSUFFICIENT_BUFFER as i32)
                || (sid_n <= sid_cap && dom_n <= dom_cap) {
                cold::fail_fs(code)
            }

            sid_cap = sid_n
            dom_cap = dom_n
        }
    }

    // netapi32.dll, loaded for one use: the three calls come from
    // GetProcAddress, so a program is not linked to it. Null when it cannot
    // be loaded.
    priv fn netapi() -> win_types::HMODULE {
        var name = WPath(OsStr::of("netapi32.dll"))
        return unsafe win::LoadLibraryExW(
            unsafe name.c_ptr(),
            &null,
            win_misc::LOAD_LIBRARY_SEARCH_SYSTEM32,
        )
    }

    // The primary group's RID and the legacy home directory of the local
    // account `name`, from NetUserGetInfo level 4. False when the machine
    // cannot say (a domain account, or no netapi32).
    priv fn net_user(name: OsStr, @inout rid: u32, @inout home: OsString?) -> bool {
        var w = WPath(name, true)
        if w.invalid() {
            return false
        }

        const unsafe *lib = unsafe netapi()
        if lib == &null {
            return false
        }

        const unsafe *get = unsafe win::GetProcAddress(
            lib,
            "NetUserGetInfo".c_str(),
        )

        const unsafe *free = unsafe win::GetProcAddress(
            lib,
            "NetApiBufferFree".c_str(),
        )

        var ok = false
        if get != &null && free != &null {
            var buf: unsafe *u8 = &null
            if unsafe win::NetUserGetInfo(
                get,
                &null,
                unsafe w.c_ptr(),
                4,
                unsafe &buf,
            ) == 0
                && buf != &null {
                const unsafe *info = unsafe (buf as unsafe *win_types::USER_INFO_4)
                rid = unsafe info->usri4_primary_group_id
                const unsafe *dir = unsafe (info->usri4_home_dir as unsafe *const u16)
                if dir != &null && unsafe *dir != 0 {
                    home = unsafe wide_text(dir)
                }

                ok = true
            }

            if buf != &null {
                unsafe win::NetApiBufferFree(free, unsafe (buf as unsafe *void))
            }
        }

        unsafe win::FreeLibrary(lib)
        return ok
    }

    // `user`'s SID with its last sub-authority replaced by `rid`: the
    // domain's group of that number
    priv fn group_of(user: Id, rid: u32) -> Id {
        var   g  = user
        const at = (g._len as usize) - 4
        for var i: usize = 0; i < 4; ++i {
            g._sid[at + i] = ((rid >> (8 * i as u32)) & 0xFF) as u8
        }

        return g
    }

    // The profile directory the registry names for `sid`, null when it has
    // none
    priv fn profile_dir(sid: Id) -> OsString? {
        var key_text = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\ProfileList\\"
        key_text.push_string(sid.to_string())
        var key   = WPath(OsStr::of(key_text), true)
        var value = WPath(OsStr::of("ProfileImagePath"), true)
        if key.invalid() || value.invalid() {
            return null
        }

        var cap: u32 = 520
        loop {
            var buf   = [u16]::with_size((cap as usize) / 2 + 1)
            var bytes = cap
            const r = unsafe win::RegGetValueLocalMachineW(
                unsafe key.c_ptr(),
                unsafe value.c_ptr(),
                unsafe (&buf[0] as unsafe *u16 as unsafe *void),
                unsafe &bytes,
            )

            if r == 0 {
                var n = (bytes as usize) / 2
                while n > 0 && buf[n - 1] == 0 {
                    --n
                }

                if n == 0 {
                    return null
                }

                var view: [const u16;] = buf
                return OsString::from_wide(view[0..n])
            }

            // ERROR_MORE_DATA: bytes is the size needed
            if r != (winerror::ERROR_MORE_DATA as i32) || bytes <= cap {
                return null
            }

            cap = bytes
        }
    }

    // The user entry of `acc`. `group` is the primary group the caller
    // already has (the token's), else it is asked of netapi32.
    priv fn build_user(acc: Account, group: Id?) -> User {
        var primary:     Id?       = group
        var rid:         u32       = 0
        var legacy_home: OsString? = null
        const asked = net_user(acc.name.as_os_str(), &rid, &legacy_home)
        if primary == null && asked {
            primary = group_of(acc.id, rid)
        }

        var home: OsString? = profile_dir(acc.id)
        if home == null {
            home = legacy_home
        }

        return User { name: acc.name, id: acc.id, group: primary, home: home, shell: null }
    }

    priv fn user_by_id_windows(id: Id) panic(FsError!) -> User? {
        var acc? = account_by_sid(id)
        if acc == null || acc.kind != SID_USER {
            return null
        }

        return build_user(acc, null)
    }

    priv fn user_by_name_windows(name: OsStr) panic(FsError!) -> User? {
        var id? = sid_by_name(name)
        if id == null {
            return null
        }

        return user_by_id_windows(id)
    }

    // The members of the local group `name`
    priv fn members_of(name: OsStr) panic(FsError!) -> [OsString] {
        var out: [OsString]
        var w               = WPath(name, true)
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
        }

        const unsafe *lib = unsafe netapi()
        if lib == &null {
            cold::fail_fs(cold::win_code())
        }

        const unsafe *get = unsafe win::GetProcAddress(
            lib,
            "NetLocalGroupGetMembers".c_str(),
        )

        const unsafe *free = unsafe win::GetProcAddress(
            lib,
            "NetApiBufferFree".c_str(),
        )

        var status: u32        = winerror::ERROR_PROC_NOT_FOUND
        var buf:    unsafe *u8 = &null
        if get != &null && free != &null {
            var entries: u32                  = 0
            var total:   u32                  = 0
            var resume:  win_types::DWORD_PTR = 0
            // level 3: an array of one wide string each, DOMAIN\name
            status = unsafe win::NetLocalGroupGetMembers(
                get,
                &null,
                unsafe w.c_ptr(),
                3,
                unsafe &buf,
                MAX_PREFERRED_LENGTH,
                unsafe &entries,
                unsafe &total,
                unsafe &resume,
            )

            if status == 0 {
                const unsafe **list = unsafe (buf as unsafe *unsafe *u16)
                for var i: usize = 0; i < (entries as usize); ++i {
                    out.push(unsafe wide_text(*(list + i)))
                }
            }

            if buf != &null {
                unsafe win::NetApiBufferFree(free, unsafe (buf as unsafe *void))
            }
        }

        unsafe win::FreeLibrary(lib)
        if status != 0 {
            cold::fail_fs(status as i32)
        }

        return out
    }

    priv fn group_by_id_windows(id: Id) panic(FsError!) -> Group? {
        var acc? = account_by_sid(id)
        if acc == null
            || (acc.kind != SID_GROUP
                && acc.kind != SID_ALIAS
                && acc.kind != SID_WELL_KNOWN_GROUP) {
            return null
        }

        // only a local group (an alias) has members to ask for
        var members: [OsString]
        if acc.kind == SID_ALIAS {
            members = members_of(acc.name.as_os_str())
        }

        return Group { name: acc.name, id: acc.id, members: members }
    }

    priv fn group_by_name_windows(name: OsStr) panic(FsError!) -> Group? {
        var id? = sid_by_name(name)
        if id == null {
            return null
        }

        return group_by_id_windows(id)
    }

    // The process token's TokenPrimaryGroup (`primary`) or TokenUser SID: the
    // block starts with a pointer to the SID.
    priv fn token_sid(token: win_types::HANDLE, primary: bool) panic(FsError!) -> Id? {
        var cap: u32 = 256
        loop {
            var buf         = [u8]::with_size(cap as usize)
            var needed: u32 = 0
            if unsafe win::GetTokenInformation(
                token,
                token_class(primary),
                unsafe (&buf[0] as unsafe *u8 as unsafe *void),
                cap,
                unsafe &needed,
            ) != 0 {
                const unsafe *sid = unsafe (*(&buf[0] as unsafe *u8 as unsafe *unsafe *u8))
                if sid == &null {
                    return null
                }

                const n = 8 + 4 * unsafe (*(sid + 1) as usize)
                return Id::from_sid(unsafe Slice<const u8>(sid, n))
            }

            const code = cold::win_code()
            if code != (winerror::ERROR_INSUFFICIENT_BUFFER as i32) || needed <= cap {
                cold::fail_fs(code)
            }

            cap = needed
        }
    }

    priv fn current_user_windows() panic(FsError!) -> User? {
        var token: win_types::HANDLE = &null
        if unsafe win::OpenProcessToken(
            win::GetCurrentProcess(),
            winnt::TOKEN_QUERY as u32,
            unsafe &token,
        ) == 0 {
            cold::fail_fs(cold::win_code())
        }

        var user:  Id? = null
        var group: Id? = null
        try {
            user  = token_sid(token, false)
            group = token_sid(token, true)
        } catch e {
            unsafe win::CloseHandle(token)
            panic e
        }

        unsafe win::CloseHandle(token)
        if user == null {
            return null
        }

        var acc? = account_by_sid(user)
        if acc == null {
            return null
        }

        return build_user(acc, group)
    }
}
