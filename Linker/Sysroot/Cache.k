/// --- The Kairo Project -------------------------------- Sysroot/Cache.k --- ///
///
///   The sysroot cache (SysRoot.md 4.11):
///
///     <root>/stage/<stage>-<key>/     one dir per stage key, `.ok` inside
///     <root>/stage/<stage>-<key>.tmp  being written; renamed on success
///     <root>/stage/<stage>-<key>.failed  a failed stage: log/; retried
///     <root>/sysroots/<key>/          finished sysroots
///     <root>/by-name/<name>           names sysroots/<key>
///     <root>/by-name-share/<name>     sha256 of the share's registry.toml
///                                     the entry was published under
///     <root>/locks/<key>.lock         flock: concurrent builds of one key wait
///     <root>/verify/<sha(dir)>        tree_sha256 verification memo
///     <root>/build-id                 compiler_build_id memo
///
///   Root: $KAIRO_SYSROOT_CACHE, else <toolchain cache root>/sysroot with the
///   toolchain cache root as Driver.md defines it ($KAIRO_CACHE_DIR,
///   $XDG_CACHE_HOME/kairo, ~/.cache/kairo, %LOCALAPPDATA%/kairo).
///
///   by-name entries are symlinks (-> ../sysroots/<key>), rewritten
///   atomically (a new link renamed over the old). On Windows, and where a
///   symlink cannot be made, the entry is a one-line file holding the key:
///   a Windows rename of a link moves the sysroot it names instead. lookup
///   reads either form.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/Process.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "algorithm"
ffi "c++" import "vector"

import API::EnvNames::{
    EnvNames,
    cache_root,
}
import API::FS::LinkFS
import API::Text::LinkText
import Support::FileIO::AtomicFile::unique_suffix
import Sysroot::SysUtil::SysUtil

/// An exclusive lock on a file, held until the object is destroyed. Blocks:
/// a second ensure of the same key waits for the first and then finds its
/// result instead of building it again.
pub class SysLock {
    priv var _fd: i32 = -1

    pub fn SysLock(self) {
        self._fd = -1
    }

    /// False if the lock file cannot be opened or locked, with `why` set to
    /// the system's message.
    pub fn acquire(self, const path: string, why: *string? = &null) -> bool {
        LinkFS::make_dirs(LinkFS::parent(path))
        var fd: i32 = -1
        var ec = llvm::sys::fs::openFileForReadWrite(
            llvm::Twine(kairo::sref(path)),
            &fd,
            llvm::sys::fs::CD_OpenAlways,
            llvm::sys::fs::OF_None,
        )

        if ec.value() == 0 {
            ec = llvm::sys::fs::lockFile(fd)
            if ec.value() != 0 {
                llvm::sys::Process::SafelyCloseFileDescriptor(fd)
            }
        }

        if ec.value() != 0 {
            if why != &null {
                *unwrap!(why) = kairo::std::from_std_string<string>(ec.message())
            }

            return false
        }

        self._fd = fd
        return true
    }

    pub fn release(self) {
        if self._fd < 0 {
            return
        }

        llvm::sys::fs::unlockFile(self._fd)
        llvm::sys::Process::SafelyCloseFileDescriptor(self._fd)
        self._fd = -1
    }

    fn op finally(self) {
        self.release()
    }
}

pub class SysCache {
    pub var root: string

    pub fn SysCache(self, const root: string) {
        self.root = LinkText::strip_slash(root.copy())
    }

    /// The `schema` field of every key object (Compiler/Spec/SysRoot.md
    /// section 7), written by both key builders (Generator's _key_json,
    /// Sdk's _key and the MSVC tools key): a bump re-keys every root.
    pub static fn key_schema() -> string {
        return "1"
    }

    /// The file ksys writes into every root it builds
    pub static fn record_name() -> string {
        return ".kairo-sysroot.json"
    }

    /// With caches off, cache_root() is "" so only a directory
    /// $KAIRO_SYSROOT_CACHE names outright is a root: no sysroot is read
    /// from or built into the toolchain cache.
    pub static fn default_root() -> string {
        var r = LinkFS::env(EnvNames::kairo_sysroot_cache())
        if !r.is_empty() {
            return SysCache::_slashes(LinkText::strip_slash(r.copy()))
        }

        r = cache_root()
        if r.is_empty() {
            return ""
        }

        return SysCache::_slashes(r.copy() + "/sysroot")
    }

    pub fn stage_dir(self, const stage: string, const key: string) -> string {
        return f"{self.root}/stage/{stage}-{key}"
    }

    pub fn sysroot_dir(self, const key: string) -> string {
        return f"{self.root}/sysroots/{key}"
    }

    pub fn lock_path(self, const key: string) -> string {
        return f"{self.root}/locks/{key}.lock"
    }

    /// The finished sysroot `name` points at; "" when there is none (or
    /// the entry dangles: its key was removed by gc or rm).
    pub fn lookup(self, const name: string) -> string {
        var entry = f"{self.root}/by-name/{name}"
        if LinkFS::is_dir(entry) {
            return LinkFS::real(entry.copy())
        }

        if LinkFS::is_file(entry) {
            var key = ""
            LinkFS::read(entry, &key)
            key = LinkText::trim(key)
            // an empty key would name sysroots/ itself
            var dir = self.sysroot_dir(key)
            if !key.is_empty() && LinkFS::is_dir(dir) {
                return dir
            }
        }

        return ""
    }

    /// lookup(), but an entry published under another share tree than
    /// `share_dir` is a miss: the share's registry.toml names the hash of
    /// every input, so a rebuilt share changes the key the entry was built
    /// for. "" for `share_dir` skips the check (SDK-staged entries have no
    /// share). Without a stamp an entry made by hand is served, wherever its
    /// root comes from, and a root that ksys built into this cache is a miss:
    /// 0.3.3 and older wrote none, for their own libc and LLVM
    pub fn lookup_current(self, const name: string, const share_dir: string) -> string {
        var dir = self.lookup(name)
        if dir.is_empty() || share_dir.is_empty() {
            return dir
        }

        var stamp = ""
        if LinkFS::read(f"{self.root}/by-name-share/{name}", &stamp) {
            if LinkText::trim(stamp) != SysCache::_share_id(share_dir) {
                return ""
            }
        } else if LinkFS::is_file(f"{dir}/{SysCache::record_name()}")
            && LinkFS::real(LinkFS::parent(dir)) == LinkFS::real(
                f"{self.root}/sysroots",
            ) {
            return ""
        }

        return dir
    }

    /// The key by-name/`name` points at; "" for none.
    pub fn key_of(self, const name: string) -> string {
        var dir = self.lookup(name)
        if dir.is_empty() {
            return ""
        }

        return LinkFS::filename(dir)
    }

    /// sha256 of the share's registry.toml; "" when it cannot be read.
    priv static fn _share_id(const share_dir: string) -> string {
        return SysUtil::sha256_file(
            LinkText::join(share_dir.copy(), "registry.toml"),
        )
    }

    /// Points by-name/`name` at sysroots/`key`, replacing any old entry in
    /// one rename so a concurrent lookup sees the old root or the new one.
    /// `share_dir` is the share tree the key was computed from; its
    /// registry digest is stamped after the rename, so a lookup between the
    /// two sees a stale stamp (a miss that re-ensures), never a fresh one on
    /// an old root. False with `err` set (the path and the system's message)
    /// when a file cannot be written.
    pub fn publish(self,
                   const name:      string,
                   const key:       string,
                   const share_dir: string,
                   @inout err:      string) -> bool {
        var why = ""
        var dir = f"{self.root}/by-name"
        if !LinkFS::make_dirs(dir, &why) {
            err = f"cannot create {dir}: {why}"
            return false
        }

        var entry  = f"{dir}/{name}"
        var tmp    = f"{dir}/.{name}.tmp-{llvm::sys::Process::getProcessId()}"
        var linked = false
        eval if defined!(_WIN32) {
            // A file cannot replace a directory there: an entry that is a link
            // goes first, and a root moved here by the rename of one is moved
            // aside (gc drops it if the removal fails).
            if !LinkFS::is_file(entry) {
                LinkFS::remove(entry)
                if LinkFS::is_dir(entry) {
                    var aside = f"{dir}/.{name}.stale-{unique_suffix()}"
                    LinkFS::rename(entry, aside)
                    LinkFS::remove_tree(aside)
                }
            }
        } else {
            linked = LinkFS::symlink(f"../sysroots/{key}", tmp) && LinkFS::is_dir(tmp)
        }

        if !linked {
            LinkFS::remove(tmp)
            if !LinkFS::write(tmp, key.copy() + "\n", &why) {
                err = f"cannot write {tmp}: {why}"
                return false
            }
        }

        if !LinkFS::rename(tmp, entry, &why) {
            LinkFS::remove(tmp)
            err = f"cannot write {entry}: {why}"
            return false
        }

        var stamp = f"{self.root}/by-name-share/{name}"
        if share_dir.is_empty() {
            LinkFS::remove(stamp)
            return true
        }

        LinkFS::make_dirs(LinkFS::parent(stamp))
        if !LinkFS::write(stamp, SysCache::_share_id(share_dir) + "\n", &why) {
            err = f"cannot write {stamp}: {why}"
            return false
        }

        return true
    }

    /// `name -> key` lines, sorted by name.
    pub fn list(self) -> [string] {
        var names = SysUtil::list_dir(f"{self.root}/by-name")
        SysUtil::sort(&names)
        var out: [string]
        for *n in names {
            if LinkText::starts_with(n->copy(), ".") {
                continue
            }

            var key = self.key_of(*n)
            if key.is_empty() {
                out.push(f"{*n}  (dangling)")
            } else {
                out.push(f"{*n}  {self.sysroot_dir(key)}")
            }
        }

        return out
    }

    /// Removes by-name/`name`, and its sysroot when no other name points
    /// at it. False when there is no such name.
    pub fn remove_name(self, const name: string) -> bool {
        var entry = f"{self.root}/by-name/{name}"
        if !LinkFS::exists(entry) && !LinkFS::is_dir(entry) {
            return false
        }

        var key = self.key_of(name)
        LinkFS::remove(entry)
        LinkFS::remove(f"{self.root}/by-name-share/{name}")
        if !key.is_empty() && !self._referenced(key) {
            LinkFS::remove_tree(self.sysroot_dir(key))
        }

        return true
    }

    /// Drops sysroots no name points at, and stage dirs (finished, partial
    /// or failed) older than `max_age_ticks` before `now`. Returns what it
    /// removed, one path per entry.
    pub fn gc(self, now: u64, max_age_ticks: u64) -> [string] {
        var removed: [string]
        for *name in LinkFS::list_dir(f"{self.root}/by-name") {
            if LinkText::starts_with(name->copy(), ".") {
                var p = f"{self.root}/by-name/{*name}"
                LinkFS::remove(p)
                if LinkFS::is_dir(p) {
                    LinkFS::remove_tree(p)
                }

                removed.push(p)
                continue
            }

            if self.key_of(*name).is_empty() {
                var p = f"{self.root}/by-name/{*name}"
                LinkFS::remove(p)
                removed.push(p)
            }
        }

        for *key in LinkFS::list_dir(f"{self.root}/sysroots") {
            if !self._referenced(*key) {
                var p = self.sysroot_dir(*key)
                LinkFS::remove_tree(p)
                removed.push(p)
            }
        }

        for *s in LinkFS::list_dir(f"{self.root}/stage") {
            var p = f"{self.root}/stage/{*s}"
            var t = LinkFS::mtime(p)
            if t != 0 && now > t && now - t > max_age_ticks {
                LinkFS::remove_tree(p)
                removed.push(p)
            }
        }

        return removed
    }

    /// The cache filesystem's clock, read as a fresh file's mtime: gc
    /// compares it with entries' mtimes, which that same clock wrote.
    pub fn now(self) -> u64 {
        LinkFS::make_dirs(self.root)
        var p = f"{self.root}/.now-{llvm::sys::Process::getProcessId()}"
        LinkFS::write(p, "")
        var t = LinkFS::mtime(p)
        LinkFS::remove(p)
        return t
    }

    priv fn _referenced(self, const key: string) -> bool {
        for *name in LinkFS::list_dir(f"{self.root}/by-name") {
            if !LinkText::starts_with(name->copy(), ".") && self.key_of(*name) == key {
                return true
            }
        }

        return false
    }

    priv static fn _slashes(const s: string) -> string {
        var out = s.copy()
        eval if defined!(_WIN32) {
            out = ""
            for c in s {
                out.push(if (c == '\\') => ('/') else => c)
            }
        }

        return out
    }
}

/// A stage dir's life: `<dir>.tmp` while it is written, renamed to `<dir>`
/// with `.ok` inside on success, or to `<dir>.failed` (log/ kept) on failure.
pub class SysStage {
    pub var dir: string

    pub fn SysStage(self, const dir: string) {
        self.dir = dir.copy()
    }

    pub fn done(self) -> bool {
        return LinkFS::is_file(self.dir.copy() + "/.ok")
    }

    pub fn tmp(self) -> string {
        return self.dir.copy() + ".tmp"
    }

    pub fn log_dir(self) -> string {
        return self.tmp() + "/log"
    }

    /// A fresh `.tmp` with log/. Anything left by a crashed run goes first.
    pub fn begin(self) -> bool {
        LinkFS::remove_tree(self.tmp())
        return LinkFS::make_dirs(self.log_dir())
    }

    /// False with `err` set (the path and the system's message) on failure.
    pub fn commit(self, @inout err: string) -> bool {
        var why = ""
        if !LinkFS::write(self.tmp() + "/.ok", "", &why) {
            err = f"cannot write {self.tmp()}/.ok: {why}"
            return false
        }

        LinkFS::remove_tree(self.dir.copy() + ".failed")
        LinkFS::remove_tree(self.dir)
        if !LinkFS::rename(self.tmp(), self.dir, &why) {
            err = f"cannot rename {self.tmp()} to {self.dir}: {why}"
            return false
        }

        return true
    }

    /// Keeps the log as `<dir>.failed`; returns its log path.
    pub fn fail(self, const why: string) -> string {
        LinkFS::write(self.log_dir() + "/error.txt", why.copy() + "\n")
        LinkFS::remove_tree(self.dir.copy() + ".failed")
        LinkFS::rename(self.tmp(), self.dir.copy() + ".failed")
        return self.dir.copy() + ".failed/log"
    }

    /// A refusal is not a failure: nothing was attempted worth a log.
    pub fn abandon(self) {
        LinkFS::remove_tree(self.tmp())
    }
}
