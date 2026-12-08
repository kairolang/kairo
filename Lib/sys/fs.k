/// --- The Kairo Project ------------------------------- Lib/sys/fs.k --- ///
///
///   sys::fs: files, directories and links, named by `OsStr` paths. Every
///   call that takes a path also has a form that takes a directory handle
///   and a path under it (`open_at`, `metadata_at`, `rename_at`,
///   `remove_at`): a walk of a tree then resolves each directory once, and
///   nothing can swap a directory between the check and the use. `cwd()` is
///   the handle that means the current directory, and the plain forms are
///   those calls on it.
///
///   On Windows a directory handle is turned back into its path for each
///   call, since Win32 opens by path alone: the calls work, without the
///   protection against a swap.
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
import module::handle::Handle
import module::handle::RawHandle
import module::os_str::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}

eval if defined!(_WIN32) {
    import os::windows::minwinbase as minwinbase
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winerror_error as winerror
    import os::windows::winioctl as winioctl
    import os::windows::winnt_misc as winnt
}

/// What kind of object a path names.
pub enum FileType derives u8 { File, Dir, Symlink, Other }
//@ enum FileType from linux, posix: mode & S_IFMT: S_IFREG => .File, S_IFDIR => .Dir, S_IFLNK => .Symlink, _ => .Other

/// What the file system records about a file. Times are nanoseconds since
/// 1970-01-01 UTC.
pub struct Metadata {
    pub var file_type: FileType
    pub var size:      u64
    pub var modified:  i64
    pub var accessed:  i64
    /// Null where the file system keeps no creation time.
    pub var created: i64?
    /// The permission bits. On Windows 0o444 for a read-only file, else 0o666.
    pub var mode: u16
    //@ from linux statx: file_type = file_type_from(stx_mode), size = stx_size, modified = statx_ns(stx_mtime),
    //@+   accessed = statx_ns(stx_atime), created = statx_created(stx_mask, stx_btime), mode = stx_mode & 0o7777
    //@ from posix stat: file_type = file_type_from(st_mode), size = to_u64(st_size), modified = ts_ns(st_mtim),
    //@+   accessed = ts_ns(st_atim), created = null, mode = low_mode(st_mode)
    //@ from darwin stat: file_type = file_type_from(st_mode), size = to_u64(st_size), modified = ts_ns(st_mtimespec),
    //@+   accessed = ts_ns(st_atimespec), created = ts_ns(st_birthtimespec), mode = low_mode(st_mode)
    //@ from freebsd stat: file_type = file_type_from(st_mode), size = to_u64(st_size), modified = ts_ns(st_mtim),
    //@+   accessed = ts_ns(st_atim), created = ts_ns(st_birthtim), mode = low_mode(st_mode)
}

/// How a file is opened.
pub struct OpenOptions {
    pub var read:  bool = true
    pub var write: bool = false
    /// Every write goes to the end of the file.
    pub var append:   bool = false
    pub var truncate: bool = false
    /// Make the file when it is not there.
    pub var create: bool = false
    /// Make the file and fail with `AlreadyExists` when it is there.
    pub var create_new: bool = false
    /// The permission bits of a file this call makes, before the umask.
    pub var mode: u16 = 0o666
    /// Open for `sys::poll` (Windows; other targets need nothing at open).
    pub var overlapped: bool = false
    //@ flags linux, posix: true => O_CLOEXEC, read & !write & !append => O_RDONLY, (write | append) & !read => O_WRONLY,
    //@+   read & (write | append) => O_RDWR, append => O_APPEND, truncate => O_TRUNC, create => O_CREAT,
    //@+   create_new => O_CREAT | O_EXCL
    //@ flags windows access: read => GENERIC_READ, write & !append => GENERIC_WRITE,
    //@+   append => FILE_GENERIC_WRITE & ~FILE_WRITE_DATA
    //@ flags windows disposition: create_new => CREATE_NEW, create & truncate => CREATE_ALWAYS, create => OPEN_ALWAYS,
    //@+   truncate => TRUNCATE_EXISTING, _ => OPEN_EXISTING
}

/// Where `seek` counts from.
pub enum Whence derives u8 { Start, Current, End }

/// The handle that means "the current directory" in the `_at` calls.
/// Borrowed: never close it.
//@ posix:   => RawHandle { value: AT_FDCWD as isize }
//@ windows: => RawHandle { value: -100 }
pub inline fn cwd() -> RawHandle

/// Opens `path`, taken under directory `dir` unless it is absolute. The
/// handle is not inherited by a program the process starts later.
//@ posix:   openat(dir, path, opts, opts.mode)
//@ windows: hand
pub fn open_at(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle

/// Opens `path`.
pub fn open(path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
    return open_at(cwd(), path, opts)
}

/// What the file system records about `path` under `dir`. With `follow` a
/// symbolic link is followed to what it names; without, the link itself is
/// described.
//@ linux:   statx(dir, path, nofollow(follow), STATX_BASIC_STATS | STATX_BTIME, out)
//@+         | fstatat(dir, path, out, nofollow(follow))
//@ posix:   fstatat(dir, path, out, nofollow(follow))
//@ windows: hand
pub fn metadata_at(dir: RawHandle, path: OsStr, follow: bool) panic(FsError!) -> Metadata

/// What the file system records about `path`.
pub fn metadata(path: OsStr, follow: bool) panic(FsError!) -> Metadata {
    return metadata_at(cwd(), path, follow)
}

/// What the file system records about the open file `h`.
//@ linux:   statx(h, empty_path(), AT_EMPTY_PATH, STATX_BASIC_STATS | STATX_BTIME, out) | fstat(h, out)
//@ posix:   fstat(h, out)
//@ windows: hand
pub fn handle_metadata(h: RawHandle) panic(FsError!) -> Metadata

/// Whether `path` names something. A question, not an operation: any
/// failure, a refused search included, answers false.
//@ linux:   faccessat(AT_FDCWD, path, F_OK) => true
//@ posix:   faccessat(AT_FDCWD, path, F_OK, 0) => true
//@ windows: GetFileAttributesW(path) => true
//@ on any => false
pub fn exists(path: OsStr) -> bool

/// What kind of object `path` names, asking the OS for nothing else.
//@ linux:   statx(AT_FDCWD, path, nofollow(follow), STATX_TYPE, out st) => file_type_from(st.stx_mode)
//@+         | fstatat(AT_FDCWD, path, out st, nofollow(follow)) => file_type_from(st.st_mode)
//@ posix:   fstatat(AT_FDCWD, path, out st, nofollow(follow)) => file_type_from(st.st_mode)
//@ windows: hand
pub fn file_type(path: OsStr, follow: bool) panic(FsError!) -> FileType

/// The size of the file `path` names, in bytes, asking the OS for nothing
/// else. A symbolic link is followed.
//@ linux:   statx(AT_FDCWD, path, 0, STATX_SIZE, out st) => st.stx_size
//@+         | fstatat(AT_FDCWD, path, out st, 0) => to_u64(st.st_size)
//@ posix:   fstatat(AT_FDCWD, path, out st, 0) => to_u64(st.st_size)
//@ windows: hand
pub fn size(path: OsStr) panic(FsError!) -> u64

/// Moves the position of `h` and returns the new one, counted from the start.
//@ posix:   libc::lseek(h, offset, whence as u8) => to_u64(r)
//@ windows: hand
pub fn seek(h: RawHandle, offset: i64, whence: Whence) panic(FsError!) -> u64

/// Makes the file `h` exactly `size` bytes long: cut, or grown with zeros.
//@ posix:   ftruncate(h, size as i64)
//@ windows: hand
pub fn set_len(h: RawHandle, size: u64) panic(FsError!)

/// Waits until the contents and the metadata of `h` are on the device.
/// On macOS this asks the drive to empty its own cache too.
//@ darwin:  libc::fcntl(h, F_FULLFSYNC, 0)
//@ posix:   fsync(h)
//@ windows: FlushFileBuffers(h)
pub fn sync_all(h: RawHandle) panic(FsError!)

/// Waits until the contents of `h` are on the device; metadata that is not
/// needed to read them back may wait.
//@ darwin:  libc::fcntl(h, F_FULLFSYNC, 0)
//@ posix:   fdatasync(h)
//@ windows: FlushFileBuffers(h)
pub fn sync_data(h: RawHandle) panic(FsError!)

/// Makes the directory `path`. `mode` is its permission bits before the
/// umask; Windows has none and ignores it.
//@ posix:   mkdirat(AT_FDCWD, path, mode)
//@ windows: CreateDirectoryW(path, null)
pub fn create_dir(path: OsStr, mode: u16) panic(FsError!)

/// Removes `path` under `dir`: a directory, which must be empty, when
/// `is_dir` holds, else a file or a link.
//@ posix:   unlinkat(dir, path, AT_REMOVEDIR * (is_dir as i32))
//@ windows: hand
pub fn remove_at(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!)

/// Removes the file or link `path`.
pub fn remove_file(path: OsStr) panic(FsError!) {
    remove_at(cwd(), path, false)
}

/// Removes the empty directory `path`.
pub fn remove_dir(path: OsStr) panic(FsError!) {
    remove_at(cwd(), path, true)
}

/// Renames `from` under `from_dir` to `to` under `to_dir`, replacing what
/// `to` names unless `no_replace` holds: then an existing `to` raises
/// `AlreadyExists`. Without replacing, macOS, the BSDs and Linux before
/// 3.15 link the new name and remove the old one, which a directory cannot
/// do: that raises `Unsupported`.
//@ linux:   renameat2(from_dir, from, to_dir, to, RENAME_NOREPLACE * (no_replace as u32)) | hand
//@ posix, windows: hand
pub fn rename_at(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!)

/// Renames `from` to `to`.
pub fn rename(from: OsStr, to: OsStr, no_replace: bool) panic(FsError!) {
    rename_at(cwd(), from, cwd(), to, no_replace)
}

/// Makes `link` a second name of the file `existing`.
//@ posix:   linkat(AT_FDCWD, existing, AT_FDCWD, link, 0)
//@ windows: CreateHardLinkW(link, existing, null)
pub fn hard_link(existing: OsStr, link: OsStr) panic(FsError!)

/// Makes `link` a symbolic link to `target`. Windows must be told whether
/// the target is a directory, and refuses without developer mode or the
/// privilege (`PermissionDenied`).
//@ posix:   symlinkat(target, AT_FDCWD, link)
//@ windows: CreateSymbolicLinkW(link, target, SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE | SYMBOLIC_LINK_FLAG_DIRECTORY * (target_is_dir as u32))
pub fn symlink(target: OsStr, link: OsStr, target_is_dir: bool) panic(FsError!)

/// What the symbolic link `path` points at.
//@ posix:   readlinkat(AT_FDCWD, path, out buf[], cap)
//@ windows: hand
pub fn read_link(path: OsStr) panic(FsError!) -> OsString

/// The absolute path of `path` with every link followed and every "." and
/// ".." resolved. The path must exist.
//@ posix, windows: hand
pub fn canonicalize(path: OsStr) panic(FsError!) -> OsString

/// The current directory of the process.
//@ posix:   getcwd(out buf[], cap)
//@ windows: GetCurrentDirectoryW(cap, out buf[])
pub fn current_dir() panic(FsError!) -> OsString

/// Makes `path` the current directory of the process.
//@ posix:   chdir(path)
//@ windows: SetCurrentDirectoryW(path)
pub fn set_current_dir(path: OsStr) panic(FsError!)

/// Sets the permission bits of `path`. Windows keeps one of them: a mode
/// with no write bit makes the file read-only.
//@ linux:   fchmodat(AT_FDCWD, path, mode)
//@ posix:   fchmodat(AT_FDCWD, path, mode, 0)
//@ windows: hand
pub fn set_mode(path: OsStr, mode: u16) panic(FsError!)

/// One entry of a directory.
pub struct DirEntry {
    /// The entry's name, with no directory in front. Valid until the
    /// reader's next step.
    pub var name: OsStr
    /// The entry's kind, taken from the listing itself. Null where the file
    /// system does not say: ask `file_type` then.
    pub var file_type: FileType?
}

/// Reads the entries of a directory, in the order the OS gives them, "."
/// and ".." left out. Moves, never copies.
pub class DirReader {
    // the directory: a descriptor (Linux), a DIR* (macOS, the BSDs), a find handle (Windows)
    priv var _dir: isize = -1
    // Linux: the records of one getdents64 call, and how far they are read
    priv var _buf: [u8]
    priv var _at:  usize = 0
    priv var _end: usize = 0
    // Windows: the entry the find call returned and no step has given yet
    priv var _held: bool      = false
    priv var _name: OsString
    priv var _type: FileType? = null

    priv fn DirReader(self, dir: isize) {
        self._dir = dir
    }

    @move
    pub fn DirReader(self, other: Self) {
        self._dir  = other._dir
        self._buf  = other._buf
        self._at   = other._at
        self._end  = other._end
        self._held = other._held
        self._name = other._name
        self._type = other._type
        other._dir = -1
    }

    pub fn op finally(self) {
        if self._dir != -1 {
            dir_close(self._dir)
        }
    }

    /// Opens the directory `path` for reading.
    pub static fn open(path: OsStr) panic(FsError!) -> DirReader {
        var r = DirReader(-1)
        dir_open(&r, path)
        return r
    }

    /// Each entry in turn. A read can fail after the first entry, so the
    /// loop raises.
    fn op in (self) panic(FsError!) -> yield DirEntry {
        while dir_next(&self) {
            yield DirEntry { name: self._name.as_os_str(), file_type: self._type }
        }
    }
}

// --- by hand ----------------------------------------------------------------

priv inline fn to_u64(n: i64) -> u64 {
    return n as u64
}

priv inline fn low_mode(m: u32) -> u16 {
    return (m & 0o7777) as u16
}

// "." or ".."
priv fn is_dots(name: [const u8;]) -> bool {
    return (name.size() == 1 && name[0] == 0x2E)
        || (name.size() == 2 && name[0] == 0x2E && name[1] == 0x2E)
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv inline fn nofollow(follow: bool) -> i32 {
        if follow {
            return 0
        }

        return posix_fcntl::AT_SYMLINK_NOFOLLOW
    }

    priv inline fn ts_ns(t: posix_types::Timespec) -> i64 {
        return wide_ns(t.tv_sec, t.tv_nsec)
    }

    // the fields are narrower than 64 bits on some targets: passing them here widens them
    priv inline fn wide_ns(sec: i64, nsec: i64) -> i64 {
        return sec * 1000000000 + nsec
    }

    priv fn dirent_type(t: u8) -> FileType? {
        if t == posix_misc::DT_REG {
            return FileType::File
        }

        if t == posix_misc::DT_DIR {
            return FileType::Dir
        }

        if t == posix_misc::DT_LNK {
            return FileType::Symlink
        }

        if t == posix_misc::DT_UNKNOWN {
            return null
        }

        return FileType::Other
    }

    // Without replacing: a second name for the file, then the first removed.
    // The link fails with EEXIST when `to` is there, which is the answer
    // wanted; a directory cannot be linked (EPERM).
    priv fn rename_by_link(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr) panic(FsError!) {
        var a = CPath(from)
        var b = CPath(to)
        if a.invalid() || b.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        if unsafe posix_libc::linkat(
            from_dir.value as i32,
            unsafe a.c_ptr(),
            to_dir.value as i32,
            unsafe b.c_ptr(),
            0,
        ) == -1 {
            const code = cold::libc_code()
            if code == posix_errno::EPERM {
                panic Unsupported { code: code }
            }

            cold::fail_fs(code)
        }

        if unsafe posix_libc::unlinkat(
            from_dir.value as i32,
            unsafe a.c_ptr(),
            0,
        ) == -1 {
            cold::fs_errno()
        }
    }

    priv fn rename_plain(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr) panic(FsError!) {
        var a = CPath(from)
        var b = CPath(to)
        if a.invalid() || b.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        if unsafe posix_libc::renameat(
            from_dir.value as i32,
            unsafe a.c_ptr(),
            to_dir.value as i32,
            unsafe b.c_ptr(),
        ) == -1 {
            cold::fs_errno_trap()
        }
    }

    priv fn rename_at_posix(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        if no_replace {
            rename_by_link(from_dir, from, to_dir, to)
        } else {
            rename_plain(from_dir, from, to_dir, to)
        }
    }

    // realpath writes at most PATH_MAX bytes, which is 4096 or less on every target here
    priv fn canonicalize_posix(path: OsStr) panic(FsError!) -> OsString {
        var p = CPath(path)
        if p.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var out: [u8; 4096]
        const unsafe *r = unsafe posix_libc::realpath(
            unsafe p.c_ptr(),
            unsafe (&out[0] as unsafe *u8 as unsafe *c_char),
        )

        if r == &null {
            cold::fs_errno()
        }

        var view: [const u8;] = out[0..4096]
        return OsString::from_c_bytes(view)
    }
}

eval if defined!(__linux__) {
    priv inline fn statx_ns(t: linux_types::StatxTimestamp) -> i64 {
        return wide_ns(t.tv_sec, t.tv_nsec)
    }

    priv inline fn statx_created(mask: u32, t: linux_types::StatxTimestamp) -> i64? {
        if (mask & linux_misc::STATX_BTIME) == 0 {
            return null
        }

        return statx_ns(t)
    }

    // the path statx takes with AT_EMPTY_PATH: the descriptor itself is meant
    priv inline fn empty_path() -> unsafe *const c_char {
        return "".c_str()
    }

    // A kernel before 3.15 has no renameat2.
    priv fn rename_at_linux(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        rename_at_posix(from_dir, from, to_dir, to, no_replace)
    }

    priv eval DIR_BUF: usize = 32768
    // d_ino, d_off, d_reclen, d_type, then the name
    priv eval DIRENT_NAME: usize = 19

    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        var opts = OpenOptions { read: true }
        var p    = CPath(path)
        if p.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        loop {
            const fd = unsafe linux_sys::openat(
                posix_fcntl::AT_FDCWD,
                unsafe p.c_ptr(),
                posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC | posix_fcntl::O_DIRECTORY,
                0,
            )

            if (fd as usize) < cold::ERR_MIN {
                r._dir = fd
                break
            }

            cold::fs_neg_intr(fd)
        }

        r._buf = [u8]::with_len(DIR_BUF)
    }

    priv fn dir_close(dir: isize) {
        unsafe linux_sys::close(dir as i32)
    }

    priv fn dir_next(@inout r: DirReader) panic(FsError!) -> bool {
        loop {
            if r._at >= r._end {
                const n = unsafe linux_sys::getdents64(
                    r._dir as i32,
                    unsafe (&r._buf[0] as unsafe *u8 as unsafe *void),
                    DIR_BUF,
                )

                if (n as usize) >= cold::ERR_MIN {
                    cold::fs_neg_trap(n)
                }

                if n == 0 {
                    return false
                }

                r._at  = 0
                r._end = n as usize
            }

            var   view: [const u8;] = r._buf
            const rec               = r._at
            const len               = (view[rec + 16] as usize) | ((view[rec + 17] as usize) << 8)
            const kind              = view[rec + 18]
            r._at = rec + len
            const name = view[(rec + DIRENT_NAME)..(rec + len)]
            const text = name[0..nul_at(name)]
            if is_dots(text) {
                continue
            }

            r._name = OsString::from_bytes(text)
            r._type = dirent_type(kind)
            return true
        }
    }
} else if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        var p = CPath(path)
        if p.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var fd: i32 = -1
        loop {
            fd = unsafe posix_libc::openat(
                posix_fcntl::AT_FDCWD,
                unsafe p.c_ptr(),
                posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC | posix_fcntl::O_DIRECTORY,
                0,
            )

            if fd != -1 {
                break
            }

            cold::fs_errno_intr()
        }

        const unsafe *d = unsafe posix_libc::fdopendir(fd)
        if d == &null {
            const code = cold::libc_code()
            posix_libc::close(fd)
            cold::fail_fs(code)
        }

        r._dir = unsafe (d as usize) as isize
    }

    priv fn dir_close(dir: isize) {
        unsafe posix_libc::closedir(
            unsafe (dir as usize as unsafe *posix_types::Dir),
        )
    }

    priv fn dir_next(@inout r: DirReader) panic(FsError!) -> bool {
        const unsafe *d = unsafe (r._dir as usize as unsafe *posix_types::Dir)
        loop {
            // readdir returns null at the end and for an error: errno tells which
            posix_libc::set_err(0)
            const unsafe *e = unsafe posix_libc::readdir(d)
            if e == &null {
                const code = cold::libc_code()
                if code != 0 {
                    cold::fail_fs(code)
                }

                return false
            }

            const unsafe *name       = unsafe (&e->d_name[0] as unsafe *void as unsafe *const u8)
            var          n:    usize = 0
            unsafe {
                while *(name + n) != 0 {
                    ++n
                }
            }

            const text = unsafe Slice<const u8>(name, n)
            if is_dots(text) {
                continue
            }

            r._name = OsString::from_bytes(text)
            r._type = dirent_type(unsafe e->d_type)
            return true
        }
    }
}

eval if defined!(_WIN32) {
    // FILE_INFO_BY_HANDLE_CLASS, FINDEX_INFO_LEVELS and FINDEX_SEARCH_OPS
    // values. An enum's backing type is the C compiler's choice: int for
    // MSVC, unsigned for MinGW.
    eval if defined!(_MSC_VER) {
        priv eval ATTRIBUTE_TAG_INFO: i32 = 9
        priv eval END_OF_FILE_INFO:   i32 = 6
        priv eval FIND_INFO_BASIC:    i32 = 1
        priv eval FIND_NAME_MATCH:    i32 = 0
    } else {
        priv eval ATTRIBUTE_TAG_INFO: u32 = 9
        priv eval END_OF_FILE_INFO:   u32 = 6
        priv eval FIND_INFO_BASIC:    u32 = 1
        priv eval FIND_NAME_MATCH:    u32 = 0
    }

    priv eval SHARE_ALL: u32 = 7

    // A FILETIME counts 100 ns steps from 1601-01-01.
    priv fn filetime_ns(t: win_types::FILETIME) -> i64 {
        const steps = (((t.dwHighDateTime as u64) << 32) | (t.dwLowDateTime as u64)) as i64
        return (steps - 116444736000000000) * 100
    }

    // The path of the open directory `h`, as Win32 names it.
    priv fn handle_path(h: RawHandle) panic(FsError!) -> OsString {
        const unsafe *hh      = unsafe (h.value as usize as win_types::HANDLE)
        var          cap: u32 = 260
        loop {
            var buf = [u16]::with_len(cap as usize)
            const n = unsafe win::GetFinalPathNameByHandleW(
                hh,
                unsafe (&buf[0] as unsafe *u16 as unsafe *c_wchar),
                cap,
                winbase::FILE_NAME_NORMALIZED,
            )

            if n == 0 {
                cold::fs_sentinel_trap()
            }

            if n < cap {
                var view: [const u16;] = buf
                return OsString::from_wide(view[0..(n as usize)])
            }

            // too small: n is the size needed, terminator included
            cap = n + 1
        }
    }

    // The path Win32 takes for `path` under `dir`: `path` itself when `dir`
    // is the current directory or `path` is absolute, else the two joined.
    priv fn under(dir: RawHandle, path: OsStr) panic(FsError!) -> OsString {
        const b = path.bytes()
        const absolute = (b.size() >= 1 && (b[0] == 0x5C || b[0] == 0x2F))
            || (b.size() >= 2 && b[1] == 0x3A)
        if dir.value == -100 || absolute {
            return OsString::from_bytes(b)
        }

        const base         = handle_path(dir)
        var   joined: [u8]
        for c in base.bytes() {
            joined.push(c)
        }

        joined.push(0x5C)
        for c in b {
            joined.push(c)
        }

        return OsString::from_bytes(joined)
    }

    // Opens `path` to read what the file system records about it, the link
    // itself when `follow` does not hold.
    priv fn open_for_query(path: OsStr, follow: bool) panic(FsError!) -> Handle {
        var w = WPath(path)
        if w.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var flags = winbase::FILE_FLAG_BACKUP_SEMANTICS
        if !follow {
            flags = flags | winbase::FILE_FLAG_OPEN_REPARSE_POINT
        }

        const unsafe *h = unsafe win::CreateFileW(
            unsafe w.c_ptr(),
            winnt::FILE_READ_ATTRIBUTES,
            SHARE_ALL,
            &null,
            win_misc::OPEN_EXISTING,
            flags,
            &null,
        )

        if h == win::invalid_handle_value() {
            cold::fs_invalid()
        }

        return unsafe Handle::adopt(
            RawHandle { value: unsafe (h as usize) as isize },
        )
    }

    // The kind of the object with attributes `attrs`. A reparse point is a
    // link only when its tag says so: cloud placeholders and other filters
    // use reparse points too.
    priv fn attr_type(attrs: u32, tag: u32) -> FileType {
        if (attrs & winnt::FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
            if tag == winnt::IO_REPARSE_TAG_SYMLINK || tag == winnt::IO_REPARSE_TAG_MOUNT_POINT {
                return FileType::Symlink
            }
        }

        if (attrs & winnt::FILE_ATTRIBUTE_DIRECTORY) != 0 {
            return FileType::Dir
        }

        return FileType::File
    }

    priv fn open_at_windows(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
        // an appending handle cannot also cut the file: Windows would need the right append drops
        if opts.append && opts.truncate {
            cold::fail_fs(winerror::ERROR_INVALID_PARAMETER as i32)
        }

        const full = under(dir, path)
        var   w    = WPath(full.as_os_str())
        if w.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var flags = winbase::FILE_FLAG_BACKUP_SEMANTICS
        if opts.overlapped {
            flags = flags | winbase::FILE_FLAG_OVERLAPPED
        }

        const unsafe *h = unsafe win::CreateFileW(
            unsafe w.c_ptr(),
            opts.to_access(),
            SHARE_ALL,
            &null,
            opts.to_disposition(),
            flags,
            &null,
        )

        if h == win::invalid_handle_value() {
            cold::fs_invalid_trap()
        }

        return unsafe Handle::adopt(
            RawHandle { value: unsafe (h as usize) as isize },
        )
    }

    priv fn handle_metadata_windows(h: RawHandle) panic(FsError!) -> Metadata {
        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        var info: win_types::BY_HANDLE_FILE_INFORMATION
        if unsafe win::GetFileInformationByHandle(hh, unsafe &info) == 0 {
            cold::fs_bool_trap()
        }

        var tag: [u32; 2] = [0, 0]
        if (info.dwFileAttributes & winnt::FILE_ATTRIBUTE_REPARSE_POINT) != 0 {
            unsafe win::GetFileInformationByHandleEx(
                hh,
                unsafe (ATTRIBUTE_TAG_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
                unsafe (&tag[0] as unsafe *u32 as unsafe *void),
                8,
            )
        }

        var mode: u16 = 0o666
        if (info.dwFileAttributes & winnt::FILE_ATTRIBUTE_READONLY) != 0 {
            mode = 0o444
        }

        return Metadata {
            file_type: attr_type(info.dwFileAttributes, tag[1]),
            size:      ((info.nFileSizeHigh as u64) << 32) | (info.nFileSizeLow as u64),
            modified:  filetime_ns(info.ftLastWriteTime),
            accessed:  filetime_ns(info.ftLastAccessTime),
            created:   filetime_ns(info.ftCreationTime),
            mode:      mode,
        }
    }

    priv fn metadata_at_windows(dir: RawHandle, path: OsStr, follow: bool) panic(FsError!) -> Metadata {
        const full = under(dir, path)
        var   h    = open_for_query(full.as_os_str(), follow)
        return handle_metadata_windows(h.raw())
    }

    priv fn file_type_windows(path: OsStr, follow: bool) panic(FsError!) -> FileType {
        return metadata_at_windows(cwd(), path, follow).file_type
    }

    priv fn size_windows(path: OsStr) panic(FsError!) -> u64 {
        return metadata_at_windows(cwd(), path, true).size
    }

    priv fn seek_windows(h: RawHandle, offset: i64, whence: Whence) panic(FsError!) -> u64 {
        const unsafe *hh                            = unsafe (h.value as usize as win_types::HANDLE)
        var          want: win_types::LARGE_INTEGER
        var          got:  win_types::LARGE_INTEGER
        want.QuadPart = offset
        // FILE_BEGIN, FILE_CURRENT and FILE_END are 0, 1 and 2, in Whence's order
        if unsafe win::SetFilePointerEx(hh, want, unsafe &got, whence as u8) == 0 {
            cold::fs_bool_trap()
        }

        return to_u64(got.QuadPart)
    }

    priv fn set_len_windows(h: RawHandle, size: u64) panic(FsError!) {
        const unsafe *hh      = unsafe (h.value as usize as win_types::HANDLE)
        var          end: i64 = size as i64
        if unsafe win::SetFileInformationByHandle(
            hh,
            unsafe (END_OF_FILE_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
            unsafe (&end as unsafe *i64 as unsafe *void),
            8,
        ) == 0 {
            cold::fs_bool_trap()
        }
    }

    priv fn remove_at_windows(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!) {
        const full = under(dir, path)
        var   w    = WPath(full.as_os_str())
        if w.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        if is_dir {
            if unsafe win::RemoveDirectoryW(unsafe w.c_ptr()) == 0 {
                cold::fs_bool()
            }

            return
        }

        if unsafe win::DeleteFileW(unsafe w.c_ptr()) != 0 {
            return
        }

        const code = cold::win_code()
        // a read-only file refuses to go: POSIX removes it, so the bit is cleared and the call made again
        if code == winerror::ERROR_ACCESS_DENIED as i32 {
            const attrs = unsafe win::GetFileAttributesW(unsafe w.c_ptr())
            if attrs != win_misc::INVALID_FILE_ATTRIBUTES
                && (attrs & winnt::FILE_ATTRIBUTE_READONLY) != 0 {
                unsafe win::SetFileAttributesW(
                    unsafe w.c_ptr(),
                    attrs & ~winnt::FILE_ATTRIBUTE_READONLY,
                )

                if unsafe win::DeleteFileW(unsafe w.c_ptr()) != 0 {
                    return
                }
            }
        }

        cold::fail_fs(code)
    }

    priv fn rename_at_windows(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        const a  = under(from_dir, from)
        const b  = under(to_dir, to)
        var   wa = WPath(a.as_os_str())
        var   wb = WPath(b.as_os_str())
        if wa.invalid() || wb.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var flags: u32 = 0
        if !no_replace {
            flags = winbase::MOVEFILE_REPLACE_EXISTING
        }

        if unsafe win::MoveFileExW(unsafe wa.c_ptr(), unsafe wb.c_ptr(), flags) == 0 {
            cold::fs_bool()
        }
    }

    // A link's target sits in its reparse data: a tag, lengths, then for a
    // symbolic link four offsets and lengths and a flags word, for a mount
    // point the four alone, each followed by the UTF-16 text they index.
    priv fn read_link_windows(path: OsStr) panic(FsError!) -> OsString {
        var h = open_for_query(path, false)
        const unsafe *hh = unsafe (h.raw().value as usize as win_types::HANDLE)
        var buf      = [u16]::with_len(8192)
        var got: u32 = 0
        if unsafe win::DeviceIoControl(
            hh,
            winioctl::FSCTL_GET_REPARSE_POINT as u32,
            &null,
            0,
            unsafe (&buf[0] as unsafe *u16 as unsafe *void),
            16384,
            unsafe &got,
            &null,
        ) == 0 {
            cold::fs_bool()
        }

        var   view: [const u16;] = buf
        const tag                = (view[0] as u32) | ((view[1] as u32) << 16)
        var   text: usize        = 0
        if tag == winnt::IO_REPARSE_TAG_SYMLINK {
            text = 10
        } else if tag == winnt::IO_REPARSE_TAG_MOUNT_POINT {
            text = 8
        } else {
            // a reparse point that is no link
            cold::fail_fs(winerror::ERROR_NOT_A_REPARSE_POINT as i32)
        }

        // words 4 and 5: where the substitute name starts and how long it is, in bytes
        const start = text + (view[4] as usize) / 2
        const len   = (view[5] as usize) / 2
        var   name  = view[start..(start + len)]
        // the substitute name is an NT path: \??\C:\dir is C:\dir to Win32
        if name.size() >= 4
            && name[0] == 0x5C
            && name[1] == 0x3F
            && name[2] == 0x3F
            && name[3] == 0x5C {
            name = name[4..name.size()]
        }

        return OsString::from_wide(name)
    }

    priv fn canonicalize_windows(path: OsStr) panic(FsError!) -> OsString {
        var   h    = open_for_query(path, true)
        const full = handle_path(h.raw())
        // the answer comes as \\?\C:\dir or \\?\UNC\server\share: the plain form is returned
        const b = full.bytes()
        if b.size() >= 8 && b[0] == 0x5C && b[1] == 0x5C && b[2] == 0x3F && b[3] == 0x5C {
            if b[4] == 0x55 && b[5] == 0x4E && b[6] == 0x43 && b[7] == 0x5C {
                var unc: [u8]
                unc.push(0x5C)
                for c in b[7..b.size()] {
                    unc.push(c)
                }

                return OsString::from_bytes(unc)
            }

            return OsString::from_bytes(b[4..b.size()])
        }

        return OsString::from_bytes(b)
    }

    priv fn set_mode_windows(path: OsStr, mode: u16) panic(FsError!) {
        var w = WPath(path)
        if w.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        const attrs = unsafe win::GetFileAttributesW(unsafe w.c_ptr())
        if attrs == win_misc::INVALID_FILE_ATTRIBUTES {
            cold::fs_sentinel()
        }

        var next = attrs | winnt::FILE_ATTRIBUTE_READONLY
        if (mode & 0o222) != 0 {
            next = attrs & ~winnt::FILE_ATTRIBUTE_READONLY
        }

        if next != attrs && unsafe win::SetFileAttributesW(unsafe w.c_ptr(), next) == 0 {
            cold::fs_bool()
        }
    }

    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        var pattern: [u8]
        for c in path.bytes() {
            pattern.push(c)
        }

        pattern.push(0x5C)
        pattern.push(0x2A)
        var view: [const u8;] = pattern
        var w                 = WPath(OsStr::from_bytes(view))
        if w.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var data: win_types::WIN32_FIND_DATAW
        const unsafe *h = unsafe win::FindFirstFileExW(
            unsafe w.c_ptr(),
            unsafe (FIND_INFO_BASIC as win_types::FINDEX_INFO_LEVELS),
            unsafe (&data as unsafe *void),
            unsafe (FIND_NAME_MATCH as win_types::FINDEX_SEARCH_OPS),
            &null,
            minwinbase::FIND_FIRST_EX_LARGE_FETCH,
        )

        if h == win::invalid_handle_value() {
            cold::fs_invalid()
        }

        r._dir = unsafe (h as usize) as isize
        keep(&r, &data)
        r._held = true
    }

    priv fn dir_close(dir: isize) {
        unsafe win::FindClose(unsafe (dir as usize as win_types::HANDLE))
    }

    // Records the entry in `data` as the reader's current one.
    priv fn keep(@inout r: DirReader, @inout data: win_types::WIN32_FIND_DATAW) {
        var n: usize = 0
        while n < 260 && data.cFileName[n] as u16 != 0 {
            ++n
        }

        const unsafe *p = unsafe (&data.cFileName[0] as unsafe *void as unsafe *const u16)
        r._name = OsString::from_wide(unsafe Slice<const u16>(p, n))
        r._type = attr_type(data.dwFileAttributes, data.dwReserved0)
        if (data.dwFileAttributes & winnt::FILE_ATTRIBUTE_REPARSE_POINT) != 0
            && r._type != FileType::Symlink {
            r._type = FileType::Other
        }
    }

    priv fn dir_next(@inout r: DirReader) panic(FsError!) -> bool {
        loop {
            if r._held {
                r._held = false
            } else {
                var data: win_types::WIN32_FIND_DATAW
                if unsafe win::FindNextFileW(
                    unsafe (r._dir as usize as win_types::HANDLE),
                    unsafe &data,
                ) == 0 {
                    const code = cold::win_code()
                    if code == winerror::ERROR_NO_MORE_FILES as i32 {
                        return false
                    }

                    cold::fail_fs(code)
                }

                keep(&r, &data)
            }

            if !is_dots(r._name.bytes()) {
                return true
            }
        }
    }
}
