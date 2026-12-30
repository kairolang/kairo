/// --- The Kairo Project ------------------------------- Lib/sys/fs.k --- ///
///
///   sys::fs: files, directories and links, named by `OsStr` paths. Every
///   call that takes a path also has a form that takes a directory handle
///   and a path under it (`open_at`, `create_dir_at`, `metadata_at`,
///   `rename_at`, `remove_at`): a walk of a tree then resolves each directory
///   once, and nothing can swap a directory between the check and the use. `cwd()` is
///   the handle that means the current directory, and the plain forms are
///   those calls on it.
///
///   On Windows the `_at` calls go through NtCreateFile and
///   NtSetInformationFile, which take the directory handle itself. NT resolves
///   no "." or ".." there, so a path holding either is turned back into the
///   handle's path joined with the name, since Win32 takes a path alone: such a
///   call resolves the directories of that path again.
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
import module::handle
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

// wasi-libc's calls, under the names the code shared with the POSIX targets uses
eval if defined!(__wasi__) {
    import os::wasi::errno_values as posix_errno
    import os::wasi::libc as posix_libc
    import os::wasi::misc as posix_fcntl
    import os::wasi::misc as posix_misc
    import os::wasi::types as posix_types
}

eval if defined!(__APPLE__) {
    import os::darwin::libc as darwin_libc
}

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::shim as linux_shim
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}

eval if defined!(__UEFI__) {
    import os::uefi::image as efi_image
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

eval if backend!(legacy16, legacy) {
    import module::standin::fat as standin_fat
}

eval if backend!(wasip2, wasi, uefi, legacy16, legacy) {
    import module::standin::pipe as standin_pipe
}

eval if backend!(uefi, legacy16, legacy) {
    import module::sync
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
    import os::windows::winternl as winternl
}

/// What kind of object a path names.
pub enum FileType derives u8 { File, Dir, Symlink, Other }
//@ enum FileType from linux, posix, wasi: mode & S_IFMT: S_IFREG => .File, S_IFDIR => .Dir, S_IFLNK => .Symlink, _ => .Other

/// What the file system records about a file. Times are nanoseconds since
/// 1970-01-01 UTC.
pub struct Metadata {
    /// What the entry is.
    pub var file_type: FileType
    /// The size in bytes.
    pub var size: u64
    /// The last content change, in nanoseconds since 1970-01-01 UTC.
    pub var modified: i64
    /// The last read, in nanoseconds since 1970-01-01 UTC.
    pub var accessed: i64
    /// Null where the file system keeps no creation time.
    pub var created: i64?
    /// The permission bits. On Windows, UEFI and a legacy BIOS 0o444 for a read-only file,
    /// else 0o666; WASI keeps none and reports 0.
    pub var mode: u16
    //@ from linux statx: file_type = file_type_from(stx_mode), size = stx_size, modified = statx_ns(stx_mtime),
    //@+   accessed = statx_ns(stx_atime), created = statx_created(stx_mask, stx_btime), mode = stx_mode & 0o7777
    //@ from posix, wasi stat: file_type = file_type_from(st_mode), size = to_u64(st_size), modified = ts_ns(st_mtim),
    //@+   accessed = ts_ns(st_atim), created = null, mode = low_mode(st_mode)
    //@ from darwin stat: file_type = file_type_from(st_mode), size = to_u64(st_size), modified = ts_ns(st_mtimespec),
    //@+   accessed = ts_ns(st_atimespec), created = ts_ns(st_birthtimespec), mode = low_mode(st_mode)
    //@ from freebsd, netbsd stat: file_type = file_type_from(st_mode), size = to_u64(st_size), modified = ts_ns(st_mtim),
    //@+   accessed = ts_ns(st_atim), created = birth_ns(st_birthtim), mode = low_mode(st_mode)
}

// The flag of a directory handle that only reaches what is under it: nothing
// is read through it, so a directory with no read permission opens.
eval if defined!(__linux__) {
    import os::linux::fcntl as linux_fcntl
    priv eval SEARCH_ONLY: i32 = linux_fcntl::O_PATH
} else if defined!(__APPLE__) {
    import os::darwin::fcntl as darwin_fcntl
    priv eval SEARCH_ONLY: i32 = darwin_fcntl::O_SEARCH
} else if defined!(__FreeBSD__) {
    import os::freebsd::fcntl as freebsd_fcntl
    priv eval SEARCH_ONLY: i32 = freebsd_fcntl::O_SEARCH
} else if defined!(__NetBSD__) {
    // its open takes O_SEARCH away again: the directory opens as with `read`
    priv eval SEARCH_ONLY: i32 = posix_fcntl::O_RDONLY
} else if defined!(__wasi__) {
    // no read permission to lack: the directory opens as with `read`
    import os::wasi::misc as wasi_misc
    priv eval SEARCH_ONLY: i32 = wasi_misc::O_RDONLY
}

/// How a file is opened. A field left out of the literal keeps its default,
/// so `OpenOptions { }` opens an existing file for reading. `read` stays true
/// unless it is set to false: `OpenOptions { write: true }` opens for both.
///
/// \example
/// ```kairo
/// import std::io::println
/// import sys::error::*
/// import sys::fs
/// import sys::handle
/// import sys::os_str::OsStr
///
/// fn save(const path: string, const text: string) panic(FsError!) {
///     var file = fs::open(
///         OsStr::of(path),
///         fs::OpenOptions { read: false, write: true, create: true, truncate: true },
///     )
///
///     var bytes = text.bytes()
///     var at: usize = 0
///     while at < bytes.size() {
///         // One call may take fewer bytes than it is given.
///         at += handle::write(file.raw(), bytes[at..])
///     }
///
///     handle::close(file)
/// }
///
/// fn main() {
///     try {
///         save("out.txt", "saved\n")
///     } catch {
///         println("cannot write out.txt")
///     }
/// }
/// ```
pub struct OpenOptions {
    /// Open for reading. `false` with `directory` asks for a handle that only
    /// reaches what is under the directory.
    pub var read: bool = true
    /// Open for writing.
    pub var write: bool = false
    /// Every write goes to the end of the file; `handle::write_at` says what
    /// one with an offset does.
    pub var append: bool = false
    /// Cut an existing file to length 0 when it is opened.
    pub var truncate: bool = false
    /// Make the file when it is not there.
    pub var create: bool = false
    /// Make the file and fail with `AlreadyExists` when it is there.
    pub var create_new: bool = false
    /// The permission bits of a file this call makes, before the umask.
    pub var mode: u16 = 0o666
    /// Open for `sys::poll` (Windows; other targets need nothing at open).
    pub var overlapped: bool = false
    /// Fail when the last component of the path is a symbolic link, or on
    /// Windows a junction or another reparse point that names another object:
    /// `IoError` with kind `FilesystemLoop`. Links earlier in the path are
    /// followed. The refusal is made by the open itself, so a link put there
    /// by another process is refused too. A separator at the end of a path
    /// asks the OS to follow the last link, so such a path raises `IoError`
    /// with kind `InvalidInput`; "/" and a drive root such as "C:\\" are not
    /// refused. With `create_new` a link raises `AlreadyExists`, as any entry
    /// does. The volumes of UEFI and a legacy BIOS have no links.
    pub var nofollow: bool = false
    /// Fail with `IoError` kind `NotADirectory` when the path names no
    /// directory. A link is followed to what it names, unless `nofollow`
    /// holds: the link itself is no directory. A directory is never opened
    /// for writing: with `write`, `append`, `truncate`, `create` or
    /// `create_new` the open raises `IoError` kind `InvalidInput` and
    /// touches nothing.
    ///
    /// With `read: false` the handle only reaches what is under the
    /// directory, so it opens one the program may search but not read. The
    /// `_at` calls and `handle_metadata` work through it; reading, writing and
    /// syncing through the handle raise `PermissionDenied`, and so do
    /// `set_times`, the locks and `handle_set_mode` outside Windows.
    /// NetBSD has no such handle, and WASI, UEFI and a legacy BIOS have no
    /// read permission: they open the directory as they do with `read`.
    pub var directory: bool = false
    //@ flags linux, posix, wasi: true => O_CLOEXEC, read & !write & !append => O_RDONLY, (write | append) & !read => O_WRONLY,
    //@+   !read & directory => SEARCH_ONLY,
    //@+   read & (write | append) => O_RDWR, append => O_APPEND, truncate => O_TRUNC, create => O_CREAT,
    //@+   create_new => O_CREAT | O_EXCL, nofollow => O_NOFOLLOW, directory => O_DIRECTORY
    //@ flags windows access: read => GENERIC_READ, write & !append => GENERIC_WRITE,
    //@+   append => FILE_GENERIC_WRITE & ~FILE_WRITE_DATA, !read & directory => FILE_TRAVERSE
    // with nofollow the open cuts nothing: what it opens may be a link, so
    // check_opened truncates once the handle has passed
    //@ flags windows disposition: create_new => CREATE_NEW, create & truncate & !nofollow => CREATE_ALWAYS,
    //@+   create => OPEN_ALWAYS, truncate & !nofollow => TRUNCATE_EXISTING, _ => OPEN_EXISTING
    //@ flags windows nt_disposition: create_new => FILE_CREATE, create & truncate & !nofollow => FILE_OVERWRITE_IF,
    //@+   create => FILE_OPEN_IF, truncate & !nofollow => FILE_OVERWRITE, _ => FILE_OPEN
}

/// Where `seek` counts from.
pub enum Whence derives u8 { Start, Current, End }

/// The handle that means "the current directory" in the `_at` calls.
/// Borrowed: never close it.
//@ posix, wasi: => RawHandle { value: AT_FDCWD as isize }
//@ windows, uefi, legacy: => RawHandle { value: -100 }
pub inline fn cwd() -> RawHandle

/// Opens `path`, taken under directory `dir` unless it is absolute. The
/// handle is not inherited by a program the process starts later. A `dir`
/// that is no directory, a pipe end among them, raises `NotADirectory`.
//@ linux, darwin, wasi: openat(dir, path, opts, opts.mode); on ELOOP => open_refused(dir, path, opts)
//@ freebsd: openat(dir, path, opts, opts.mode); on ELOOP | EMLINK => open_refused(dir, path, opts)
//@ netbsd:  openat(dir, path, opts, opts.mode); on ELOOP | EFTYPE => open_refused(dir, path, opts)
//@ windows, uefi, legacy: hand
//@ wasi:    if standin_pipe::is_pipe(dir.value) => raise posix_errno::ENOTDIR
//@ posix, wasi, windows, uefi, legacy: if opts.directory && (opts.write || opts.append || opts.truncate || opts.create || opts.create_new) => raise cold::invalid_input()
//@ posix, wasi, windows, uefi, legacy: if opts.nofollow && separator_after_name(path) => raise cold::invalid_input()
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub inline fn open_at(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle

/// Opens `path`. The file closes when the returned handle is dropped.
/// `handle::read` and `handle::write` take its `raw()`.
///
/// \example
/// ```kairo
/// import std::io::println
/// import sys::fs
/// import sys::handle
/// import sys::os_str::OsStr
///
/// fn read_text(const path: string) panic -> string {
///     var file = fs::open(OsStr::of(path), fs::OpenOptions { read: true })
///     var bytes: [u8]
///     var chunk: [u8; 4096]
///     loop {
///         var n = handle::read(file.raw(), &chunk)
///         if n == 0 { break }
///         bytes.extend_from(chunk[0..n])
///     }
///     return string::try_from_utf8(bytes)
/// }
///
/// fn main() {
///     try {
///         println(read_text("notes.txt"))
///     } catch {
///         println("cannot read notes.txt")
///     }
/// }
/// ```
@always_inline
pub inline fn open(path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
    return open_at(cwd(), path, opts)
}

/// What the file system records about `path` under `dir`. With `follow` a
/// symbolic link is followed to what it names; without, the link itself is
/// described.
//@ linux:   statx(dir, path, nofollow(follow), STATX_BASIC_STATS | STATX_BTIME, out)
//@+         | fstatat(dir, path, out, nofollow(follow))
//@ posix, wasi: fstatat(dir, path, out, nofollow(follow))
//@ windows, uefi, legacy: hand
//@ wasi:    if standin_pipe::is_pipe(dir.value) || holds_a_file(dir) => raise posix_errno::ENOTDIR
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub inline fn metadata_at(dir: RawHandle, path: OsStr, follow: bool) panic(FsError!) -> Metadata

/// What the file system records about `path`.
@always_inline
pub inline fn metadata(path: OsStr, follow: bool) panic(FsError!) -> Metadata {
    return metadata_at(cwd(), path, follow)
}

/// What the file system records about the open file `h`. A pipe is
/// `FileType::Other`; a pipe end of `sys::pipe` on WASI or with no OS
/// holds 0 bytes, with no times and no permission bits.
//@ linux:   statx(h, empty_path(), AT_EMPTY_PATH, STATX_BASIC_STATS | STATX_BTIME, out) | fstat(h, out)
//@ posix, wasi: fstat(h, out)
//@ windows, uefi, legacy: hand
//@ wasi, uefi, legacy: if standin_pipe::is_pipe(h.value) => pipe_metadata()
pub inline fn handle_metadata(h: RawHandle) panic(FsError!) -> Metadata

/// Whether `path` names something. A question, not an operation: any
/// failure, a refused search included, answers false.
//@ linux:   faccessat(AT_FDCWD, path, F_OK) => true
//@ posix, wasi: faccessat(AT_FDCWD, path, F_OK, 0) => true
//@ windows: GetFileAttributesW(path) => true
//@ uefi, legacy: hand
//@ on any => false
//@ wasi:    if path.size() == 0 => false
pub inline fn exists(path: OsStr) -> bool

/// What kind of object `path` names, asking the OS for nothing else.
//@ linux:   statx(AT_FDCWD, path, nofollow(follow), STATX_TYPE, out st) => file_type_from(st.stx_mode)
//@+         | fstatat(AT_FDCWD, path, out st, nofollow(follow)) => file_type_from(st.st_mode)
//@ posix, wasi: fstatat(AT_FDCWD, path, out st, nofollow(follow)) => file_type_from(st.st_mode)
//@ windows, uefi, legacy: hand
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub fn file_type(path: OsStr, follow: bool) panic(FsError!) -> FileType

/// The size of the file `path` names, in bytes, asking the OS for nothing
/// else. A symbolic link is followed.
//@ linux:   statx(AT_FDCWD, path, 0, STATX_SIZE, out st) => st.stx_size
//@+         | fstatat(AT_FDCWD, path, out st, 0) => to_u64(st.st_size)
//@ posix, wasi: fstatat(AT_FDCWD, path, out st, 0) => to_u64(st.st_size)
//@ windows, uefi, legacy: hand
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub fn size(path: OsStr) panic(FsError!) -> u64

/// Moves the position of `h` and returns the new one, counted from the start.
/// A pipe has no position: `IoError` with kind `InvalidInput`.
//@ posix, wasi: libc::lseek(h, offset, whence as u8) => to_u64(r)
//@ windows, uefi, legacy: hand
//@ wasi, uefi, legacy: if standin_pipe::is_pipe(h.value) => raise cold::invalid_input()
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
pub inline fn seek(h: RawHandle, offset: i64, whence: Whence) panic(FsError!) -> u64

/// Makes the file `h` exactly `size` bytes long: cut, or grown with zeros.
/// A pipe raises `IoError` with kind `InvalidInput`.
//@ posix, wasi: ftruncate(h, size as i64)
//@ windows, uefi, legacy: hand
//@ wasi, uefi, legacy: if standin_pipe::is_pipe(h.value) => raise cold::invalid_input()
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
pub fn set_len(h: RawHandle, size: u64) panic(FsError!)

/// Waits until the contents and the metadata of `h` are on the device.
/// On macOS this asks the drive to empty its own cache too. A pipe raises
/// `IoError` with kind `InvalidInput`.
//@ darwin:  libc::fcntl(h, F_FULLFSYNC, 0)
//@ posix, wasi: fsync(h)
//@ windows: FlushFileBuffers(h)
//@ uefi, legacy: hand
//@ wasi, uefi, legacy: if standin_pipe::is_pipe(h.value) => raise cold::invalid_input()
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn sync_all(h: RawHandle) panic(FsError!)

/// Waits until the contents of `h` are on the device; metadata that is not
/// needed to read them back may wait. A pipe raises `IoError` with kind
/// `InvalidInput`.
//@ darwin:  libc::fcntl(h, F_FULLFSYNC, 0)
//@ posix, wasi: fdatasync(h)
//@ windows: FlushFileBuffers(h)
//@ uefi:    => sync_all_uefi(h)
//@ legacy:  => sync_all_legacy(h)
//@ wasi, uefi, legacy: if standin_pipe::is_pipe(h.value) => raise cold::invalid_input()
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn sync_data(h: RawHandle) panic(FsError!)

/// Makes the directory `path`, taken under directory `dir` unless it is
/// absolute. `mode` is its permission bits before the umask; Windows, UEFI
/// and FAT on a legacy BIOS have none and ignore it. An entry of that name, a
/// link included, raises `AlreadyExists` and is not followed. A `dir` that is
/// no directory, a pipe end among them, raises `NotADirectory`. A "." or ".."
/// part is resolved as in any path and can lead out of `dir`, except on WASI,
/// where that raises `PermissionDenied`; on Windows a path holding one is
/// taken from the path of `dir`, not from its handle. A separator at the end
/// changes nothing.
//@ posix, wasi: mkdirat(dir, path, mode)
//@ windows, uefi, legacy: hand
//@ wasi:    if standin_pipe::is_pipe(dir.value) || holds_a_file(dir) => raise posix_errno::ENOTDIR
//@ posix, wasi, windows, uefi: if separator_after_name(path) => create_dir_at(dir, without_end_separators(path), mode)
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub fn create_dir_at(dir: RawHandle, path: OsStr, mode: u16) panic(FsError!)

/// Makes the directory `path`, as `create_dir_at` does.
pub fn create_dir(path: OsStr, mode: u16) panic(FsError!) {
    create_dir_at(cwd(), path, mode)
}

/// Removes `path` under `dir`: a directory, which must be empty, when
/// `is_dir` holds, else a file or a link. Where a handle still has the entry
/// open, Windows frees the name at once on a file system that can (NTFS from
/// Windows 10 1809); on another one, and for a path with a "." or ".." part, it
/// goes as `remove_file` says. Such a path is also taken from the path of
/// `dir` there, not from its handle.
//@ posix, wasi: unlinkat(dir, path, AT_REMOVEDIR * (is_dir as i32))
//@ windows, uefi, legacy: hand
//@ wasi:    if standin_pipe::is_pipe(dir.value) || holds_a_file(dir) => raise posix_errno::ENOTDIR
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
//@ windows: if path.size() == 0 && dir.value == cwd().value => raise winerror::ERROR_PATH_NOT_FOUND as i32
pub fn remove_at(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!)

/// Removes the file or link `path`. Where a handle still has it open, Windows
/// (older than 10 1903, and Wine) keeps the name until the last handle closes.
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
/// do: that raises `Unsupported`. On UEFI and a legacy BIOS, replacing an
/// existing `to` is not atomic: it is removed first. If the move then fails, or
/// the power does, `to` is lost; on a full disk both can be lost. On UEFI a
/// rename that changes only the case of a name succeeds and leaves the name as
/// it was. On Windows a path with a "." or ".." part is taken from the path of
/// its directory, not from the handle.
//@ linux:   renameat2(from_dir, from, to_dir, to, RENAME_NOREPLACE * (no_replace as u32)) | hand
//@ posix, wasi, windows, uefi, legacy: hand
//@ wasi:    if standin_pipe::is_pipe(from_dir.value) || standin_pipe::is_pipe(to_dir.value) => raise posix_errno::ENOTDIR
//@ wasi:    if holds_a_file(from_dir) || holds_a_file(to_dir) => raise posix_errno::ENOTDIR
//@ wasi:    if from.size() == 0 || to.size() == 0 => raise posix_errno::ENOENT
pub fn rename_at(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!)

/// Renames `from` to `to`, as `rename_at` does. On UEFI and a legacy BIOS,
/// replacing an existing `to` is not atomic. If the move then fails, or the
/// power does, `to` is lost; on a full disk both can be lost.
pub fn rename(from: OsStr, to: OsStr, no_replace: bool) panic(FsError!) {
    rename_at(cwd(), from, cwd(), to, no_replace)
}

/// Makes `link` a second name of the file `existing`.
//@ posix, wasi: linkat(AT_FDCWD, existing, AT_FDCWD, link, 0)
//@ windows: CreateHardLinkW(link, existing, null)
//@ uefi:    unavailable "UEFI's file systems (FAT) have no links"
//@ legacy:  unavailable "FAT has no links"
//@ wasi:    if existing.size() == 0 || link.size() == 0 => raise posix_errno::ENOENT
pub fn hard_link(existing: OsStr, link: OsStr) panic(FsError!)

/// Makes `link` a symbolic link to `target`. Windows must be told whether
/// the target is a directory, and refuses without developer mode or the
/// privilege (`PermissionDenied`).
//@ posix, wasi: symlinkat(target, AT_FDCWD, link)
//@ windows: CreateSymbolicLinkW(link, target, SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE | SYMBOLIC_LINK_FLAG_DIRECTORY * (target_is_dir as u32))
//@ uefi:    unavailable "UEFI's file systems (FAT) have no links"
//@ legacy:  unavailable "FAT has no links"
//@ wasi:    if target.size() == 0 || link.size() == 0 => raise posix_errno::ENOENT
//@ windows: if target.size() == 0 || link.size() == 0 => raise winerror::ERROR_PATH_NOT_FOUND as i32
pub fn symlink(target: OsStr, link: OsStr, target_is_dir: bool) panic(FsError!)

/// What the symbolic link `path` points at.
//@ posix, wasi: readlinkat(AT_FDCWD, path, out buf[], cap)
//@ windows: hand
//@ uefi:    unavailable "UEFI's file systems (FAT) have no links"
//@ legacy:  unavailable "FAT has no links"
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub fn read_link(path: OsStr) panic(FsError!) -> OsString

/// The absolute path of `path` with every link followed and every "." and
/// ".." resolved. The path must exist.
//@ posix, wasi, windows, uefi, legacy: hand
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
pub fn canonicalize(path: OsStr) panic(FsError!) -> OsString

/// The current directory of the process.
//@ posix, wasi: getcwd(out buf[], cap)
//@ windows: GetCurrentDirectoryW(cap, out buf[])
//@ uefi, legacy: => current_dir_noos()
pub fn current_dir() panic(FsError!) -> OsString

/// Makes `path` the current directory of the process.
//@ posix, wasi: chdir(path)
//@ windows: SetCurrentDirectoryW(path)
//@ uefi, legacy: hand
//@ wasi:    if path.size() == 0 => raise posix_errno::ENOENT
//@ windows: if path.size() == 0 => raise winerror::ERROR_PATH_NOT_FOUND as i32
pub fn set_current_dir(path: OsStr) panic(FsError!)

/// Sets the permission bits of `path`. Windows keeps one of them: a mode
/// with no write bit makes the file read-only. Not on WASI, which has no
/// permission bits.
//@ linux:   fchmodat(AT_FDCWD, path, mode)
//@ posix:   fchmodat(AT_FDCWD, path, mode, 0)
//@ windows: hand
//@ wasi:    unavailable "WASI has no permission bits"
//@ uefi:    unavailable "UEFI keeps no permission bits: a file's EFI_FILE_READ_ONLY attribute is all it has"
//@ legacy:  unavailable "FAT keeps no permission bits: the read-only attribute is all it has"
pub fn set_mode(path: OsStr, mode: u16) panic(FsError!)

/// Sets the permission bits of the open file `h`, as `set_mode` does, without
/// looking a name up again, so no other object can take the file's place.
/// Windows keeps one of them: a mode with no write bit makes the file
/// read-only. Not on WASI, which has no permission bits.
//@ posix:   fchmod(h, mode)
//@ windows: hand
//@ wasi:    unavailable "WASI has no permission bits"
//@ uefi:    unavailable "UEFI keeps no permission bits: a file's EFI_FILE_READ_ONLY attribute is all it has"
//@ legacy:  unavailable "FAT keeps no permission bits: the read-only attribute is all it has"
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn handle_set_mode(h: RawHandle, mode: u16) panic(FsError!)

/// Sets the access and modification times of the open file `h`, in
/// nanoseconds since 1970-01-01 UTC. A null time is left as it is. Windows
/// keeps 100 ns steps, so a time reads back rounded down to a multiple of 100.
/// A pipe end of `sys::pipe` on WASI or with no OS keeps no times: nothing
/// changes, as for a POSIX pipe.
//@ posix, wasi, windows, uefi, legacy: hand
//@ wasi, uefi, legacy: if standin_pipe::is_pipe(h.value) => nop
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn set_times(h: RawHandle, accessed: i64?, modified: i64?) panic(FsError!)

/// Whether a file lock lets other handles hold a shared lock beside it.
pub enum LockKind derives u8 { Shared, Exclusive }

/// Locks the whole file `h`, waiting while another handle holds a lock
/// that conflicts. The lock belongs to the open file: a second handle in
/// the same process conflicts too. It ends with `unlock` or when the last
/// handle to the open file is closed. On POSIX targets it binds only
/// programs that lock too; on Windows it also stops reads and writes. Not on
/// WASI, which has no file locks (`try_lock` and `unlock` neither).
//@ posix:   flock(h, lock_op(kind, false))
//@ windows: hand
//@ wasi:    unavailable "WASI has no file locks"
//@ uefi:    unavailable "UEFI's file protocol has no locks"
//@ legacy:  unavailable "FAT has no file locks"
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn lock(h: RawHandle, kind: LockKind) panic(FsError!)

/// Locks the whole file `h` as `lock` does, without waiting: false when
/// another handle holds a lock that conflicts.
//@ posix:   flock(h, lock_op(kind, true)) => true; on EWOULDBLOCK => false
//@ windows: LockFileEx(h, lock_flags(kind, true), 0, 0xFFFFFFFF, 0xFFFFFFFF, out ov) => true; on ERROR_LOCK_VIOLATION => false
//@ wasi:    unavailable "WASI has no file locks"
//@ uefi:    unavailable "UEFI's file protocol has no locks"
//@ legacy:  unavailable "FAT has no file locks"
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn try_lock(h: RawHandle, kind: LockKind) panic(FsError!) -> bool

/// Gives up the lock `h` holds on its file.
//@ posix:   flock(h, LOCK_UN)
//@ windows: UnlockFileEx(h, 0, 0xFFFFFFFF, 0xFFFFFFFF, out ov)
//@ wasi:    unavailable "WASI has no file locks"
//@ uefi:    unavailable "UEFI's file protocol has no locks"
//@ legacy:  unavailable "FAT has no file locks"
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
//@ darwin, freebsd: if search_only(h) => raise posix_errno::EACCES
pub fn unlock(h: RawHandle) panic(FsError!)

/// Copies up to `len` bytes from the position of `from` to the position of
/// `to`, moves both, and returns how many; 0 at the end of `from`. Linux
/// and FreeBSD copy inside the kernel, and share the blocks where the file
/// system can; elsewhere, and between file systems the kernel will not
/// copy across, the bytes pass through a buffer.
//@ linux:   copy_file_range(from, null, to, null, len, 0) | sendfile(to, from, null, len)
//@+         ; on EXDEV | EINVAL | EOPNOTSUPP => copy_by_rw(from, to, len)
//@ freebsd: copy_file_range(from, null, to, null, len, 0); on EXDEV | EINVAL | EOPNOTSUPP => copy_by_rw(from, to, len)
//@ posix, wasi, windows, uefi, legacy: => copy_by_rw(from, to, len)
//@ linux, freebsd: on EBADF => check cold::deny_search_copy(from.value as i32, to.value as i32)
pub fn copy_range(from: RawHandle, to: RawHandle, len: usize) panic(FsError!) -> usize

/// Copies the file `from` to `to`, whole, and returns the number of bytes.
/// `to` is made, or emptied when it is there, and gets the permission bits
/// of `from`; `to` naming `from` itself is InvalidInput and leaves it
/// alone. The file system's own copy is tried first: a clone that shares
/// the blocks (FICLONE on Linux, clonefile on macOS), then a copy inside
/// the kernel (copy_file_range, sendfile, fcopyfile, CopyFileExW), then a
/// buffer. Windows also copies the attributes and alternate streams, macOS
/// the extended attributes and ACLs.
//@ linux:   hand
//@ darwin:  hand
//@ posix, wasi: hand
//@ windows: hand
//@ uefi, legacy: => copy_noos(from, to)
//@ wasi:    if from.size() == 0 || to.size() == 0 => raise posix_errno::ENOENT
pub fn copy(from: OsStr, to: OsStr) panic(FsError!) -> u64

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

    /// Takes the reader from `other`, which is left closed.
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

    /// Closes the directory.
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

    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        // sys::watch: reads the directory open at `fd`, which the reader
        // owns and closes from here, also when this raises
        prot static fn from_fd(fd: i32) panic(FsError!) -> DirReader {
            var r = DirReader(-1)
            dir_adopt(&r, fd)
            return r
        }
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

// '/', and '\' where a path may be written with it
priv inline fn is_separator(c: u8) -> bool {
    eval if defined!(__unix__) || defined!(__APPLE__) || defined!(__wasi__) {
        return c == 0x2F
    } else {
        return c == 0x2F || c == 0x5C
    }
}

// Whether `path` ends in a separator after a name: an OS with links follows
// one before the separator whatever the open asks, so `nofollow` cannot take
// it, on any target. A root has no name to follow
priv fn separator_after_name(path: OsStr) -> bool {
    const b = path.bytes()
    const n = b.size()
    if n == 0 || !is_separator(b[n - 1]) {
        return false
    }

    // a drive root, "C:\" or "\\?\C:\"
    eval if defined!(_WIN32) {
        if (n == 3 || (n == 7 && b[0..4] == b"\\\\?\\")) && b[n - 2] == 0x3A {
            return false
        }
    }

    for c in b {
        if !is_separator(c) {
            return true
        }
    }

    return false
}

// a view of `path`, which has a name, without the separators that close it
priv fn without_end_separators(path: OsStr) -> OsStr {
    const b = path.bytes()
    var   n = b.size()
    while n > 1 && is_separator(b[n - 1]) {
        --n
    }

    return OsStr::from_bytes(b[0..n])
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasi__) {
    // The open met a link it may not follow (ELOOP; EMLINK on FreeBSD,
    // EFTYPE on NetBSD), or a loop of links. With `directory` an unfollowed
    // link is first of all no directory, as Linux itself answers; the look
    // only names the error, the open has failed
    @cold_path
    @no_inline
    priv fn open_refused(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
        if opts.nofollow
            && opts.directory
            && metadata_at(dir, path, false).file_type == FileType::Symlink {
            cold::fail_fs(posix_errno::ENOTDIR)
        }

        cold::fail_fs(posix_errno::ELOOP)
        crash!("fs::open_at: fail_fs returned")
    }
}

priv inline fn to_u64(n: i64) -> u64 {
    return n as u64
}

priv inline fn low_mode(m: u32) -> u16 {
    return (m & 0o7777) as u16
}

// what one copy_range call moves through memory, on the stack
priv eval COPY_CHUNK: usize = 16384

// copy_range where the kernel does not copy: one read, then writes until
// all of it is out, since what was read is gone from `from`
priv fn copy_by_rw(from: RawHandle, to: RawHandle, len: usize) panic(FsError!) -> usize {
    var bytes: [u8; 16384]
    var want               = len
    if want > COPY_CHUNK {
        want = COPY_CHUNK
    }

    var   part: [u8;]       = bytes[0..want]
    const n                 = handle::read(from, &part)
    var   view: [const u8;] = bytes[0..n]
    var   done: usize       = 0
    while done < n {
        done += handle::write(to, view[done..n])
    }

    return n
}

// The rest of `from` into `to`, from both positions; the bytes moved.
priv fn copy_rest(from: RawHandle, to: RawHandle) panic(FsError!) -> u64 {
    var total: u64 = 0
    loop {
        const n = copy_range(from, to, 1 << 30)
        if n == 0 {
            return total
        }

        total += n as u64
    }
}

// "." or ".."
priv fn is_dots(name: [const u8;]) -> bool {
    return (name.size() == 1 && name[0] == 0x2E)
        || (name.size() == 2 && name[0] == 0x2E && name[1] == 0x2E)
}

// POSIX targets and WASI: wasi-libc has the same calls over its preopened directories
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasi__) {
    priv inline fn nofollow(follow: bool) -> i32 {
        if follow {
            return 0
        }

        return posix_fcntl::AT_SYMLINK_NOFOLLOW
    }

    priv inline fn ts_ns(t: posix_types::Timespec) -> i64 {
        return wide_ns(t.tv_sec, t.tv_nsec)
    }

    // FreeBSD gives a birth time of -1 seconds, NetBSD of 0, where the file
    // system keeps none
    priv inline fn birth_ns(t: posix_types::Timespec) -> i64? {
        if t.tv_sec <= 0 && t.tv_nsec == 0 {
            return null
        }

        return ts_ns(t)
    }

    eval if !defined!(__wasi__) {
        priv inline fn lock_op(kind: LockKind, now: bool) -> i32 {
            var how = posix_misc::LOCK_SH
            if kind == LockKind::Exclusive {
                how = posix_misc::LOCK_EX
            }

            if now {
                how = how | posix_misc::LOCK_NB
            }

            return how
        }
    }

    // A time for futimens: UTIME_OMIT leaves it as it is. False when the
    // seconds do not fit the target's time_t.
    priv fn timespec_of(ns: i64?, @inout t: posix_types::Timespec) -> bool {
        if ns == null {
            return unsafe posix_libc::timespec_set(
                unsafe &t,
                0,
                posix_misc::UTIME_OMIT,
            )
        }

        // floored, so a time before 1970 keeps its nanoseconds positive
        var sec  = ns / 1000000000
        var nsec = ns % 1000000000
        if nsec < 0 {
            sec -= 1
            nsec += 1000000000
        }

        return unsafe posix_libc::timespec_set(unsafe &t, sec, nsec)
    }

    // fsync, fchmod, futimens and flock succeed on a search handle on macOS
    // and FreeBSD, so the flags are asked for first
    priv fn search_only(h: RawHandle) -> bool {
        eval if defined!(__APPLE__) || defined!(__FreeBSD__) {
            const flags = unsafe posix_libc::fcntl(
                h.value as i32,
                posix_fcntl::F_GETFL,
                0,
            )

            return flags != -1 && (flags & SEARCH_ONLY) != 0
        } else {
            return false
        }
    }

    priv fn set_times_posix(h: RawHandle, accessed: i64?, modified: i64?) panic(FsError!) {
        var t: [posix_types::Timespec; 2]
        if !timespec_of(accessed, &t[0]) || !timespec_of(modified, &t[1]) {
            panic IoError { kind: ErrorKind::InvalidInput, code: posix_errno::EOVERFLOW }
        }

        if unsafe posix_libc::futimens(h.value as i32, unsafe &t[0]) == -1 {
            eval if !defined!(__wasi__) {
                cold::deny_search_if(cold::libc_code(), h.value as i32)
            }

            cold::fs_errno_trap()
        }
    }

    // the fields are narrower than 64 bits on some targets: passing them here widens them
    priv inline fn wide_ns(sec: i64, nsec: i64) -> i64 {
        return sec * 1000000000 + nsec
    }

    priv fn dirent_type(t: u8) -> FileType? = match t {
        case posix_misc::DT_REG     => FileType::File
        case posix_misc::DT_DIR     => FileType::Dir
        case posix_misc::DT_LNK     => FileType::Symlink
        case posix_misc::DT_UNKNOWN => null
        default => FileType::Other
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

    // The target of a whole-file copy, opened without truncation: emptying
    // it first would destroy `src` when the two name one file.
    priv fn copy_target(src: RawHandle, to: OsStr) panic(FsError!) -> Handle {
        var a: posix_types::Stat
        if unsafe posix_libc::fstat(src.value as i32, unsafe &a) == -1 {
            cold::fs_errno_trap()
        }

        var dst = open(
            to,
            OpenOptions { read: false, write: true, create: true, mode: low_mode(a.st_mode) },
        )

        var b: posix_types::Stat
        if unsafe posix_libc::fstat(dst.raw().value as i32, unsafe &b) == -1 {
            cold::fs_errno_trap()
        }

        if a.st_dev == b.st_dev && a.st_ino == b.st_ino {
            cold::fail_fs(cold::invalid_input())
        }

        set_len(dst.raw(), 0)
        // open set the mode only if it made the file; WASI has no modes
        eval if !defined!(__wasi__) {
            var p = CPath(to)
            if unsafe posix_libc::fchmodat(
                posix_fcntl::AT_FDCWD,
                unsafe p.c_ptr(),
                a.st_mode & 0o7777,
                0,
            ) == -1 {
                cold::fs_errno()
            }
        }

        return dst
    }

    priv fn copy_posix(from: OsStr, to: OsStr) panic(FsError!) -> u64 {
        var src = open(from, OpenOptions { read: true })
        var dst = copy_target(src.raw(), to)
        return copy_rest(src.raw(), dst.raw())
    }

    /// The realpath of the NUL-terminated `path`: null with errno left set
    /// when the call fails. realpath writes at most PATH_MAX bytes, which is
    /// 4096 or less on every target here.
    pub fn realpath_c(path: unsafe *const c_char) unsafe -> OsString? {
        var out: [u8; 4096]
        const unsafe *r = unsafe posix_libc::realpath(
            path,
            unsafe (&out[0] as unsafe *u8 as unsafe *c_char),
        )

        if r == &null {
            return null
        }

        var view: [const u8;] = out[0..4096]
        return OsString::from_c_bytes(view)
    }

    priv fn canonicalize_posix(path: OsStr) panic(FsError!) -> OsString {
        var p = CPath(path)
        if p.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        var real? = unsafe realpath_c(unsafe p.c_ptr())
        if real == null {
            cold::fs_errno()
        }

        // the call above raised
        return unwrap!(real)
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
        return unsafe ("".c_ptr() as unsafe *const c_char)
    }

    // FICLONE shares the blocks (Btrfs, XFS, bcachefs, OCFS2); any failure
    // (EOPNOTSUPP, EXDEV, EINVAL for a file system without it) leaves `to`
    // empty for the copy.
    priv fn copy_linux(from: OsStr, to: OsStr) panic(FsError!) -> u64 {
        var src = open(from, OpenOptions { read: true })
        var dst = copy_target(src.raw(), to)
        if unsafe linux_sys::ioctl(
            dst.raw().value as i32,
            linux_shim::FICLONE,
            src.raw().value as usize,
        ) == 0 {
            return handle_metadata(dst.raw()).size
        }

        return copy_rest(src.raw(), dst.raw())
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

        r._buf = [u8]::with_size(DIR_BUF)
    }

    priv fn dir_close(dir: isize) {
        unsafe linux_sys::close(dir as i32)
    }

    priv fn dir_adopt(@inout r: DirReader, fd: i32) panic(FsError!) {
        r._dir = fd as isize
        r._buf = [u8]::with_size(DIR_BUF)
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
} else if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasi__) {
    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        // wasi-libc reads an empty path as the directory it stands in
        if path.size() == 0 {
            cold::fail_fs(posix_errno::ENOENT)
        }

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

        dir_adopt(&r, fd)
    }

    priv fn dir_adopt(@inout r: DirReader, fd: i32) panic(FsError!) {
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

// A pipe end of sys::pipe (standin/pipe.k): a pipe, as fstat describes one,
// with nothing the ring keeps beside its bytes.
eval if backend!(wasip2, wasi, uefi, legacy16, legacy) {
    priv fn pipe_metadata() -> Metadata {
        return Metadata {
            file_type: FileType::Other,
            size:      0,
            modified:  0,
            accessed:  0,
            created:   null,
            mode:      0,
        }
    }
}

eval if defined!(__wasi__) {
    // WASI answers EBADF, not ENOTDIR, to most calls under a handle on a file
    priv fn holds_a_file(dir: RawHandle) panic(FsError!) -> bool {
        return dir.value != cwd().value && handle_metadata(dir).file_type != FileType::Dir
    }

    priv fn rename_at_wasi(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        rename_at_posix(from_dir, from, to_dir, to, no_replace)
    }

    priv fn canonicalize_wasi(path: OsStr) panic(FsError!) -> OsString {
        return canonicalize_posix(path)
    }

    priv fn set_times_wasi(h: RawHandle, accessed: i64?, modified: i64?) panic(FsError!) {
        set_times_posix(h, accessed, modified)
    }

    priv fn copy_wasi(from: OsStr, to: OsStr) panic(FsError!) -> u64 {
        return copy_posix(from, to)
    }
}

eval if defined!(__APPLE__) {
    // clonefile makes `to` sharing the blocks (APFS) when `to` is not there;
    // otherwise (EEXIST, ENOTSUP, EXDEV) fcopyfile copies data, mode,
    // extended attributes and ACLs into the emptied target.
    priv fn copy_darwin(from: OsStr, to: OsStr) panic(FsError!) -> u64 {
        var a = CPath(from)
        var b = CPath(to)
        if a.invalid() || b.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        if unsafe darwin_libc::clonefile(unsafe a.c_ptr(), unsafe b.c_ptr(), 0) == 0 {
            return size(to)
        }

        var src = open(from, OpenOptions { read: true })
        var dst = copy_target(src.raw(), to)
        if unsafe darwin_libc::fcopyfile(
            src.raw().value as i32,
            dst.raw().value as i32,
            &null,
            darwin_libc::COPYFILE_ALL,
        ) == -1 {
            cold::fs_errno()
        }

        return handle_metadata(dst.raw()).size
    }
}

eval if defined!(_WIN32) {
    // FILE_INFO_BY_HANDLE_CLASS, FINDEX_INFO_LEVELS and FINDEX_SEARCH_OPS
    // values. An enum's backing type is the C compiler's choice: int for
    // MSVC, unsigned for MinGW.
    eval if defined!(_MSC_VER) {
        priv eval ATTRIBUTE_TAG_INFO: i32 = 9
        priv eval BASIC_INFO:         i32 = 0
        priv eval END_OF_FILE_INFO:   i32 = 6
        priv eval FIND_INFO_BASIC:    i32 = 1
        priv eval FIND_NAME_MATCH:    i32 = 0
        priv eval DISPOSITION_INFO:   i32 = 4
        priv eval DISPOSITION_EX:     i32 = 21
        priv eval RENAME_INFO:        i32 = 3
        priv eval NT_RENAME:          i32 = 10
    } else {
        priv eval ATTRIBUTE_TAG_INFO: u32 = 9
        priv eval BASIC_INFO:         u32 = 0
        priv eval END_OF_FILE_INFO:   u32 = 6
        priv eval FIND_INFO_BASIC:    u32 = 1
        priv eval FIND_NAME_MATCH:    u32 = 0
        priv eval DISPOSITION_INFO:   u32 = 4
        priv eval DISPOSITION_EX:     u32 = 21
        priv eval RENAME_INFO:        u32 = 3
        priv eval NT_RENAME:          u32 = 10
    }

    priv eval SHARE_ALL: u32 = 7

    // FileDispositionInfoEx's flags: delete, with POSIX semantics, and a
    // read-only file too
    priv eval DELETE_POSIX:    u32 = 0x3
    priv eval IGNORE_READONLY: u32 = 0x10

    // the bit of a reparse tag that says the point names another object
    priv eval NAME_SURROGATE: u32 = 0x20000000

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
            var buf = [u16]::with_size(cap as usize)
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

    // Raises NotADirectory unless `h` holds a directory; a pipe end has no
    // file information at all.
    priv fn need_directory(h: RawHandle) panic(FsError!) {
        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        var info: win_types::BY_HANDLE_FILE_INFORMATION
        if unsafe win::GetFileInformationByHandle(hh, unsafe &info) == 0
            || (info.dwFileAttributes & winnt::FILE_ATTRIBUTE_DIRECTORY) == 0 {
            cold::fail_fs(winerror::ERROR_DIRECTORY as i32)
        }
    }

    // How much of a `\\?\` path names its volume, `\\?\C:` or
    // `\\?\UNC\server\share`, which ".." does not leave.
    priv fn volume_end(p: [const u8;]) -> usize {
        var left: u32   = 1
        var i:    usize = 4
        if p.size() >= 8 && p[0..8] == b"\\\\?\\UNC\\" {
            left = 2
            i    = 8
        }

        while i < p.size() {
            if p[i] == 0x5C {
                --left
                if left == 0 {
                    break
                }
            }

            ++i
        }

        return i
    }

    // The path Win32 takes for `path` under `dir`: `path` itself when `dir`
    // is the current directory or `path` is absolute, else the two joined. A
    // handle's path is verbatim, where "/", "." and ".." are only names, so
    // each part of `path` is applied here as Win32 does in a plain path.
    priv fn under(dir: RawHandle, path: OsStr) panic(FsError!) -> OsString {
        const b = path.bytes()
        if dir.value == -100 || is_absolute(b) {
            return OsString::from_bytes(b)
        }

        need_directory(dir)
        // no entry, as the other targets answer, and not `dir` itself
        if b.size() == 0 {
            cold::fail_fs(winerror::ERROR_PATH_NOT_FOUND as i32)
        }

        const base         = handle_path(dir)
        var   joined: [u8]
        for c in base.bytes() {
            joined.push(c)
        }

        // the root of a volume ends in a separator already
        if joined.size() > 0 && joined[joined.size() - 1] == 0x5C {
            joined.pop()
        }

        var   view:  [const u8;] = joined
        const root               = volume_end(view)
        var   start: usize       = 0
        for var i: usize = 0; i <= b.size(); ++i {
            if i < b.size() && !is_separator(b[i]) {
                continue
            }

            const part = b[start..i]
            start = i + 1
            if part == b".." {
                while joined.size() > root && joined[joined.size() - 1] != 0x5C {
                    joined.pop()
                }

                if joined.size() > root {
                    joined.pop()
                }
            } else if part.size() != 0 && part != b"." {
                joined.push(0x5C)
                for c in part {
                    joined.push(c)
                }
            }
        }

        // a closing separator stays, asking for a directory, and a volume's root
        // needs one
        if is_separator(b[b.size() - 1]) || joined.size() == root {
            joined.push(0x5C)
        }

        return OsString::from_bytes(joined)
    }

    // Opens the entry at `path`, a directory too, with the rights `access`: the
    // link itself when `follow` does not hold.
    priv fn open_existing(path: OsStr, access: u32, follow: bool) panic(FsError!) -> Handle {
        var w = WPath(path)
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
        }

        var flags = winbase::FILE_FLAG_BACKUP_SEMANTICS
        if !follow {
            flags = flags | winbase::FILE_FLAG_OPEN_REPARSE_POINT
        }

        const unsafe *h = unsafe win::CreateFileW(
            unsafe w.c_ptr(),
            access,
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

        if takes_handle(dir, path.bytes()) {
            return nt_open(dir, path, opts)
        }

        if dir.value != -100 && !is_absolute(path.bytes()) {
            // NT takes "." and ".." as names; under() applies them
            const full = under(dir, path)
            return win32_open(full.as_os_str(), opts)
        }

        return win32_open(path, opts)
    }

    priv fn win32_open(path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
        var w = WPath(path)
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
        }

        var flags = winbase::FILE_FLAG_BACKUP_SEMANTICS
        if opts.overlapped {
            flags = flags | winbase::FILE_FLAG_OVERLAPPED
        }

        // CREATE_NEW follows a dangling link and makes its target without this
        if opts.nofollow || opts.create_new {
            flags = flags | winbase::FILE_FLAG_OPEN_REPARSE_POINT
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

        var opened = unsafe Handle::adopt(
            RawHandle { value: unsafe (h as usize) as isize },
        )

        check_opened(opened.raw(), opts)
        return opened
    }

    // What `nofollow` and `directory` ask of the handle just opened. With
    // nofollow a link opens as itself, so it is refused from the handle, which
    // nothing can swap. Raising closes the handle.
    // shortcut: a reparse point that names no other object (a cloud
    // placeholder) is opened as stored under nofollow, reopen it by handle if
    // a caller has to read one
    priv fn check_opened(h: RawHandle, opts: OpenOptions) panic(FsError!) {
        if !opts.nofollow && !opts.directory {
            return
        }

        // the attributes, then the reparse tag
        var info: [u32; 2] = [0, 0]
        if unsafe win::GetFileInformationByHandleEx(
            unsafe (h.value as usize as win_types::HANDLE),
            unsafe (ATTRIBUTE_TAG_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
            unsafe (&info[0] as unsafe *u32 as unsafe *void),
            8,
        ) == 0 {
            cold::fs_bool()
        }

        // symbolic links, junctions and the rest of the name surrogates
        const link = opts.nofollow
            && (info[0] & winnt::FILE_ATTRIBUTE_REPARSE_POINT) != 0
            && (info[1] & NAME_SURROGATE) != 0
        if opts.directory && (link || (info[0] & winnt::FILE_ATTRIBUTE_DIRECTORY) == 0) {
            cold::fail_fs(winerror::ERROR_DIRECTORY as i32)
        }

        if link {
            cold::fail_fs(winerror::ERROR_CANT_RESOLVE_FILENAME as i32)
        }

        if opts.nofollow && opts.truncate {
            set_len_windows(h, 0)
        }
    }

    // Whether two names reach one file: the volume and the index agree.
    priv fn same_file_windows(a: OsStr, b: OsStr) panic(FsError!) -> bool {
        try {
            var x = open_existing(a, winnt::FILE_READ_ATTRIBUTES, true)
            var y = open_existing(b, winnt::FILE_READ_ATTRIBUTES, true)
            var ix: win_types::BY_HANDLE_FILE_INFORMATION
            var iy: win_types::BY_HANDLE_FILE_INFORMATION
            if unsafe win::GetFileInformationByHandle(
                unsafe ((x.raw().value as usize) as unsafe *void),
                unsafe &ix,
            ) == 0
                || unsafe win::GetFileInformationByHandle(
                    unsafe ((y.raw().value as usize) as unsafe *void),
                    unsafe &iy,
                ) == 0 {
                cold::fs_bool_trap()
            }

            return ix.dwVolumeSerialNumber == iy.dwVolumeSerialNumber
                && ix.nFileIndexHigh == iy.nFileIndexHigh
                && ix.nFileIndexLow == iy.nFileIndexLow
        } catch e: NotFound {
            return false
        }
    }

    // CopyFileExW opens `to` exclusively, so a copy of a file onto itself
    // fails with a sharing violation: same_file_windows turns that into the
    // InvalidInput the other targets give.
    priv fn copy_windows(from: OsStr, to: OsStr) panic(FsError!) -> u64 {
        var a = WPath(from)
        var b = WPath(to)
        if a.invalid() {
            cold::fail_fs(cold::path_error(a.nul()))
        }

        if b.invalid() {
            cold::fail_fs(cold::path_error(b.nul()))
        }

        if same_file_windows(from, to) {
            cold::fail_fs(winerror::ERROR_INVALID_PARAMETER as i32)
        }

        if unsafe win::CopyFileExW(unsafe a.c_ptr(), unsafe b.c_ptr(), &null, 0) == 0 {
            cold::fs_bool()
        }

        return size(to)
    }

    // A drive path, a rooted path or a share: Win32 ignores the directory.
    priv fn is_absolute(b: [const u8;]) -> bool {
        return (b.size() >= 1 && (b[0] == 0x5C || b[0] == 0x2F)) || (b.size() >= 2 && b[1] == 0x3A)
    }

    // Whether a part of `b` between separators is "." or "..".
    priv fn has_dot_part(b: [const u8;]) -> bool {
        var part: usize = 0
        for var i: usize = 0; i <= b.size(); ++i {
            if i == b.size() || b[i] == 0x5C || b[i] == 0x2F {
                if is_dots(b[part..i]) {
                    return true
                }

                part = i + 1
            }
        }

        return false
    }

    // Whether NtCreateFile can take `b` under `dir` as it stands: it resolves
    // no "." or "..", and an absolute path takes no directory.
    priv fn takes_handle(dir: RawHandle, b: [const u8;]) -> bool {
        return dir.value != -100 && !is_absolute(b) && !has_dot_part(b)
    }

    priv fn create_dir_at_windows(dir: RawHandle, path: OsStr, mode: u16) panic(FsError!) {
        if !takes_handle(dir, path.bytes()) {
            const full = under(dir, path)
            var   w    = WPath(full.as_os_str())
            if w.invalid() {
                cold::fail_fs(cold::path_error(w.nul()))
            }

            if unsafe win::CreateDirectoryW(unsafe w.c_ptr(), &null) == 0 {
                cold::fs_bool()
            }

            return
        }

        // FILE_OPEN_REPARSE_POINT: a link of that name is an entry that is
        // there, not a place to make the directory
        nt_at(
            dir,
            path,
            false,
            winnt::SYNCHRONIZE | winnt::FILE_READ_ATTRIBUTES,
            winternl::FILE_CREATE as u32,
            (winternl::FILE_DIRECTORY_FILE | winternl::FILE_OPEN_FOR_BACKUP_INTENT | winternl::FILE_SYNCHRONOUS_IO_NONALERT | winternl::FILE_OPEN_REPARSE_POINT) as u32,
        )
    }

    // Opens `path` under the directory `dir` with NtCreateFile, the call that
    // takes the handle (Rust std opens with it the same way in
    // remove_dir_all). The name is relative and NT's: "\\" between parts,
    // at most 32767 units; a name with "." or ".." is sent elsewhere. With
    // `keep_end` a closing separator stays, and NT then asks for a directory
    // as it does of the same separator in a whole path.
    priv fn nt_at(dir: RawHandle, path: OsStr, keep_end: bool, access: u32, disposition: u32, options: u32) panic(FsError!) -> Handle {
        var name                           = nt_name(path, keep_end)
        var us:  win_types::UNICODE_STRING
        us.Length        = (name.size() * 2) as u16
        us.MaximumLength = us.Length
        us.Buffer        = unsafe (&name[0] as unsafe *u16 as unsafe *c_wchar)

        var oa: win_types::OBJECT_ATTRIBUTES
        oa.Length        = sizeof win_types::OBJECT_ATTRIBUTES as u32
        oa.RootDirectory = unsafe (dir.value as usize as win_types::HANDLE)
        oa.ObjectName    = unsafe &us
        oa.Attributes    = winternl::OBJ_CASE_INSENSITIVE as u32

        var io: win_types::IO_STATUS_BLOCK
        var h:  win_types::HANDLE          = &null
        const status = unsafe win::NtCreateFile(
            unsafe &h,
            access,
            unsafe &oa,
            unsafe &io,
            &null,
            winnt::FILE_ATTRIBUTE_NORMAL,
            SHARE_ALL,
            disposition,
            options,
            &null,
            0,
        )

        if status < 0 {
            need_directory(dir)
            cold::fail_fs(cold::nt_code(status))
        }

        return unsafe Handle::adopt(
            RawHandle { value: unsafe (h as usize) as isize },
        )
    }

    // `path` as NT names it under a handle: "\\" between parts, empty parts
    // gone, and one closing "\\" where `keep_end` holds and `path` has one.
    priv fn nt_name(path: OsStr, keep_end: bool) panic(FsError!) -> [u16] {
        var w = WPath(path, true)
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
        }

        const n = w.size()
        const units = unsafe Slice<const u16>(
            unsafe (w.c_ptr() as unsafe *const u16),
            n,
        )

        var name: [u16]
        var part: usize = 0
        for var i: usize = 0; i <= n; ++i {
            if i == n || units[i] == 0x5C || units[i] == 0x2F {
                part = i + 1
            } else {
                // one separator before each part but the first; empty parts vanish
                if i == part && name.size() != 0 {
                    name.push(0x5C)
                }

                name.push(units[i])
            }
        }

        if name.size() == 0 {
            cold::fail_fs(winerror::ERROR_PATH_NOT_FOUND as i32)
        }

        if keep_end && (units[n - 1] == 0x5C || units[n - 1] == 0x2F) {
            name.push(0x5C)
        }

        if name.size() > 32767 {
            cold::fail_fs(winerror::ERROR_INVALID_NAME as i32)
        }

        return name
    }

    priv fn nt_open(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
        var options = winternl::FILE_OPEN_FOR_BACKUP_INTENT as u32
        if !opts.overlapped {
            options = options | winternl::FILE_SYNCHRONOUS_IO_NONALERT as u32
        }

        // nt_at drops a closing separator, which asked for a directory; with
        // a create NT would make one, where the open asked for a file
        const b = path.bytes()
        if b.size() != 0 && is_separator(b[b.size() - 1]) {
            if opts.create || opts.create_new {
                cold::fail_fs(winerror::ERROR_INVALID_NAME as i32)
            }

            options = options | winternl::FILE_DIRECTORY_FILE as u32
        }

        // FILE_CREATE follows a dangling link as CREATE_NEW does
        if opts.nofollow || opts.create_new {
            options = options | winternl::FILE_OPEN_REPARSE_POINT as u32
        }

        var opened = nt_at(
            dir,
            path,
            false,
            opts.to_access() | winnt::SYNCHRONIZE | winnt::FILE_READ_ATTRIBUTES,
            opts.to_nt_disposition() as u32,
            options,
        )

        check_opened(opened.raw(), opts)
        return opened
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
        // under() answers an empty name
        if path.size() != 0 && takes_handle(dir, path.bytes()) {
            need_directory(dir)
            var options = winternl::FILE_OPEN_FOR_BACKUP_INTENT | winternl::FILE_SYNCHRONOUS_IO_NONALERT
            if !follow {
                options = options | winternl::FILE_OPEN_REPARSE_POINT
            }

            var h = nt_at(
                dir,
                path,
                true,
                winnt::FILE_READ_ATTRIBUTES | winnt::SYNCHRONIZE,
                winternl::FILE_OPEN as u32,
                options as u32,
            )

            return handle_metadata_windows(h.raw())
        }

        const full = under(dir, path)
        var h = open_existing(
            full.as_os_str(),
            winnt::FILE_READ_ATTRIBUTES,
            follow,
        )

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

    priv inline fn lock_flags(kind: LockKind, now: bool) -> u32 {
        var flags: u32 = 0
        if kind == LockKind::Exclusive {
            flags = minwinbase::LOCKFILE_EXCLUSIVE_LOCK
        }

        if now {
            flags = flags | minwinbase::LOCKFILE_FAIL_IMMEDIATELY
        }

        return flags
    }

    priv fn lock_windows(h: RawHandle, kind: LockKind) panic(FsError!) {
        const unsafe *hh                       = unsafe (h.value as usize as win_types::HANDLE)
        var          ov: win_types::OVERLAPPED
        if unsafe win::LockFileEx(
            hh,
            lock_flags(kind, false),
            0,
            0xFFFFFFFF,
            0xFFFFFFFF,
            unsafe &ov,
        ) != 0 {
            return
        }

        // a handle opened for overlapped I/O starts the wait and returns
        if cold::win_code() != winerror::ERROR_IO_PENDING as i32 {
            cold::fs_bool_trap()
        }

        var moved: u32 = 0
        if unsafe win::GetOverlappedResult(hh, unsafe &ov, unsafe &moved, 1) == 0 {
            cold::fs_bool_trap()
        }
    }

    // A FILETIME counts 100 ns steps from 1601-01-01; 0 means "leave it".
    priv fn filetime_of(ns: i64?) -> i64 {
        if ns == null {
            return 0
        }

        var steps = ns / 100
        if ns % 100 < 0 {
            steps -= 1
        }

        return steps + 116444736000000000
    }

    priv fn set_times_windows(h: RawHandle, accessed: i64?, modified: i64?) panic(FsError!) {
        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        var info: win_types::FILE_BASIC_INFO
        info.LastAccessTime.QuadPart = filetime_of(accessed)
        info.LastWriteTime.QuadPart  = filetime_of(modified)
        if unsafe win::SetFileInformationByHandle(
            hh,
            unsafe (BASIC_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
            unsafe (&info as unsafe *void),
            sizeof win_types::FILE_BASIC_INFO as u32,
        ) == 0 {
            cold::fs_bool_trap()
        }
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

    // Marks what `h` holds for deletion, which its close carries out.
    priv fn mark_deleted(h: RawHandle) -> bool {
        var info: u8 = 1
        return unsafe win::SetFileInformationByHandle(
            unsafe (h.value as usize as win_types::HANDLE),
            unsafe (DISPOSITION_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
            unsafe (&info as unsafe *void),
            1,
        ) != 0
    }

    // remove_at for a name NT takes under the handle: the entry is opened
    // there, the link itself when it is one, and marked through that handle.
    priv fn remove_held(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!) {
        need_directory(dir)
        var kind = winternl::FILE_NON_DIRECTORY_FILE
        if is_dir {
            kind = winternl::FILE_DIRECTORY_FILE
        }

        const access = winnt::DELETE | winnt::SYNCHRONIZE | winnt::FILE_READ_ATTRIBUTES
        const options = (kind | winternl::FILE_OPEN_FOR_BACKUP_INTENT | winternl::FILE_SYNCHRONOUS_IO_NONALERT | winternl::FILE_OPEN_REPARSE_POINT) as u32
        var h = nt_at(
            dir,
            path,
            true,
            access,
            winternl::FILE_OPEN as u32,
            options,
        )

        // the name goes at once although another handle has the file open
        var flags = DELETE_POSIX
        if !is_dir {
            flags = flags | IGNORE_READONLY
        }

        if unsafe win::SetFileInformationByHandle(
            unsafe (h.raw().value as usize as win_types::HANDLE),
            unsafe (DISPOSITION_EX as win_types::FILE_INFO_BY_HANDLE_CLASS),
            unsafe (&flags as unsafe *void),
            4,
        ) != 0 {
            return
        }

        // an older Windows or another file system knows no such class or flag
        var code = cold::win_code()
        if code != winerror::ERROR_INVALID_PARAMETER as i32
            && code != winerror::ERROR_INVALID_FUNCTION as i32
            && code != winerror::ERROR_NOT_SUPPORTED as i32 {
            cold::fail_fs(code)
        }

        if mark_deleted(h.raw()) {
            return
        }

        code = cold::win_code()
        // a read-only file refuses to go: the bit is cleared through a handle that may
        if !is_dir && code == winerror::ERROR_ACCESS_DENIED as i32 {
            var writer = nt_at(
                dir,
                path,
                true,
                access | winnt::FILE_WRITE_ATTRIBUTES,
                winternl::FILE_OPEN as u32,
                options,
            )

            const unsafe *wh = unsafe (writer.raw().value as usize as win_types::HANDLE)
            var info: win_types::BY_HANDLE_FILE_INFORMATION
            if unsafe win::GetFileInformationByHandle(wh, unsafe &info) != 0
                && (info.dwFileAttributes & winnt::FILE_ATTRIBUTE_READONLY) != 0 {
                set_attributes(
                    writer.raw(),
                    info.dwFileAttributes & ~winnt::FILE_ATTRIBUTE_READONLY,
                )

                if mark_deleted(writer.raw()) {
                    return
                }
            }
        }

        cold::fail_fs(code)
    }

    priv fn remove_at_windows(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!) {
        // under() answers an empty name
        if path.size() != 0 && takes_handle(dir, path.bytes()) {
            remove_held(dir, path, is_dir)
            return
        }

        const full = under(dir, path)
        var   w    = WPath(full.as_os_str())
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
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

    // Renames what `h` holds to `name`: under the directory handle `root`, which
    // only NtSetInformationFile takes, or, with no root, as the Win32 path
    // `name` is.
    priv fn rename_handle(h: RawHandle, root: RawHandle?, name: [u16], replace: bool) panic(FsError!) {
        // FILE_RENAME_INFO ends in the name, and the zeros after it end a path
        const        bytes  = name.size() * 2
        const        length = sizeof win_types::FILE_RENAME_INFO + bytes
        var          buf    = [u64]::with_size((length + 7) / 8)
        const unsafe *info  = unsafe (&buf[0] as unsafe *u64 as unsafe *win_types::FILE_RENAME_INFO)
        unsafe {
            info->ReplaceIfExists = replace as u8
            info->FileNameLength  = bytes as u32
            const unsafe *units = &info->FileName[0] as unsafe *void as unsafe *u16
            for var i: usize = 0; i < name.size(); ++i {
                units[i] = name[i]
            }
        }

        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        if root == null {
            if unsafe win::SetFileInformationByHandle(
                hh,
                unsafe (RENAME_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
                unsafe (info as unsafe *void),
                length as u32,
            ) == 0 {
                cold::fs_bool()
            }

            return
        }

        unsafe {
            info->RootDirectory = root.value as usize as win_types::HANDLE
        }

        var io: win_types::IO_STATUS_BLOCK
        const status = unsafe win::NtSetInformationFile(
            hh,
            unsafe &io,
            unsafe (info as unsafe *void),
            length as u32,
            unsafe (NT_RENAME as win_types::FILE_INFORMATION_CLASS),
        )

        if status < 0 {
            cold::fail_fs(cold::nt_code(status))
        }
    }

    // rename_at when a side is a name NT takes under its handle: that side goes
    // through the handle, the other by path.
    priv fn rename_held(from_dir: RawHandle, from: OsStr, from_held: bool,
                        to_dir: RawHandle, to: OsStr, to_held: bool, no_replace: bool) panic(FsError!) {
        // both directories answer first; `to`'s name is checked before `from`'s,
        // which the opening of the source checks
        var full: OsString
        if from_held {
            need_directory(from_dir)
        } else {
            full = under(from_dir, from)
        }

        var root: RawHandle? = null
        var name: [u16]
        if to_held {
            need_directory(to_dir)
            root = to_dir
            name = nt_name(to, true)
        } else {
            const path = under(to_dir, to)
            var   w    = WPath(path.as_os_str())
            if w.invalid() {
                cold::fail_fs(cold::path_error(w.nul()))
            }

            const units = unsafe Slice<const u16>(
                unsafe (w.c_ptr() as unsafe *const u16),
                w.size(),
            )

            for c in units {
                name.push(c)
            }
        }

        // the entry itself, a link as the link
        const access = winnt::DELETE | winnt::SYNCHRONIZE
        var source = if from_held => nt_at(
                         from_dir,
                         from,
                         true,
                         access,
                         winternl::FILE_OPEN as u32,
                         (winternl::FILE_OPEN_FOR_BACKUP_INTENT | winternl::FILE_SYNCHRONOUS_IO_NONALERT | winternl::FILE_OPEN_REPARSE_POINT) as u32,
                     )
                     else => open_existing(full.as_os_str(), access, false)

        rename_handle(source.raw(), root, name, !no_replace)
    }

    priv fn rename_at_windows(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        // under() answers an empty name
        const from_held = from.size() != 0 && takes_handle(from_dir, from.bytes())
        const to_held = to.size() != 0 && takes_handle(to_dir, to.bytes())
        if from_held || to_held {
            rename_held(
                from_dir,
                from,
                from_held,
                to_dir,
                to,
                to_held,
                no_replace,
            )

            return
        }

        const a  = under(from_dir, from)
        const b  = under(to_dir, to)
        var   wa = WPath(a.as_os_str())
        var   wb = WPath(b.as_os_str())
        if wa.invalid() {
            cold::fail_fs(cold::path_error(wa.nul()))
        }

        if wb.invalid() {
            cold::fail_fs(cold::path_error(wb.nul()))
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
        var h = open_existing(path, winnt::FILE_READ_ATTRIBUTES, false)
        const unsafe *hh      = unsafe ((h.raw().value as usize) as unsafe *void)
        var          buf      = [u16]::with_size(8192)
        var          got: u32 = 0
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
        match tag {
            case winnt::IO_REPARSE_TAG_SYMLINK {
                text = 10
            } case winnt::IO_REPARSE_TAG_MOUNT_POINT {
                text = 8
            }

            // a reparse point that is no link
            default {
                cold::fail_fs(winerror::ERROR_NOT_A_REPARSE_POINT as i32)
            }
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
        var   h    = open_existing(path, winnt::FILE_READ_ATTRIBUTES, true)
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
            cold::fail_fs(cold::path_error(w.nul()))
        }

        const attrs = unsafe win::GetFileAttributesW(unsafe w.c_ptr())
        if attrs == win_misc::INVALID_FILE_ATTRIBUTES {
            cold::fs_sentinel()
        }

        const next = with_mode(attrs, mode)
        if next != attrs && unsafe win::SetFileAttributesW(unsafe w.c_ptr(), next) == 0 {
            cold::fs_bool()
        }
    }

    // `attrs` with the one permission bit Windows keeps taken from `mode`
    priv fn with_mode(attrs: u32, mode: u16) -> u32 {
        if (mode & 0o222) != 0 {
            return attrs & ~winnt::FILE_ATTRIBUTE_READONLY
        }

        return attrs | winnt::FILE_ATTRIBUTE_READONLY
    }

    // A handle opened for reading may not write attributes, and a read-only
    // file cannot be opened for writing: the object is then opened again for
    // that one right
    priv fn handle_set_mode_windows(h: RawHandle, mode: u16) panic(FsError!) {
        const unsafe *hh = unsafe (h.value as usize as win_types::HANDLE)
        var info: win_types::BY_HANDLE_FILE_INFORMATION
        if unsafe win::GetFileInformationByHandle(hh, unsafe &info) == 0 {
            cold::fs_bool_trap()
        }

        const next = with_mode(info.dwFileAttributes, mode)
        if next == info.dwFileAttributes {
            return
        }

        if set_attributes(h, next) {
            return
        }

        if cold::win_code() != winerror::ERROR_ACCESS_DENIED as i32 {
            cold::fs_bool_trap()
        }

        const unsafe *again = unsafe win::ReOpenFile(
            hh,
            winnt::FILE_WRITE_ATTRIBUTES,
            SHARE_ALL,
            winbase::FILE_FLAG_BACKUP_SEMANTICS,
        )

        if again == win::invalid_handle_value() {
            cold::fs_invalid()
        }

        var opened = unsafe Handle::adopt(
            RawHandle { value: unsafe (again as usize) as isize },
        )

        if !set_attributes(opened.raw(), next) {
            cold::fs_bool()
        }
    }

    // false with GetLastError set. The times stay as they are, and attributes
    // of 0 would leave the old ones, so none is written as NORMAL
    priv fn set_attributes(h: RawHandle, attrs: u32) -> bool {
        var basic: win_types::FILE_BASIC_INFO
        basic.FileAttributes = attrs
        if attrs == 0 {
            basic.FileAttributes = winnt::FILE_ATTRIBUTE_NORMAL
        }

        return unsafe win::SetFileInformationByHandle(
            unsafe (h.value as usize as win_types::HANDLE),
            unsafe (BASIC_INFO as win_types::FILE_INFO_BY_HANDLE_CLASS),
            unsafe (&basic as unsafe *void),
            sizeof win_types::FILE_BASIC_INFO as u32,
        ) != 0
    }

    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        // the pattern made from an empty path would list the root
        if path.size() == 0 {
            cold::fail_fs(winerror::ERROR_PATH_NOT_FOUND as i32)
        }

        var pattern: [u8]
        for c in path.bytes() {
            pattern.push(c)
        }

        pattern.push(0x5C)
        pattern.push(0x2A)
        var view: [const u8;] = pattern
        var w                 = WPath(OsStr::from_bytes(view))
        if w.invalid() {
            cold::fail_fs(cold::path_error(w.nul()))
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

// --- no OS: what UEFI and a legacy BIOS share -------------------------------

eval if backend!(uefi, legacy16, legacy) {
    // The current directory: the firmware has none, so sys keeps one,
    // absolute and "/"-separated, "" for the root. cwd_word (sync's lock) is
    // held while the string is read or replaced, so a thread that changes
    // directory cannot free it under another's read. It is a leaf lock: no
    // other lock and no firmware call is made while it is held.
    priv static noos_cwd: OsString
    priv static cwd_word: u32      = 0

    // An empty path names nothing. It is refused before `absolute`, which reads
    // it as the current directory.
    priv fn need_name(path: OsStr) panic(FsError!) {
        if path.size() == 0 {
            cold::fail_fs_kind(ErrorKind::NotFound, 0, false)
        }
    }

    // `path` made absolute against the current directory, "." and ".."
    // resolved, "/"-separated; the root is "/"
    prot fn absolute(path: OsStr) -> OsString {
        var held = sync::Hold(&cwd_word)
        return absolute_in(noos_cwd.bytes(), path)
    }

    // The current directory becomes `full` (an absolute path).
    priv fn set_cwd(full: OsString) {
        var held = sync::Hold(&cwd_word)
        noos_cwd = if full.size() == 1 => OsString() else => full
    }

    // `path` made absolute against the absolute directory `cwd`
    prot fn absolute_in(cwd: [const u8;], path: OsStr) -> OsString {
        var   parts: [[const u8;]]
        const b                    = path.bytes()
        const rel = b.size() == 0 || (b[0] != 0x2F && b[0] != 0x5C)
        for var pass: u32 = 0; pass < 2; ++pass {
            const text         = if pass == 0 => (if rel => cwd else => b[0..0]) else => b
            var   start: usize = 0
            for var i: usize = 0; i <= text.size(); ++i {
                if i < text.size() && text[i] != 0x2F && text[i] != 0x5C {
                    continue
                }

                const part = text[start..i]
                start = i + 1
                if part.size() == 0 || (part.size() == 1 && part[0] == 0x2E) {
                    continue
                }

                if part.size() == 2 && part[0] == 0x2E && part[1] == 0x2E {
                    if parts.size() > 0 {
                        parts.pop()
                    }

                    continue
                }

                parts.push(part)
            }
        }

        var out: [u8]
        for p in parts {
            out.push(0x2F)
            for c in p {
                out.push(c)
            }
        }

        if out.size() == 0 {
            out.push(0x2F)
        }

        return OsString::from_bytes(out)
    }

    eval if backend!(uefi, legacy16, legacy) {
        // What an open tells sys::watch: the file made, emptied, or only opened.
        priv fn opened_kind(made: bool, truncate: bool) -> u8 {
            if made {
                return handle::N_MADE
            }

            return if truncate => handle::N_EMPTIED else => handle::N_OPENED
        }
    }

    // Days from 1970-01-01 to the civil date y-m-d, and back: Howard
    // Hinnant's days_from_civil and civil_from_days
    // (howardhinnant.github.io/date_algorithms.html).
    priv fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
        const y   = if month <= 2 => year - 1 else => year
        const era = (if y >= 0 => y else => y - 399) / 400
        const yoe = y - era * 400
        const doy = (153 * (if month > 2 => month - 3 else => month + 9) + 2) / 5 + day - 1
        const doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    // A time in nanoseconds since 1970 UTC as a civil date and time.
    priv struct Civil {
        var year:   i64 = 0
        var month:  i64 = 0
        var day:    i64 = 0
        var hour:   i64 = 0
        var minute: i64 = 0
        var second: i64 = 0
        var nano:   i64 = 0
    }

    priv fn civil_of(ns: i64, @inout c: Civil) {
        var s = ns / 1000000000
        var n = ns % 1000000000
        if n < 0 {
            n += 1000000000
            s -= 1
        }

        var days = s / 86400
        var sec  = s % 86400
        if sec < 0 {
            sec += 86400
            days -= 1
        }

        const z   = days + 719468
        const era = (if z >= 0 => z else => z - 146096) / 146097
        const doe = z - era * 146097
        const yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        const doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        const mp  = (5 * doy + 2) / 153
        c.day    = doy - (153 * mp + 2) / 5 + 1
        c.month  = if mp < 10 => mp + 3 else => mp - 9
        c.year   = yoe + era * 400 + (if c.month <= 2 => 1 else => 0)
        c.hour   = sec / 3600
        c.minute = (sec / 60) % 60
        c.second = sec % 60
        c.nano   = n
    }

    priv fn current_dir_noos() panic(FsError!) -> OsString {
        var held = sync::Hold(&cwd_word)
        if noos_cwd.size() == 0 {
            return OsString::from_bytes(b"/")
        }

        return OsString::from_bytes(noos_cwd.bytes())
    }

    priv fn copy_noos(from: OsStr, to: OsStr) panic(FsError!) -> u64 {
        var src = open(from, OpenOptions { read: true })
        var dst = open(
            to,
            OpenOptions { write: true, create: true, truncate: true },
        )

        return copy_rest(src.raw(), dst.raw())
    }
}

// --- UEFI: the Simple File System and File protocols ------------------------

eval if defined!(__UEFI__) {
    // The volume the image was loaded from, opened on first use. root_word
    // (sync's lock) guards the field only: the opening is firmware calls,
    // which are made with no lock held.
    priv static efi_root:  isize = 0
    priv static root_word: u32   = 0

    priv fn root_known() -> isize {
        var held = sync::Hold(&root_word)
        return efi_root
    }

    // Keeps `root` unless another thread opened the volume first; the
    // handle that stays.
    priv fn root_publish(root: isize) -> isize {
        var held = sync::Hold(&root_word)
        if efi_root == 0 {
            efi_root = root
        }

        return efi_root
    }

    priv eval EFI_READ:   u64 = efi_misc::EFI_FILE_MODE_READ
    priv eval EFI_WRITE:  u64 = efi_misc::EFI_FILE_MODE_WRITE
    priv eval EFI_CREATE: u64 = efi_misc::EFI_FILE_MODE_CREATE
    priv eval EFI_DIR:    u64 = efi_misc::EFI_FILE_DIRECTORY

    priv fn efi_fail(status: efi_base::EFI_STATUS) panic(FsError!) {
        cold::fail_fs(cold::efi_code(status as usize))
    }

    priv fn root_dir() panic(FsError!) -> RawHandle {
        handle::efi_live()
        const known = root_known()
        if known != 0 {
            return RawHandle { value: known }
        }

        const unsafe *bs    = handle::efi_boot()
        const unsafe *image = efi_image::image_handle()
        // a program that names its own entry has no start code to keep the image handle
        if image == &null {
            efi_fail(efi_base::EFI_UNSUPPORTED)
        }

        var li_guid = efi_misc::EFI_LOADED_IMAGE_PROTOCOL_GUID
        var sfs_guid = efi_misc::EFI_SIMPLE_FILE_SYSTEM_PROTOCOL_GUID
        var          li:   unsafe *efi_misc::EFI_LOADED_IMAGE_PROTOCOL       = &null
        var          sfs:  unsafe *efi_misc::EFI_SIMPLE_FILE_SYSTEM_PROTOCOL = &null
        var          root: unsafe *efi_misc::EFI_FILE_PROTOCOL               = &null
        const unsafe *lig                                                    = unsafe &li_guid
        const unsafe *sg                                                     = unsafe &sfs_guid
        const unsafe **lip                      = unsafe ((unsafe &li) as unsafe *unsafe *void)
        const unsafe **sp                       = unsafe ((unsafe &sfs) as unsafe *unsafe *void)
        const unsafe **rp                       = unsafe &root
        var          r:    efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|bs, image, lig, lip, *r| {
                *r = unsafe bs->HandleProtocol(image, lig, lip)
            },
        )

        handle::efi_check(r)
        const unsafe *dev = unsafe li->DeviceHandle
        cold::firmware(
            fn ()|bs, dev, sg, sp, *r| {
                *r = unsafe bs->HandleProtocol(dev, sg, sp)
            },
        )

        handle::efi_check(r)
        const unsafe *vol = sfs
        cold::firmware(
            fn ()|vol, rp, *r| {
                *r = unsafe vol->OpenVolume(vol, rp)
            },
        )

        handle::efi_check(r)
        const mine = unsafe ((root as usize) as isize)
        const won  = root_publish(mine)
        if won != mine {
            handle::close_raw(RawHandle { value: mine })
        }

        return RawHandle { value: won }
    }


    // Opens `path` under `dir` with `mode`; a file it makes gets `attrs`.
    // The current directory is applied here: the firmware opens a relative
    // name under the directory handle the call is made on.
    priv fn efi_open(dir: RawHandle, path: OsStr, mode: u64, attrs: u64) panic(FsError!) -> RawHandle {
        need_name(path)
        var base = dir
        var full = OsString()
        var name = path
        if dir.value == -100
            || (path.size() > 0 && (path.bytes()[0] == 0x2F || path.bytes()[0] == 0x5C)) {
            base = root_dir()
            full = absolute(path)
            name = full.as_os_str()
        } else if standin_pipe::is_pipe(dir.value) {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        } else {
            handle::efi_live()
        }

        var wide = WPath(name)
        if wide.invalid() {
            cold::fail_fs(cold::path_error(wide.nul()))
        }

        const unsafe *at = handle::efi_file(base)
        var          f:   unsafe *efi_misc::EFI_FILE_PROTOCOL = &null
        const unsafe **fp                                     = unsafe &f
        const unsafe *np = unsafe (wide.c_ptr() as unsafe *const u16 as unsafe *u16)
        var r: efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|at, fp, np, mode, attrs, *r| {
                *r = unsafe at->Open(at, fp, np, mode, attrs)
            },
        )

        // the firmware says only "not found" for a name under a file
        if r != 0 && dir.value != -100 && base.value == dir.value {
            var info = get_info(dir)
            if !is_dir_info(&info) {
                cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
            }
        }

        handle::efi_check(r)
        return RawHandle { value: unsafe ((f as usize) as isize) }
    }

    // null when `path` cannot be opened for reading, for whatever reason
    priv fn efi_probe(dir: RawHandle, path: OsStr) -> Handle? {
        try {
            return unsafe Handle::adopt(efi_open(dir, path, EFI_READ, 0))
        } catch {
            return null
        }
    }

    // The EFI_FILE_INFO of `h`, in a buffer grown to fit its name.
    priv fn get_info(h: RawHandle) panic(FsError!) -> [u64] {
        handle::efi_live()
        const unsafe *f   = handle::efi_file(h)
        var          guid = efi_misc::EFI_FILE_INFO_ID
        var          buf  = [u64]::with_size(64)
        const unsafe *gp  = unsafe &guid
        loop {
            var n = (buf.size() * 8) as cold::EfiUintn
            const unsafe *np                      = unsafe &n
            const unsafe *bp                      = unsafe (&buf[0] as unsafe *void)
            var          r:  efi_base::EFI_STATUS = 0
            cold::firmware(
                fn ()|f, gp, np, bp, *r| {
                    *r = unsafe f->GetInfo(f, gp, np, bp)
                },
            )

            if r == efi_base::EFI_BUFFER_TOO_SMALL {
                buf = [u64]::with_size((n as usize + 7) / 8)
                continue
            }

            handle::efi_check(r)
            return buf
        }
    }

    priv fn set_info(h: RawHandle, @inout buf: [u64]) panic(FsError!) {
        const unsafe *f    = handle::efi_file(h)
        const unsafe *info = info_of(&buf)
        var          guid  = efi_misc::EFI_FILE_INFO_ID
        const unsafe *gp   = unsafe &guid
        // A time the volume never set (month 0) comes back from GetInfo and is
        // refused here; zero means "leave unchanged".
        unsafe {
            if info->CreateTime.Month == 0 {
                info->CreateTime = efi_base::EFI_TIME()
            }

            if info->LastAccessTime.Month == 0 {
                info->LastAccessTime = efi_base::EFI_TIME()
            }

            if info->ModificationTime.Month == 0 {
                info->ModificationTime = efi_base::EFI_TIME()
            }
        }

        const        size                      = unsafe info->Size as cold::EfiUintn
        const unsafe *ip                       = unsafe (info as unsafe *void)
        var          r:   efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|f, gp, size, ip, *r| {
                *r = unsafe f->SetInfo(f, gp, size, ip)
            },
        )

        handle::efi_check(r)
    }

    priv inline fn info_of(@inout buf: [u64]) -> unsafe *efi_misc::EFI_FILE_INFO {
        return unsafe (&buf[0] as unsafe *efi_misc::EFI_FILE_INFO)
    }

    priv inline fn is_dir_info(@inout buf: [u64]) -> bool {
        return unsafe (info_of(&buf)->Attribute & EFI_DIR) != 0
    }


    // EFI_TIME as nanoseconds since 1970 UTC; null for the zero time a file
    // system that keeps no such time reports. The local time it holds is
    // UTC less TimeZone minutes; an unspecified zone (FAT's) is taken as UTC.
    priv fn time_ns(t: efi_base::EFI_TIME) -> i64? {
        if t.Year == 0 {
            return null
        }

        const day     = days_from_civil(t.Year, t.Month, t.Day)
        var   s:  i64 = day * 86400 + (t.Hour as i64) * 3600 + (t.Minute as i64) * 60 + t.Second
        if (t.TimeZone as i32) != efi_spec::EFI_UNSPECIFIED_TIMEZONE {
            s += (t.TimeZone as i64) * 60
        }

        return s * 1000000000 + (t.Nanosecond as i64)
    }


    priv fn efi_time(ns: i64, @inout t: efi_base::EFI_TIME) {
        var c = Civil()
        civil_of(ns, &c)
        t.Year       = c.year as u16
        t.Month      = c.month as u8
        t.Day        = c.day as u8
        t.Hour       = c.hour as u8
        t.Minute     = c.minute as u8
        t.Second     = c.second as u8
        t.Nanosecond = c.nano as u32
        t.TimeZone   = efi_spec::EFI_UNSPECIFIED_TIMEZONE as i16
    }

    priv fn metadata_of(@inout buf: [u64]) -> Metadata {
        const unsafe *info = info_of(&buf)
        unsafe {
            const modified? = time_ns(info->ModificationTime)
            const accessed? = time_ns(info->LastAccessTime)
            return Metadata {
                file_type: if (info->Attribute & EFI_DIR) != 0 => FileType::Dir
                           else => FileType::File,
                size:      info->FileSize,
                modified:  modified ?? 0,
                accessed:  accessed ?? (modified ?? 0),
                created:   time_ns(info->CreateTime),
                mode:      if (info->Attribute & (efi_misc::EFI_FILE_READ_ONLY as u64)) != 0 => 0o444 as u16
                           else => 0o666 as u16,
            }
        }
    }

    priv fn open_at_uefi(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
        const writes = opts.write || opts.append || opts.truncate || opts.create || opts.create_new
        if opts.create_new && efi_probe(dir, path) != null {
            cold::fail_fs_kind(ErrorKind::Other, 0, true)
        }

        // the firmware opens for reading always, and makes a file only when it may write
        var mode = EFI_READ
        if writes {
            mode = mode | EFI_WRITE
        }

        if opts.create || opts.create_new {
            mode = mode | EFI_CREATE
        }

        // sys::watch hears of the file as made only when this open makes it
        const hook? = handle::watch_hook
        var   made  = false
        if hook != null && (opts.create || opts.create_new) {
            made = efi_probe(dir, path) == null
        }

        var h = unsafe Handle::adopt(efi_open(dir, path, mode, 0))
        if opts.directory && handle_metadata_uefi(h.raw()).file_type != FileType::Dir {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }

        if opts.truncate {
            set_len_uefi(h.raw(), 0)
        }

        // the firmware has no append mode: the handle carries the mark, and
        // handle's write moves to the end of file before each write
        if opts.append {
            h = unsafe Handle::adopt(
                RawHandle { value: Handle::release(h).value | handle::EFI_APPEND },
            )
        }

        if hook != null {
            unsafe hook(
                opened_kind(made, opts.truncate),
                h.raw().value,
                dir.value,
                path.bytes(),
                -1,
                b"",
                false,
            )
        }

        return h
    }

    priv fn metadata_at_uefi(dir: RawHandle, path: OsStr, follow: bool) panic(FsError!) -> Metadata {
        var h   = unsafe Handle::adopt(efi_open(dir, path, EFI_READ, 0))
        var buf = get_info(h.raw())
        return metadata_of(&buf)
    }

    priv fn handle_metadata_uefi(h: RawHandle) panic(FsError!) -> Metadata {
        var buf = get_info(h)
        return metadata_of(&buf)
    }

    priv fn exists_uefi(path: OsStr) -> bool {
        return efi_probe(cwd(), path) != null
    }

    priv fn file_type_uefi(path: OsStr, follow: bool) panic(FsError!) -> FileType {
        return metadata_at_uefi(cwd(), path, follow).file_type
    }

    priv fn size_uefi(path: OsStr) panic(FsError!) -> u64 {
        return metadata_at_uefi(cwd(), path, true).size
    }

    priv fn seek_uefi(h: RawHandle, offset: i64, whence: Whence) panic(FsError!) -> u64 {
        var base: i64 = 0
        match whence {
            case Whence::Current {
                base = handle::efi_position(h, null) as i64
            } case Whence::End {
                var buf = get_info(h)
                base = (unsafe info_of(&buf)->FileSize) as i64
            }
            case Whence::Start { }
        }

        const to = base + offset
        if to < 0 {
            cold::fail_fs(cold::invalid_input())
        }

        return handle::efi_position(h, to as u64)
    }

    priv fn set_len_uefi(h: RawHandle, size: u64) panic(FsError!) {
        var buf = get_info(h)
        unsafe {
            info_of(&buf)->FileSize = size
        }

        set_info(h, &buf)
        handle::note_handle(h, handle::N_MODIFIED)
    }

    priv fn sync_all_uefi(h: RawHandle) panic(FsError!) {
        handle::efi_live()
        const unsafe *f                      = handle::efi_file(h)
        var          r: efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|f, *r| {
                *r = unsafe f->Flush(f)
            },
        )

        handle::efi_check(r)
    }

    priv fn create_dir_at_uefi(dir: RawHandle, path: OsStr, mode: u16) panic(FsError!) {
        // Open with CREATE opens what is there: the test comes first
        if efi_probe(dir, path) != null {
            cold::fail_fs_kind(ErrorKind::Other, 0, true)
        }

        var h = unsafe Handle::adopt(
            efi_open(dir, path, EFI_READ | EFI_WRITE | EFI_CREATE, EFI_DIR),
        )

        const hook? = handle::watch_hook
        if hook != null {
            unsafe hook(
                handle::N_CREATED,
                -1,
                dir.value,
                path.bytes(),
                -1,
                b"",
                true,
            )
        }
    }

    // whether directory `h` holds anything besides "." and ".."
    priv fn has_entries(h: RawHandle) panic(FsError!) -> bool {
        var   r     = DirReader(h.value)
        const found = dir_next(&r)
        r._dir = -1
        handle::efi_position(h, 0)
        return found
    }

    priv fn remove_at_uefi(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!) {
        remove_uefi(dir, path, is_dir, true)
    }

    // `tell`: sys::watch hears of it (not when a rename makes room)
    priv fn remove_uefi(dir: RawHandle, path: OsStr, is_dir: bool, tell: bool) panic(FsError!) {
        const h = efi_open(dir, path, EFI_READ | EFI_WRITE, 0)
        try {
            var buf = get_info(h)
            if is_dir_info(&buf) != is_dir {
                cold::fail_fs_kind(
                    if is_dir => ErrorKind::NotADirectory else => ErrorKind::IsADirectory,
                    0,
                    false,
                )
            }

            if is_dir && has_entries(h) {
                cold::fail_fs_kind(ErrorKind::DirectoryNotEmpty, 0, false)
            }
        } catch e {
            handle::close_raw(h)
            panic e
        }

        // Delete closes the file whatever it answers
        const unsafe *f                      = handle::efi_file(h)
        var          r: efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|f, *r| {
                *r = unsafe f->Delete(f)
            },
        )

        if r != 0 {
            efi_fail(
                if r == efi_base::EFI_WARN_DELETE_FAILURE => efi_base::EFI_ACCESS_DENIED else => r,
            )
        }

        const hook? = handle::watch_hook
        if tell && hook != null {
            unsafe hook(
                handle::N_REMOVED,
                -1,
                dir.value,
                path.bytes(),
                -1,
                b"",
                is_dir,
            )
        }
    }

    priv fn efi_attribute(h: RawHandle) panic(FsError!) -> u64 {
        var buf = get_info(h)
        return unsafe info_of(&buf)->Attribute
    }

    priv fn efi_attribute_at(dir: RawHandle, path: OsStr) panic(FsError!) -> u64 {
        var other = unsafe Handle::adopt(efi_open(dir, path, EFI_READ, 0))
        return efi_attribute(other.raw())
    }

    // Whether `path` under `dir` names the entry open as `h`. No call says
    // so, and two paths can name one entry (case, short names): the archive
    // bit is changed through `h`, looked for through `path` opened anew, and
    // put back. A driver that does not show `h` its own change can answer
    // nothing, so that raises.
    priv fn efi_same_entry(h: RawHandle, dir: RawHandle, path: OsStr) panic(FsError!) -> bool {
        const was  = efi_attribute_at(dir, path)
        var   mine = get_info(h)
        const bit  = efi_misc::EFI_FILE_ARCHIVE as u64
        const kept = unsafe info_of(&mine)->Attribute
        const mark = (kept & ~bit) | (~was & bit)
        unsafe {
            info_of(&mine)->Attribute = mark
        }

        set_info(h, &mine)
        unsafe {
            info_of(&mine)->Attribute = kept
        }

        var same = false
        try {
            if (efi_attribute(h) & bit) != (mark & bit) {
                cold::fail_fs_kind(ErrorKind::Other, 0, false)
            }

            same = efi_attribute_at(dir, path) != was
        } catch e {
            try {
                set_info(h, &mine)
            } catch { }

            panic e
        }

        set_info(h, &mine)
        return same
    }

    // Refuses a directory, open as `h`, renamed to a place below itself:
    // `to` (absolute) would be removed before the firmware refused the move.
    priv fn efi_refuse_below(h: RawHandle, to: OsStr) panic(FsError!) {
        const b = to.bytes()
        for var i: usize = 1; i < b.size(); ++i {
            if b[i] == 0x2F && efi_same_entry(h, cwd(), OsStr::from_bytes(b[0..i])) {
                cold::fail_fs(cold::invalid_input())
            }
        }
    }

    priv fn rename_at_uefi(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        // SetInfo takes the new name as an absolute path when it starts with
        // a separator: one is made from `to`, which therefore must not be
        // under a directory handle
        if to_dir.value != -100
            && !(to.size() > 0 && (to.bytes()[0] == 0x2F || to.bytes()[0] == 0x5C)) {
            cold::fail_fs(cold::invalid_input())
        }

        need_name(to)
        var target = absolute(to)
        // the source first: one that cannot be opened leaves `to` alone
        var h = unsafe Handle::adopt(
            efi_open(from_dir, from, EFI_READ | EFI_WRITE, 0),
        )

        var buf  = get_info(h.raw())
        var old? = efi_probe(to_dir, to)
        if old != null {
            if no_replace {
                cold::fail_fs_kind(ErrorKind::Other, 0, true)
            }

            // An entry renamed onto itself must not be removed. Any other one
            // goes first: the firmware will not rename over it.
            var   info = get_info(old.raw())
            const dir  = is_dir_info(&info)
            if !efi_same_entry(h.raw(), to_dir, to) {
                if dir != is_dir_info(&buf) {
                    cold::fail_fs_kind(
                        if dir => ErrorKind::IsADirectory else => ErrorKind::NotADirectory,
                        0,
                        false,
                    )
                }

                if dir {
                    efi_refuse_below(h.raw(), target.as_os_str())
                }

                old = null
                remove_uefi(to_dir, to, dir, false)
            }
        }

        var wide = WPath(target.as_os_str())
        if wide.invalid() {
            cold::fail_fs(cold::path_error(wide.nul()))
        }

        // a new EFI_FILE_INFO: the fixed part as it was, the new name after it
        // with its terminator (the firmware reads the name up to a zero unit,
        // and a name that ends the buffer on an 8-byte boundary has none)
        const fixed = efi_misc::SIZE_OF_EFI_FILE_INFO as usize
        const units = wide.size() + 1
        var   next  = [u64]::with_size((fixed + units * 2 + 7) / 8)
        unsafe {
            const unsafe *src = &buf[0] as unsafe *u8
            const unsafe *dst = &next[0] as unsafe *u8
            for var i: usize = 0; i < fixed; ++i {
                *(dst + i) = *(src + i)
            }

            const unsafe *name = wide.c_ptr() as unsafe *const u16
            const unsafe *out  = (dst + fixed) as unsafe *u16
            for var i: usize = 0; i < units; ++i {
                *(out + i) = *(name + i)
            }

            info_of(&next)->Size = (fixed + units * 2) as u64
        }

        set_info(h.raw(), &next)
        const hook? = handle::watch_hook
        if hook != null {
            unsafe hook(
                handle::N_RENAMED,
                -1,
                from_dir.value,
                from.bytes(),
                -100,
                target.bytes(),
                is_dir_info(&buf),
            )
        }
    }

    priv fn canonicalize_uefi(path: OsStr) panic(FsError!) -> OsString {
        need_name(path)
        var full = absolute(path)
        var h = unsafe Handle::adopt(
            efi_open(cwd(), full.as_os_str(), EFI_READ, 0),
        )

        return full
    }


    priv fn set_current_dir_uefi(path: OsStr) panic(FsError!) {
        need_name(path)
        var full = absolute(path)
        if metadata_at_uefi(cwd(), full.as_os_str(), true).file_type != FileType::Dir {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }

        set_cwd(full)
    }

    priv fn set_times_uefi(h: RawHandle, accessed: i64?, modified: i64?) panic(FsError!) {
        var buf = get_info(h)
        unsafe {
            const unsafe *info = info_of(&buf)
            if accessed != null {
                efi_time(accessed, &info->LastAccessTime)
            }

            if modified != null {
                efi_time(modified, &info->ModificationTime)
            }
        }

        set_info(h, &buf)
        handle::note_handle(h, handle::N_METADATA)
    }


    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        const h = efi_open(cwd(), path, EFI_READ, 0)
        r._dir = h.value
        var buf = get_info(h)
        if !is_dir_info(&buf) {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }
    }

    priv fn dir_close(dir: isize) {
        try {
            handle::close_raw(RawHandle { value: dir })
        } catch { }
    }

    // A Read of a directory gives the next entry's EFI_FILE_INFO, nothing at the end.
    priv fn dir_next(@inout r: DirReader) panic(FsError!) -> bool {
        handle::efi_live()
        const unsafe *f = handle::efi_file(RawHandle { value: r._dir })
        loop {
            if r._buf.size() < 512 {
                r._buf = [u8]::with_size(512)
            }

            var n = r._buf.size() as cold::EfiUintn
            const unsafe *np                      = unsafe &n
            const unsafe *bp                      = unsafe (&r._buf[0] as unsafe *void)
            var          st: efi_base::EFI_STATUS = 0
            cold::firmware(
                fn ()|f, np, bp, *st| {
                    *st = unsafe f->Read(f, np, bp)
                },
            )

            if st == efi_base::EFI_BUFFER_TOO_SMALL {
                r._buf = [u8]::with_size(n as usize)
                continue
            }

            handle::efi_check(st)
            if n == 0 {
                return false
            }

            const unsafe *info = unsafe (&r._buf[0] as unsafe *efi_misc::EFI_FILE_INFO)
            const        fixed = efi_misc::SIZE_OF_EFI_FILE_INFO as usize
            unsafe {
                const        units = ((info->Size as usize) - fixed) / 2
                const unsafe *name = (&r._buf[0] as unsafe *u8 + fixed) as unsafe *const u16
                r._name = OsString::from_wide(Slice<const u16>(name, units))
                r._type = if (info->Attribute & EFI_DIR) != 0 => FileType::Dir
                          else => FileType::File
            }

            if !is_dots(r._name.bytes()) {
                return true
            }
        }
    }
}

// --- legacy BIOS: FAT over int 13h or ATA (standin/fat.k) ------------------

eval if backend!(legacy16, legacy) {
    // `path` under `dir` as the absolute path the FAT driver takes
    priv fn fat_path(dir: RawHandle, path: OsStr) panic(FsError!) -> OsString {
        const b = path.bytes()
        for var i: usize = 0; i < b.size(); ++i {
            if b[i] == 0 {
                cold::fail_fs(cold::invalid_input())
            }
        }

        need_name(path)
        if dir.value == -100 || b[0] == 0x2F || b[0] == 0x5C {
            return absolute(path)
        }

        // a pipe end is no FAT record: is_dir would read its ring as one
        if standin_pipe::is_pipe(dir.value) || !standin_fat::is_dir(dir.value) {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }

        return absolute_in(standin_fat::dir_path(dir.value), path)
    }

    // FAT's date, time and hundredths as nanoseconds since 1970, the
    // local time FAT keeps read as UTC; null for the zero date of a time
    // never written
    priv fn fat_ns(date: u32, time: u32, cs: u32) -> i64? {
        if date == 0 {
            return null
        }

        const day = days_from_civil(
            ((date >> 9) + 1980) as i64,
            ((date >> 5) & 15) as i64,
            (date & 31) as i64,
        )

        const s = day * 86400 + (time >> 11) as i64 * 3600 + ((time >> 5) & 63) as i64 * 60
        +((time & 31) * 2 + cs / 100) as i64
        return s * 1000000000 + (cs % 100) as i64 * 10000000
    }

    // `ns` as FAT's date and time, held to the years FAT has (1980-2107)
    priv fn fat_date(ns: i64, @inout date: u32, @inout time: u32) {
        var c = Civil()
        civil_of(ns, &c)
        if c.year < 1980 {
            date = (1 << 5) | 1
            time = 0
            return
        }

        if c.year > 2107 {
            date = (127 << 9) | (12 << 5) | 31
            time = (23 << 11) | (59 << 5) | 29
            return
        }

        date = (((c.year - 1980) << 9) | (c.month << 5) | c.day) as u32
        time = ((c.hour << 11) | (c.minute << 5) | (c.second / 2)) as u32
    }

    priv fn fat_metadata(i: standin_fat::Info) -> Metadata {
        const modified? = fat_ns(i.wdate, i.wtime, 0)
        const accessed? = fat_ns(i.adate, 0, 0)
        return Metadata {
            file_type: if (i.attr & standin_fat::ATTR_DIR) != 0 => FileType::Dir
                       else => FileType::File,
            size:      i.size as u64,
            modified:  modified ?? 0,
            accessed:  accessed ?? (modified ?? 0),
            created:   fat_ns(i.cdate, i.ctime, i.ctenth),
            mode:      if (i.attr & standin_fat::ATTR_RDONLY) != 0 => 0o444 as u16
                       else => 0o666 as u16,
        }
    }

    priv fn open_at_legacy(dir: RawHandle, path: OsStr, opts: OpenOptions) panic(FsError!) -> Handle {
        var flags: u32 = 0
        if opts.read {
            flags = flags | standin_fat::O_READ
        }

        if opts.write {
            flags = flags | standin_fat::O_WRITE
        }

        if opts.append {
            flags = flags | standin_fat::O_APPEND
        }

        if opts.truncate {
            flags = flags | standin_fat::O_TRUNC
        }

        if opts.create {
            flags = flags | standin_fat::O_CREATE
        }

        if opts.create_new {
            flags = flags | standin_fat::O_EXCL
        }

        var full = fat_path(dir, path)
        // sys::watch hears of the file as made only when this open makes it
        const hook? = handle::watch_hook
        var   made  = false
        if hook != null && (opts.create || opts.create_new) {
            try {
                standin_fat::stat(full.bytes())
            } catch e: NotFound {
                made = true
            } catch { }
        }

        var h = unsafe Handle::adopt(
            RawHandle { value: standin_fat::open(full.bytes(), flags) },
        )

        if opts.directory && !standin_fat::is_dir(h.raw().value) {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }

        if hook != null {
            unsafe hook(
                opened_kind(made, opts.truncate),
                h.raw().value,
                -100,
                full.bytes(),
                -1,
                b"",
                false,
            )
        }

        return h
    }

    priv fn metadata_at_legacy(dir: RawHandle, path: OsStr, follow: bool) panic(FsError!) -> Metadata {
        var full = fat_path(dir, path)
        return fat_metadata(standin_fat::stat(full.bytes()))
    }

    priv fn handle_metadata_legacy(h: RawHandle) panic(FsError!) -> Metadata {
        return fat_metadata(standin_fat::info(h.value))
    }

    priv fn exists_legacy(path: OsStr) -> bool {
        try {
            metadata_at_legacy(cwd(), path, true)
            return true
        } catch {
            return false
        }
    }

    priv fn file_type_legacy(path: OsStr, follow: bool) panic(FsError!) -> FileType {
        return metadata_at_legacy(cwd(), path, follow).file_type
    }

    priv fn size_legacy(path: OsStr) panic(FsError!) -> u64 {
        return metadata_at_legacy(cwd(), path, true).size
    }

    priv fn seek_legacy(h: RawHandle, offset: i64, whence: Whence) panic(FsError!) -> u64 {
        return standin_fat::seek_by(h.value, whence as u8 as u32, offset)
    }

    priv fn set_len_legacy(h: RawHandle, size: u64) panic(FsError!) {
        standin_fat::set_len(h.value, size)
        handle::note_handle(h, handle::N_MODIFIED)
    }

    priv fn sync_all_legacy(h: RawHandle) panic(FsError!) {
        standin_fat::sync(h.value)
    }

    priv fn create_dir_at_legacy(dir: RawHandle, path: OsStr, mode: u16) panic(FsError!) {
        var full = fat_path(dir, path)
        standin_fat::mkdir(full.bytes())
        const hook? = handle::watch_hook
        if hook != null {
            unsafe hook(
                handle::N_CREATED,
                -1,
                -100,
                full.bytes(),
                -1,
                b"",
                true,
            )
        }
    }

    priv fn remove_at_legacy(dir: RawHandle, path: OsStr, is_dir: bool) panic(FsError!) {
        var full = fat_path(dir, path)
        standin_fat::remove(full.bytes(), is_dir)
        const hook? = handle::watch_hook
        if hook != null {
            unsafe hook(
                handle::N_REMOVED,
                -1,
                -100,
                full.bytes(),
                -1,
                b"",
                is_dir,
            )
        }
    }

    priv fn rename_at_legacy(from_dir: RawHandle, from: OsStr, to_dir: RawHandle, to: OsStr, no_replace: bool) panic(FsError!) {
        var   a     = fat_path(from_dir, from)
        var   b     = fat_path(to_dir, to)
        var   dir   = false
        const hook? = handle::watch_hook
        if hook != null {
            dir = fat_metadata(standin_fat::stat(a.bytes())).file_type == FileType::Dir
        }

        standin_fat::rename(a.bytes(), b.bytes(), no_replace)
        if hook != null {
            unsafe hook(
                handle::N_RENAMED,
                -1,
                -100,
                a.bytes(),
                -100,
                b.bytes(),
                dir,
            )
        }
    }

    priv fn canonicalize_legacy(path: OsStr) panic(FsError!) -> OsString {
        var full = fat_path(cwd(), path)
        standin_fat::stat(full.bytes())
        return full
    }

    priv fn set_current_dir_legacy(path: OsStr) panic(FsError!) {
        var full = fat_path(cwd(), path)
        if fat_metadata(standin_fat::stat(full.bytes())).file_type != FileType::Dir {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }

        set_cwd(full)
    }

    priv fn set_times_legacy(h: RawHandle, accessed: i64?, modified: i64?) panic(FsError!) {
        var adate: u32? = null
        var wdate: u32? = null
        var wtime: u32? = null
        var d:     u32  = 0
        var t:     u32  = 0
        if accessed != null {
            fat_date(accessed ?? 0, &d, &t)
            adate = d
        }

        if modified != null {
            fat_date(modified ?? 0, &d, &t)
            wdate = d
            wtime = t
        }

        standin_fat::set_times(h.value, adate, wdate, wtime)
        handle::note_handle(h, handle::N_METADATA)
    }

    priv fn dir_open(@inout r: DirReader, path: OsStr) panic(FsError!) {
        var full = fat_path(cwd(), path)
        r._dir = standin_fat::open(full.bytes(), standin_fat::O_READ)
        if !standin_fat::is_dir(r._dir) {
            cold::fail_fs_kind(ErrorKind::NotADirectory, 0, false)
        }
    }

    priv fn dir_close(dir: isize) {
        try {
            standin_fat::close(dir)
        } catch { }
    }

    priv fn dir_next(@inout r: DirReader) panic(FsError!) -> bool {
        var dir = false
        if !standin_fat::dir_step(r._dir, &r._name, &dir) {
            return false
        }

        r._type = if dir => FileType::Dir else => FileType::File
        return true
    }
}
