/// --- The Kairo Project ------------------ Support/FileIO/AtomicFile.k --- ///
///
///   Atomic file publish for the caches, the stat they key entries on, the
///   sweep of what an interrupted publish leaves behind, and the lock file
///   a publish that must check before it renames holds.
///
///   A cache shared by parallel builds must never let a reader see half an
///   entry. A publish writes a private temporary beside the destination and
///   renames it over the destination: on one filesystem the rename is
///   atomic, so a reader opens the old entry or the new one, never a torn
///   one. Two writers of the same entry write the same bytes, and the last
///   rename wins.
///
///   replace_file is the publish for a file that is the user's own: it keeps
///   what a rename would lose, and says why it failed.
///
///   Portable through llvm::sys::fs. On Windows llvm's rename replaces an
///   existing file (SetFileInformationByHandle with ReplaceIfExists) and
///   moves a directory to a free name. A rename that Windows refuses (the
///   destination is open or mapped) is a failed publish, not an error: the
///   caller treats the entry as not stored.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/FileSystem.hh" // same_attributes
ffi "c++" import "Native/Shims.hh" // sync_fd
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Win32.hh" // replace_file
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/Support/Chrono.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/Support/Process.h"
ffi "c++" import "llvm/Support/RandomNumberGenerator.h"
ffi "c++" import "llvm/Support/Signals.h"
ffi "c++" import "llvm/Support/WindowsError.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "chrono"
ffi "c++" import "system_error"
ffi "c++" import "thread"

import Native::Shims::write_file_exact
import Support::Ascii::{
    find,
    string_from_ref,
}
import Support::FileIO::Path::Path
import std::io

/// How long rename_path keeps trying a directory move Windows refuses.
eval RENAME_RETRY_NS: u64 = 2000000000

/// 64 random bits for this process's temporary names (temp_path_for):
/// read once, from the OS's random source.
fn process_nonce_() -> u64 {
    var r: u64 = 0
    var ec = llvm::getRandomBytes(
        unsafe ((&r as unsafe *u64) as unsafe *void),
        8,
    )

    if ec.value() != 0 || r == 0 {
        // no random source: the clock still tells two hosts' processes apart
        // far better than the pid alone
        r = now_ns() ^ ((llvm::sys::Process::getProcessId() as u64) << 32)
    }

    return r
}

/// `<pid>-<nonce>-<n>`: a name part no other call, thread or process
/// makes, for a private file or tree beside a shared one (temp_path_for,
/// a tree moved aside).
pub fn unique_suffix() -> string {
    // Names minted by this process; with the pid it makes every name
    // unique, across threads too. An Atomic, not a u64 global: i686
    // aligns a plain u64 to 4 bytes, and an underaligned 64-bit atomic is
    // a libatomic call that musl does not provide.
    static seq: kairo::std::Atomic<u64> = kairo::std::Atomic<u64>(0)
    // a cache directory shared by hosts or containers sees one pid in
    // several processes at once; the nonce keeps their names apart
    static nonce: u64 = process_nonce_()
    var    n          = seq.fetch_add(1, kairo::std::MemoryOrder::relaxed)

    return f"{llvm::sys::Process::getProcessId()}-{nonce}-{n}"
}

/// The private name a publish of `path` writes first:
/// `<path>.tmp-<pid>-<nonce>-<n>.tmp` (unique_suffix), in `path`'s
/// directory so the rename stays on one filesystem. Both ends mark it (see
/// is_leftover_temp), and it never ends in an entry's own suffix (`.o`), so
/// a sweep of entries by suffix skips it.
pub fn temp_path_for(const path: string) -> string {
    return f"{path}.tmp-{unique_suffix()}.tmp"
}

/// Moves `from` to `to`, a file or a directory. Atomic on one
/// filesystem. A file replaces an existing file at `to`; a directory
/// fails if `to` is a non-empty directory (on Windows, any directory).
/// False when the move fails; `from` is then left where it was, and `why`,
/// when given, holds the system's message.
///
/// `from` must not be a symlink on Windows: llvm opens the source through
/// the link, so the directory or file it names is what moves.
pub fn rename_path(const from: string, const to: string, why: *string? = &null) -> bool {
    var ec = llvm::sys::fs::rename(
        llvm::Twine(kairo::sref(from)),
        llvm::Twine(kairo::sref(to)),
    )

    // Windows refuses to move a directory while a file in it is open (a
    // virus scanner reads what was just written) or while a removed `to` is
    // still being deleted. Both pass, so a refusal with `to` free is tried
    // again; one with `to` there is final.
    eval if defined!(_WIN32) {
        var denied = cxx::std::make_error_code(
            cxx::std::errc::permission_denied,
        ).value()

        var start = now_ns()
        while ec.value() == denied
            && now_ns() - start < RENAME_RETRY_NS
            && !llvm::sys::fs::exists(llvm::Twine(kairo::sref(to))) {
            cxx::std::this_thread::sleep_for(cxx::std::chrono::milliseconds(10))
            ec = llvm::sys::fs::rename(
                llvm::Twine(kairo::sref(from)),
                llvm::Twine(kairo::sref(to)),
            )
        }
    }

    if ec.value() != 0 && why != &null {
        *unwrap!(why) = kairo::std::from_std_string<string>(ec.message())
    }

    return ec.value() == 0
}

/// Ends a publish through `tmp`: renames it over `path` when it was
/// `written` whole, and removes it when either step failed.
fn finish_publish_(const tmp: string, const path: string, written: bool) -> bool {
    if written && rename_path(tmp, path) {
        return true
    }

    Path::remove_file(tmp)
    return false
}

/// Writes `bytes` to `path` atomically (exact bytes, no newline
/// translation): through temp_path_for and rename_path. On failure the
/// temporary is removed and `path` is untouched.
pub fn publish_bytes(const path: string, const bytes: string) -> bool {
    var tmp = temp_path_for(path)
    return finish_publish_(tmp, path, Path::write_file(tmp, bytes))
}

/// Copies the file `from` to `to` atomically, as publish_bytes writes.
/// On failure the temporary is removed and `to` is untouched.
pub fn publish_copy(const from: string, const to: string) -> bool {
    var tmp = temp_path_for(to)
    var ec = llvm::sys::fs::copy_file(
        llvm::Twine(kairo::sref(from)),
        llvm::Twine(kairo::sref(tmp)),
    )

    return finish_publish_(tmp, to, ec.value() == 0)
}

fn is_errc_(const ec: cxx::std::error_code, e: cxx::std::errc) -> bool {
    return ec.value() == cxx::std::make_error_code(e).value()
}

/// Creates the empty file `path` with the permissions `mode`, less the umask,
/// only if nothing is there, in one step: llvm's CD_CreateNew is
/// O_CREAT | O_EXCL, and CREATE_NEW on Windows, so of two processes creating
/// one path exactly one succeeds.
priv fn _create_new(const path: string, mode: u32) -> cxx::std::error_code {
    var fd: i32 = -1
    var ec = llvm::sys::fs::openFileForWrite(
        llvm::Twine(kairo::sref(path)),
        &fd,
        llvm::sys::fs::CD_CreateNew,
        llvm::sys::fs::OF_None,
        mode,
    )

    if ec.value() == 0 {
        llvm::sys::Process::SafelyCloseFileDescriptor(fd)
    }

    return ec
}

/// Closes `fd` once what it names is on the device.
fn sync_and_close_(fd: i32) -> cxx::std::error_code {
    var ec: cxx::std::error_code
    if !kairo::sync_fd(fd) {
        ec = llvm::errnoAsErrorCode()
    }

    llvm::sys::Process::SafelyCloseFileDescriptor(fd)
    return ec
}

/// Waits until the names in the directory `dir` are on the device, where the
/// host lets a directory be opened for that.
fn sync_dir_(const dir: string) -> cxx::std::error_code {
    eval if !defined!(_WIN32) {
        var fd: i32 = -1
        if llvm::sys::fs::openFileForRead(llvm::Twine(kairo::sref(dir)), &fd).value() == 0 {
            return sync_and_close_(fd)
        }
    }

    return cxx::std::error_code()
}

/// Removes the temporary `tmp`, now and no more on a signal.
fn drop_temp_(const tmp: string) {
    Path::remove_file(tmp)
    llvm::sys::DontRemoveFileOnSignal(kairo::sref(tmp))
}

/// Writes `bytes` to `path` and waits until they are on the device.
fn write_synced_(const path: string, const bytes: string) -> cxx::std::error_code {
    var ec = write_file_exact(kairo::sref(path), kairo::sref(bytes))
    if ec.value() != 0 {
        return ec
    }

    var fd: i32 = -1
    ec = llvm::sys::fs::openFileForWrite(
        llvm::Twine(kairo::sref(path)),
        &fd,
        llvm::sys::fs::CD_OpenExisting,
    )

    return if ec.value() == 0 => sync_and_close_(fd) else => ec
}

/// Gives `tmp` the permissions of `path`, whose status is `was`. False when
/// a rename would still change what `path` is: its owner, its group, its
/// permissions or its extended attributes. The owner and the group come
/// first: a group's bits on another group's file let that group read it.
fn take_place_of_(const tmp:  string,
                  const path: string,
                  const was:  llvm::sys::fs::file_status) -> bool {
    var st: llvm::sys::fs::file_status
    if llvm::sys::fs::status(llvm::Twine(kairo::sref(tmp)), &st).value() != 0
        || st.getUser() != was.getUser()
        || st.getGroup() != was.getGroup() {
        return false
    }

    var a = kairo::sref(tmp)
    var b = kairo::sref(path)
    if !kairo::same_attributes(a.data(), a.size(), b.data(), b.size()) {
        return false
    }

    llvm::sys::fs::setPermissions(llvm::Twine(a), was.permissions())
    return llvm::sys::fs::status(llvm::Twine(a), &st).value() == 0
        && st.permissions() == was.permissions()
}

/// Puts the finished `tmp` in the place of the file `path`. Windows gives a
/// renamed file the access list of its directory, so there ReplaceFileW does it,
/// and a rename only on a file system that has no such call. False with the
/// system's message in `why`.
fn put_over_(const tmp: string, const path: string, why: *string) -> bool {
    eval if defined!(_WIN32) {
        var a = kairo::sref(tmp)
        var b = kairo::sref(path)
        var e = kairo::win32::replace_file(
            a.data(),
            a.size(),
            b.data(),
            b.size(),
        )

        if e == 0 {
            return true
        }

        // ERROR_INVALID_FUNCTION, ERROR_NOT_SUPPORTED, ERROR_CALL_NOT_IMPLEMENTED
        if e != 1 && e != 50 && e != 120 {
            *why = kairo::std::from_std_string<string>(
                llvm::mapWindowsError(e as u32).message(),
            )

            return false
        }
    }

    return rename_path(tmp, path, why)
}

/// Puts `bytes` in place of what the user's file `path` holds. At every
/// moment the old text or the new one is whole on the device.
///
/// The new text is written beside the file and renamed over it, and the file
/// keeps its owner, group and permissions. A symlink is followed: the file it
/// names is replaced, beside itself. Where a rename would change what the
/// user has (a hard link, another owner or group, extended attributes), or
/// is refused (a directory that takes no new file, a file that is a mount
/// point), the file is written in place while the temporary holds the new
/// text; the temporary is in the system's directory for them when it cannot
/// be beside the file.
/// Windows refuses to replace a file another program holds open: that is a
/// failure, never a write in place.
///
/// False when it fails, with the reason in `why`. The file is then as it
/// was, unless the write in place failed, or Windows took the old file away
/// and could not finish: `why` then names the temporary, which stays. An
/// interrupt removes the temporary while the file is still whole.
pub fn replace_file(const path: string, const bytes: string, why: *string) -> bool {
    var buf: llvm::SmallString<256>
    var was: llvm::sys::fs::file_status
    var ec   = llvm::sys::fs::real_path(llvm::Twine(kairo::sref(path)), &buf)
    var real = string_from_ref(buf.str())
    if ec.value() == 0 {
        ec = llvm::sys::fs::status(llvm::Twine(kairo::sref(real)), &was)
    }

    // a rename asks the directory, never the file: a read-only file stays as
    // it is
    if ec.value() == 0 {
        ec = llvm::sys::fs::access(
            llvm::Twine(kairo::sref(real)),
            llvm::sys::fs::AccessMode::Write,
        )
    }

    if ec.value() != 0 {
        *why = kairo::std::from_std_string<string>(ec.message())
        return false
    }

    if !llvm::sys::fs::is_regular_file(was) {
        *why = "not a regular file"
        return false
    }

    var by_rename = was.getLinkCount() == 1

    // the temporary's name is longer than the file's, which may already be as
    // long as a name can be
    var leaf = Path::filename_of(real)
    if leaf.size() > 96 {
        leaf = "source"
    }

    var tmp = temp_path_for(Path::join_str(Path::parent_of(real), leaf.copy()))
    ec = _create_new(tmp, 0o600)
    if is_errc_(ec, cxx::std::errc::permission_denied)
        || is_errc_(ec, cxx::std::errc::operation_not_permitted)
        || is_errc_(ec, cxx::std::errc::read_only_file_system) {
        by_rename = false
        var dirs: [string]
        eval if !defined!(_WIN32) {
            dirs.push("/var/tmp") // /tmp may be memory, gone with the power
        }

        llvm::sys::path::system_temp_directory(true, &buf)
        dirs.push(string_from_ref(buf.str()))
        for dir in dirs {
            tmp = temp_path_for(Path::join_str(dir, leaf.copy()))
            ec  = _create_new(tmp, 0o600)
            if ec.value() == 0 {
                break
            }
        }
    }

    if ec.value() == 0 {
        llvm::sys::RemoveFileOnSignal(kairo::sref(tmp))
        ec = write_synced_(tmp, bytes)
        if ec.value() != 0 {
            drop_temp_(tmp)
        }
    }

    if ec.value() != 0 {
        *why = kairo::std::from_std_string<string>(ec.message())
        return false
    }

    if by_rename && take_place_of_(tmp, real, was) {
        // a replace that Windows leaves half done may need it
        eval if defined!(_WIN32) {
            llvm::sys::DontRemoveFileOnSignal(kairo::sref(tmp))
        }

        if put_over_(tmp, real, why) {
            llvm::sys::DontRemoveFileOnSignal(kairo::sref(tmp))
            return true
        }

        eval if defined!(_WIN32) {
            if llvm::sys::fs::exists(llvm::Twine(kairo::sref(real))) {
                Path::remove_file(tmp)
            } else {
                *why = f"{*why}; the whole new text is in {tmp}"
            }

            return false
        }
    }

    ec = sync_dir_(Path::parent_of(tmp))
    if ec.value() != 0 {
        *why = kairo::std::from_std_string<string>(ec.message())
        drop_temp_(tmp)
        return false
    }

    // from here the temporary may be the only whole text
    llvm::sys::DontRemoveFileOnSignal(kairo::sref(tmp))
    ec = write_synced_(real, bytes)
    if ec.value() != 0 {
        *why = f"{kairo::std::from_std_string<string>(ec.message())}; the whole new text is in {tmp}"
        return false
    }

    Path::remove_file(tmp)
    return true
}

/// The last modification time and the size of `path`, symlinks followed.
/// `mtime` is nanoseconds since the Unix epoch, the clock now_ns reads, so
/// the two subtract to an age. False, with both left unchanged, when
/// `path` cannot be stat'd.
pub fn file_stat(const path: string, @inout mtime: u64, @inout size: u64) -> bool {
    var st: llvm::sys::fs::file_status
    var ec = llvm::sys::fs::status(llvm::Twine(kairo::sref(path)), &st, true)
    if ec.value() != 0 {
        return false
    }

    mtime = st.getLastModificationTime().time_since_epoch().count() as u64
    size  = st.getSize() as u64
    return true
}

/// Now, in nanoseconds since the Unix epoch: the clock file_stat's mtime
/// is on.
pub fn now_ns() -> u64 {
    return (cxx::std::chrono::duration_cast<cxx::std::chrono::nanoseconds>(
        cxx::std::chrono::system_clock::now().time_since_epoch(),
    ).count() as u64)
}

/// Sets `path`'s modification time to now: a cache marks an entry used, so
/// its age (file_stat's mtime) is the time since its last use. False when
/// the file is gone or its times cannot be set (a read-only store), which a
/// caller ignores: the entry then only ages from its store.
///
/// Safe beside other readers and writers of the entry: the bytes are not
/// touched, and a publish renaming a new file over it leaves this one's
/// times on the replaced file.
pub fn touch_now(const path: string) -> bool {
    var now = now_ns()
    var ec = llvm::sys::fs::setLastAccessAndModificationTime(
        llvm::Twine(kairo::sref(path)),
        llvm::sys::toTimePoint(
            (now / 1000000000) as cxx::std::time_t,
            (now % 1000000000) as u32,
        ),
    )

    return ec.value() == 0
}

/// True when the directory entry `name` is something an interrupted
/// publish left: a temporary (`.tmp-` anywhere, or a `.tmp` suffix), a
/// stale tree moved aside before a replace (`.stale-`), or a copy made to
/// publish a tree that could not be renamed (`.copy-`). Never a cache
/// entry, so a sweep may remove it once it is old enough that no live
/// publish still owns it.
pub fn is_leftover_temp(const name: string) -> bool {
    return find(name, ".tmp-", 0) != usize::MAX
        || name.ends_with(".tmp")
        || find(name, ".stale-", 0) != usize::MAX
        || find(name, ".copy-", 0) != usize::MAX
}

/// True when `name` is a temporary of a publish of the file `base`:
/// `<base>.tmp-<pid>-<nonce>-<n>.tmp` (temp_path_for).
pub fn is_temp_of(const name: string, const base: string) -> bool {
    return name.starts_with(base.copy() + ".tmp-") && name.ends_with(".tmp")
}

/// Adds to `doomed` every entry of `dir` that `base` selects (is_temp_of
/// `base`, or is_leftover_temp when `base` is empty) and that was last
/// modified more than `max_age_ns` before `now`; with `deep`, the
/// subdirectories are walked too. An entry that cannot be stat'd is kept.
/// With a `suffix`, the files whose names end with it are selected instead.
fn collect_stale_(const dir:    string,
                  const base:   string,
                  const suffix: string,
                  deep:         bool,
                  now:          u64,
                  max_age_ns:   u64,
                  doomed:       *[string]) {
    var ec: cxx::std::error_code
    var it = llvm::sys::fs::directory_iterator(
        llvm::Twine(kairo::sref(dir)),
        &ec,
        true,
    )

    var end            = llvm::sys::fs::directory_iterator()
    var subs: [string]
    while ec.value() == 0 && it != end {
        var raw = it->path()
        var p = string::from_bytes_unchecked(
            unsafe ((raw.data() as unsafe *const u8) as *const u8),
            raw.size(),
        )

        it.increment(&ec)
        var name = Path::filename_of(p)
        var hit =      if (!suffix.is_empty()) => (name.ends_with(suffix)
                      && llvm::sys::fs::is_regular_file(
                          llvm::Twine(kairo::sref(p)),
                      ))
                  else if (base.is_empty()) => (is_leftover_temp(name))
                  else => is_temp_of(name, base)
        if !hit {
            if deep && llvm::sys::fs::is_directory(llvm::Twine(kairo::sref(p))) {
                subs.push(p.copy())
            }

            continue
        }

        var mtime: u64 = 0
        var size:  u64 = 0
        if !file_stat(p, &mtime, &size) {
            continue
        }

        if now > mtime && now - mtime > max_age_ns {
            doomed->push(p.copy())
        }
    }

    for var q: usize = 0; q < subs.size(); ++q {
        collect_stale_(subs[q], base, suffix, deep, now, max_age_ns, doomed)
    }
}

/// Removes what collect_stale_ names; returns how many.
fn remove_stale_(const dir:    string,
                 const base:   string,
                 deep:         bool,
                 max_age_ns:   u64,
                 const suffix: string = "") -> usize {
    var doomed: [string]
    // Removed after the walk: the iterator must not see its directory change
    // under it.
    collect_stale_(dir, base, suffix, deep, now_ns(), max_age_ns, &doomed)
    var removed: usize = 0
    for p in doomed {
        if llvm::sys::fs::is_directory(llvm::Twine(kairo::sref(p))) {
            Path::remove_tree(p)
        } else {
            Path::remove_file(p)
        }

        removed += 1
    }

    return removed
}

/// Removes every entry directly in `dir` that is_leftover_temp names and
/// that was last modified more than `max_age_ns` ago: a file, or a
/// directory with everything under it. An entry that cannot be stat'd is
/// kept. Returns how many were removed.
pub fn sweep_leftover_temps(const dir: string, max_age_ns: u64) -> usize {
    return remove_stale_(dir, "", false, max_age_ns)
}

/// Removes the files directly in `dir` whose names end with `suffix` and
/// that were last modified more than `max_age_ns` ago, and nothing else: for
/// cache entries that are made again when one is missing. Returns how many
/// were removed.
pub fn sweep_older(const dir: string, const suffix: string, max_age_ns: u64) -> usize {
    return remove_stale_(dir, "", false, max_age_ns, suffix)
}

/// As sweep_leftover_temps, over `dir` and every directory under it: for
/// a tree only the publisher writes into.
pub fn sweep_leftover_temps_tree(const dir: string, max_age_ns: u64) -> usize {
    return remove_stale_(dir, "", true, max_age_ns)
}

/// Removes the temporaries of publishes of the file `base` (is_temp_of)
/// directly in `dir` that are older than `max_age_ns`, and nothing else: for
/// a directory other files live in. Returns how many were removed.
pub fn sweep_temps_of(const dir: string, const base: string, max_age_ns: u64) -> usize {
    return remove_stale_(dir, base, false, max_age_ns)
}

/// Takes the lock file `path` for this process, waiting up to `wait_ns`
/// for another holder to drop it (lock_file_drop).
///
/// The lock is the file's existence, made by _create_new. A lock older
/// than `stale_ns` is taken over: its holder crashed or was killed, since a
/// live one holds it only for a short check-and-publish. The age is read
/// again right before the stale file is removed, so a lock another process
/// took over in between, which has a new mtime, is left to it. An age is
/// used rather than the holder's process id: whether a pid is alive cannot
/// be asked the same way on every host, and a pid can be reused.
///
/// False when the lock is still held after `wait_ns`, or cannot be
/// created at all (the directory is missing or read-only); the caller
/// then goes on without it.
pub fn lock_file_take(const path: string, stale_ns: u64, wait_ns: u64) -> bool {
    var start        = now_ns()
    var pause: i64   = 100      // microseconds, doubled up to 10 ms
    var gone:  usize = 0
    while true {
        if _create_new(path, 0o666).value() == 0 {
            return true
        }

        var mtime: u64 = 0
        var size:  u64 = 0
        if !file_stat(path, &mtime, &size) {
            // Dropped between the create and the stat: try again at once. A
            // create that keeps failing with no file there cannot work.
            gone += 1
            if gone > 16 {
                return false
            }

            continue
        }

        var now = now_ns()
        if now >= mtime && now - mtime >= stale_ns {
            var again: u64 = 0
            if file_stat(path, &again, &size) && again == mtime {
                Path::remove_file(path)
            }

            continue
        }

        if now >= start && now - start >= wait_ns {
            return false
        }

        cxx::std::this_thread::sleep_for(cxx::std::chrono::microseconds(pause))
        if pause < 10000 {
            pause *= 2
        }
    }

    return false
}

/// Drops the lock lock_file_take took.
pub fn lock_file_drop(const path: string) {
    Path::remove_file(path)
}

pub fn Test() -> i32 {
    var errors = 0
    var check = fn (what: string, ok: bool) -> i32 {
        if ok {
            return 0
        }

        io::println(f"FAIL: {what}")
        return 1
    }

    var dir = Path::make_temp_dir("kairo-lock-test")
    if dir.is_empty() {
        io::println("FAIL: no temp dir")
        return 1
    }

    var lock = dir.copy() + "/entry.lock"
    var day  = (86400 as u64) * (1000000000 as u64)
    errors += check("take a free lock", lock_file_take(lock, day, 0))
    errors += check("the lock is a file", Path::exists_at(lock))
    errors += check(
        "a fresh lock is not taken twice",
        !lock_file_take(lock, day, 0),
    )

    errors += check(
        "a held lock is waited for, then refused",
        !lock_file_take(lock, day, 20000000),
    )

    errors += check("a stale lock is taken over", lock_file_take(lock, 0, 0))
    errors += check(
        "taken over, it is still held",
        !lock_file_take(lock, day, 0),
    )

    lock_file_drop(lock)
    errors += check("dropped, it is gone", !Path::exists_at(lock))
    errors += check("dropped, it is free", lock_file_take(lock, day, 0))
    lock_file_drop(lock)
    errors += check(
        "no directory, no lock",
        !lock_file_take(dir.copy() + "/none/entry.lock", day, day),
    )

    Path::remove_tree(dir)
    return errors
}
