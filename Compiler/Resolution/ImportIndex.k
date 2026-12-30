/// --- The Kairo Project --------------------- Resolution/ImportIndex.k --- ///
///
///   ImportIndex: which files under one search directory pin which module
///   path, at every depth.
///
///   What it keeps is facts about files, never answers to imports: the names
///   in each directory, and the path each .k file pins. A fact stands while
///   the StatKey taken before it was read is still the file's (Native/
///   FileSystem.hh), so a compile asks for one stat per directory and file
///   and reads only what changed. The facts are stored in the toolchain's
///   cache between compiles. With a stored index, a stale one, a damaged one
///   or none the answers are the same; a file whose facts are in any doubt is
///   read again.
///
///   Compiler/Spec/Imports.md#module-pinning has the rules this serves.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/FileSystem.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/ADT/StringSet.h"
ffi "c++" import "llvm/Support/Chrono.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "chrono"
ffi "c++" import "system_error"
ffi "c++" import "thread"

import Location::SourceManager::SourceManager
import Native::ObjCache::objcache_hash128
import Resolution::SearchRoot::{
    join_import_segments,
    read_module_pin,
    read_module_pin_bytes,
}
import Support::Ascii::string_from_ref
import Support::FileIO::AtomicFile::{
    file_stat,
    now_ns,
    publish_bytes,
    rename_path,
    sweep_leftover_temps,
    sweep_older,
}
import Support::FileIO::FileSystem::FileType
import Support::FileIO::Path::Path
import Support::Tuning::{
    CACHE_ENTRY_MAX_AGE_NS,
    CACHE_PARTIAL_MAX_AGE_NS,
    IMPORT_INDEX_PARALLEL_MIN,
    IMPORT_INDEX_THREADS_MAX,
    MTIME_SLACK_NS,
    NS_PER_SEC,
}
import std::c_char
import std::io

/// Bumped by any change to the stored format, to what is listed or to what
/// read_module_pin takes for a pin: a cache outlives the compiler that
/// filled it.
eval INDEX_FORMAT: u32 = 1

eval INDEX_SUFFIX: string = ".idx"

/// StatKey::kind
eval KIND_FILE: u32 = 1
eval KIND_DIR:  u32 = 2

/// "No such record", in a u32 that indexes one.
eval NO_RECORD: u32 = u32::MAX

/// Whether a directory below the search directory that is a checkout of its
/// own (it holds a `.git`) is searched. The one place that decides it.
fn searches_nested_checkouts() -> bool {
    return false
}

/// How many .k files are read and directories listed, in all the checkouts
/// below one search directory together, to say that an import which failed
/// means a file in one.
/// shortcut: a file past the limit is not named, raise it when one is missed
eval CHECKOUT_NAMES_MAX: usize = 2000

/// How many facts a check has to learn again before storing them pays: this
/// many, or this part of all of them. Below it the next check learns them
/// again, which costs less than writing the whole index.
eval STORE_MIN: usize = 64

/// One name in a listed directory: a .k file, a subdirectory, or a .k name
/// that leads to neither, which can come to lead to a file with no change to
/// the directory it is in.
///
/// A link to a directory is no entry. What it leads to is listed where it
/// lies when that is below the search directory, and is not searched when it
/// is not: a link to `/` would have a compile read the whole machine.
struct IndexEntry {
    pub var key:     kairo::StatKey ///< taken before the entry's facts were read
    pub var name_at: u32            = 0 ///< into IndexTree::names
    pub var name_n:  u32            = 0
    pub var pin_at:  u32            = 0 ///< the pinned path, `a::b`; none when pin_n is 0
    pub var pin_n:   u32            = 0
    pub var dir:     u32            = NO_RECORD ///< a directory's IndexDir; none for one first met by another path
    pub var trusted: u32            = 0 ///< the facts stand while `key` does
}

/// A listed directory: entries[first..first + count].
struct IndexDir {
    pub var first: u32 = 0
    pub var count: u32 = 0
}

/// The facts of one search directory. entries[0] is that directory, and a
/// directory's IndexDir comes after its parent's.
struct IndexTree {
    pub var entries: [IndexEntry]
    pub var dirs:    [IndexDir]
    pub var names:   string ///< the bytes of every name and pin
    pub var paths:   [string] ///< each directory's path with its `/`, parallel to `dirs`; not stored
}

/// A name readdir gave, with the type it gave for it.
struct FoundName {
    pub var name: string
    pub var kind: FileType
}

/// A directory still to be looked at.
struct PendingDir {
    pub var entry: u32
    pub var old:   u32    ///< its entry in the tree before, or NO_RECORD
    pub var path:  string ///< with its `/`, so that sorting by it orders whole relative paths
}

/// A file whose pin has to be read.
struct PendingFile {
    pub var entry:   u32
    pub var path:    string
    pub var pin:     string = ""
    pub var read_ok: bool   = false
}

/// An unsaved buffer that stands for a file, and what it pins.
struct BufferPin {
    pub var dev: u64
    pub var ino: u64
    pub var pin: string
}

/// A file or directory in a checkout that is not searched.
pub struct CheckoutFile {
    pub var path:     string
    pub var checkout: string ///< the directory that holds the `.git`
    pub var search:   string = "" ///< the -I with which the import finds the file, "" for none (ImportResolver::pinned_in_checkout)
}

/// What an entry is to the index: nothing it holds facts about, a file
/// whose pin it knows, or a directory it lists.
enum EntryRole derives u8 {
    Other = 0,
    Source,
    Dir,
}

fn role_of(kind: u32, const name: llvm::StringRef) -> EntryRole {
    if kind == KIND_DIR {
        return EntryRole::Dir
    }

    return if (kind == KIND_FILE && is_source_name(name)) => (EntryRole::Source)
           else => EntryRole::Other
}

/// A module.k pins its directory, not itself: the resolver reads it.
fn is_source_name(const name: llvm::StringRef) -> bool {
    return name.ends_with(kairo::sref(".k")) && name != kairo::sref("module.k")
}

fn stat_of(const path: string) -> kairo::StatKey {
    return kairo::stat_key(kairo::sref(path).data(), path.size())
}

fn same_key(const a: kairo::StatKey, const b: kairo::StatKey) -> bool {
    return a.dev == b.dev
        && a.ino == b.ino
        && a.size == b.size
        && a.mtime == b.mtime
        && a.ctime == b.ctime
        && a.kind == b.kind
}

/// The files under one search directory by the module path they pin.
///
/// Not thread-safe: its owner holds a lock (ImportResolver::_mu). The
/// threads it starts itself touch nothing else.
pub class ImportIndex {
    priv var _root:    string          ///< the directory's real path
    priv var _file:    string          ///< where the facts are stored; "" for nowhere
    priv var _threads: usize           ///< how many threads may stat and read
    priv var _sm:      *SourceManager? ///< whose unsaved buffers stand for files

    priv var _tree:    IndexTree
    priv var _pins:    {string: [string]} ///< module path -> files, relative to _root, sorted
    priv var _loaded:  bool               = false
    priv var _checked: bool               = false

    priv var _in_checkouts:   {string: CheckoutFile} ///< module path -> the first file that pins it (in_checkout)
    priv var _checkouts_read: bool                   = false

    /// How long before a check a file must have been last changed for its
    /// facts to be kept: a later edit can leave it the same times within
    /// one tick of a coarse file system clock.
    pub var slack_ns: u64 = MTIME_SLACK_NS

    /// How many files the last check read; the rest it knew. For the tests.
    pub var files_read: usize = 0

    // One check's working state, shared with the threads it starts.
    priv var _start: u64              = 0
    priv var _now:   [kairo::StatKey]     ///< parallel to _tree.entries as it was before the check
    priv var _todo:  [PendingFile]
    priv var _next: kairo::std::Atomic<usize> = kairo::std::Atomic<usize>(0)
    priv var _learnt:     usize = 0 ///< facts learnt that stand from here on
    priv var _relisted:   usize = 0 ///< directories that changed and have the names they had
    priv var _asked_devs: [u64]     ///< devices on_local_fs was asked about
    priv var _local_devs: [u64]     ///< those of them that are local

    /// ### Parameters
    /// - `root`: the search directory's real path
    /// - `cache_dir`: the toolchain's cache root; "" stores nothing
    /// - `threads`: how many threads the compile may use
    /// - `sm`: the source manager whose unsaved buffers replace files
    pub fn ImportIndex(self,
                       const root:      string,
                       const cache_dir: string,
                       threads:         usize,
                       sm:              *SourceManager? = null) {
        self._root = root.copy()
        self._sm   = sm
        self._threads = if (threads < IMPORT_INDEX_THREADS_MAX) => (threads)
                        else => IMPORT_INDEX_THREADS_MAX

        if !cache_dir.is_empty() {
            var id = f"{INDEX_FORMAT} {sizeof(IndexEntry)} {searches_nested_checkouts()} {kairo::effective_user()}\n{root}"
            self._file = cache_dir.copy() + "/imports/" + objcache_hash128(
                kairo::sref(id),
            ) + INDEX_SUFFIX
        }
    }

    /// The next answer looks at the files again.
    pub fn forget(self) {
        self._checked = false
    }

    /// The files that pin the module path `path` (`a::b`), relative to the
    /// search directory, in byte order of that relative path.
    pub fn files_pinning(self, const path: string) -> [string] {
        if !self._checked {
            self._checked = true
            self._check()
        }

        var none:   [string]
        var *files?          = self._pins.get(path)
        return if (files != null) => (unwrap!(files)->copy()) else => none
    }

    /// Whether the directory `dir`, a real path below the search directory, is
    /// one whose files this answers for. False in a checkout that is not
    /// searched, or below a name that starts with a dot.
    pub fn lists(self, const dir: string) -> bool {
        if !self._checked {
            self._checked = true
            self._check()
        }

        var want     = with_slash(dir)
        var at:  u32 = self._tree.entries[0].dir
        while at != NO_RECORD && self._tree.paths[at as usize] != want {
            var d   = self._tree.dirs[at as usize]
            var sub = NO_RECORD
            for var i = d.first; i < d.first + d.count && sub == NO_RECORD; ++i {
                var *e = &self._tree.entries[i as usize]
                if e->dir != NO_RECORD && want.starts_with(self._tree.paths[e->dir as usize]) {
                    sub = e->dir
                }
            }

            at = sub
        }

        // a checkout that is not searched is a directory with no entries
        return at != NO_RECORD && self._tree.dirs[at as usize].count != 0
    }

    /// A file that pins the module path `path` in a checkout below the search
    /// directory, which is not searched; null when none is found. For the
    /// report of an import that failed: the first call reads the checkouts, up
    /// to CHECKOUT_NAMES_MAX names, after one stat for each directory with
    /// nothing to list. They are read once in the life of the index: a language
    /// server checks again after an edit with the index it has, and a file made
    /// in a checkout meanwhile only lacks its note.
    pub fn in_checkout(self, const path: string) -> CheckoutFile? {
        if !self._checked {
            self._checked = true
            self._check()
        }

        if !self._checkouts_read {
            self._checkouts_read = true
            self._read_checkouts()
        }

        var *hit? = self._in_checkouts.get(path)
        if hit == null || join_import_segments(read_module_pin(hit->path.copy())) != path {
            return null
        }

        return CheckoutFile { path: hit->path.copy(), checkout: hit->checkout.copy() }
    }

    /// Fills _in_checkouts, a level of every checkout before the next level of
    /// any, so that a large one does not use up the limit alone.
    priv fn _read_checkouts(self) {
        self._in_checkouts.clear()
        var open: [CheckoutFile]
        for var d: usize = 1; d < self._tree.dirs.size(); ++d {
            // a checkout that is not searched is a directory with no entries
            var *dir = &self._tree.paths[d]
            if self._tree.dirs[d].count == 0 && Path::exists_at(dir->copy() + ".git") {
                open.push(
                    CheckoutFile { path: dir->copy(), checkout: dir->copy() },
                )
            }
        }

        var left = CHECKOUT_NAMES_MAX
        for var at: usize = 0; at < open.size() && left > 0; ++at {
            var dir                  = open[at].path.copy()
            var checkout             = open[at].checkout.copy()
            var found:   [FoundName]
            list_names(dir, dir == checkout, &found)
            found.sort_by(
                fn (a: *const FoundName, b: *const FoundName) || -> Ordering = a->name <=> b->name,
            )

            for *f in found {
                var subdir = f->kind == FileType::directory_file
                if !subdir
                    && !(f->kind == FileType::regular_file
                        && is_source_name(kairo::sref(f->name))) {
                    continue
                }

                if left == 0 {
                    return
                }

                left -= 1
                var path = dir.copy() + f->name
                if subdir {
                    open.push(
                        CheckoutFile { path: path + "/", checkout: checkout.copy() },
                    )

                    continue
                }

                var pin = join_import_segments(read_module_pin(path.copy()))
                if !pin.is_empty() && self._in_checkouts.get(pin) == null {
                    self._in_checkouts[pin] = CheckoutFile { path: path, checkout: checkout.copy() }
                }
            }
        }
    }

    /// Makes the facts those of the files as they are.
    priv fn _check(self) {
        self._start    = now_ns()
        self._learnt   = 0
        self._relisted = 0
        self._todo.clear()
        self._asked_devs.clear()
        self._local_devs.clear()
        if !self._loaded {
            self._loaded = true
            if !self._load() {
                self._tree = IndexTree{}
            }
        }

        self._now.clear()
        self._now.resize(self._tree.entries.size(), kairo::StatKey())
        if !self._now.is_empty() {
            self._now[0] = stat_of(self._root)
            self._run(false, self._now.size())
        }

        if !self._stands() {
            self._rebuild()
            // An output written beside the sources changes its directory's
            // times and none of its names.
            if self._learnt * STORE_MIN >= self._tree.entries.size()
                || self._learnt + self._relisted >= STORE_MIN {
                self._store()
            }
        }

        self.files_read = self._todo.size()
        self._collect_pins()
        self._now.clear()
        self._todo.clear()
    }

    /// Whether every fact in the tree is still one.
    priv fn _stands(self) -> bool {
        if self._now.is_empty() || !self._entry_stands(&self._tree, 0, self._now[0], self._root) {
            return false
        }

        for var d: usize = 0; d < self._tree.dirs.size(); ++d {
            var first = self._tree.dirs[d].first as usize
            for var i = first; i < first + (self._tree.dirs[d].count as usize); ++i {
                if !self._entry_stands(
                    &self._tree,
                    i,
                    self._now[i],
                    self._tree.paths[d],
                ) {
                    return false
                }
            }
        }

        return true
    }

    /// Whether the entry `i` of `t`, in the directory `dir`, still has its
    /// facts when `now` is its StatKey.
    priv fn _entry_stands(self,
                          t:         *IndexTree,
                          i:         usize,
                          const now: kairo::StatKey,
                          const dir: string) -> bool {
        var *e   = &t->entries[i]
        var name = Self::_text(t, e->name_at, e->name_n)
        if role_of(e->key.kind, name) == EntryRole::Other {
            return role_of(now.kind, name) != EntryRole::Source
        }

        return e->trusted != 0 && same_key(e->key, now) && self._is_local(now.dev, dir, name)
    }

    /// Whether facts read after `key` was taken can be kept: the file was
    /// last changed long enough ago, on a file system of this machine.
    priv fn _settled(self,
                     const key:  kairo::StatKey,
                     const dir:  string,
                     const name: llvm::StringRef) -> bool {
        return key.ctime != 0
            && key.ctime + self.slack_ns < self._start
            && self._is_local(key.dev, dir, name)
    }

    /// Whether device `dev`, which holds `name` in `dir`, is a file system of
    /// this machine; asked once per check, since a device number can come to
    /// mean another file system.
    priv fn _is_local(self, dev: u64, const dir: string, const name: llvm::StringRef) -> bool {
        if !(dev in self._asked_devs) {
            self._asked_devs.push(dev)
            var path = dir.copy() + string_from_ref(name)
            if kairo::on_local_fs(kairo::sref(path).data(), path.size()) {
                self._local_devs.push(dev)
            }
        }

        return dev in self._local_devs
    }

    priv static fn _text(t: *IndexTree, at: u32, n: u32) -> llvm::StringRef {
        return kairo::sref(t->names).substr(at as usize, n as usize)
    }

    /// Lists again what changed and copies the facts that stand, into a new
    /// tree. Directories are taken in byte order of their relative paths, a
    /// name with its `/`, so that one mounted in several places is always
    /// listed under the first of them.
    priv fn _rebuild(self) {
        var old = std::move(self._tree)
        self._tree = IndexTree{}
        self._todo.clear()

        var had  = !old.entries.is_empty()
        var root = IndexEntry{}
        root.key = if (had) => (self._now[0]) else => stat_of(self._root)
        self._tree.entries.push(root)

        var seen               = llvm::StringSet<llvm::MallocAllocator>()
        var open: [PendingDir]
        open.push(
            PendingDir {
                entry: 0,
                old:   if (had) => (0) else => NO_RECORD,
                path:  with_slash(self._root),
            },
        )

        while !open.is_empty() {
            var d   = open.remove(open.size() - 1)
            var key = self._tree.entries[d.entry as usize].key
            var id  = f"{key.dev} {key.ino}"
            if key.kind != KIND_DIR || seen.contains(kairo::sref(id)) {
                // listed by another path: this one has nothing of its own
                self._trust(d.entry, true, d.path)
                continue
            }

            seen.insert(kairo::sref(id))
            var subs: [PendingDir]
            var first              = self._tree.entries.size()
            self._take_dir(&old, d, &subs)
            self._tree.entries[d.entry as usize].dir = self._tree.dirs.size() as u32
            self._tree.dirs.push(
                IndexDir { first: first as u32, count: (self._tree.entries.size() - first) as u32 },
            )

            self._tree.paths.push(d.path.copy())
            subs.sort_by(
                fn (a: *const PendingDir, b: *const PendingDir) || -> Ordering = b->path <=> a->path,
            )

            open.append(subs)
        }

        self._run(true, self._todo.size())
        for var i: usize = 0; i < self._todo.size(); ++i {
            var *f = &self._todo[i]
            var *e = &self._tree.entries[f->entry as usize]
            e->pin_at = self._tree.names.size() as u32
            e->pin_n  = f->pin.size() as u32
            self._tree.names += f->pin
            if self._trust(f->entry, f->read_ok, f->path) {
                self._learnt += 1
            }
        }
    }

    /// Marks what was learnt of entry `i`, at `path`, as standing while its
    /// StatKey does, when it can be (_settled) and the reading worked.
    priv fn _trust(self, i: u32, read_ok: bool, const path: string) -> bool {
        var *e = &self._tree.entries[i as usize]
        if read_ok && self._settled(e->key, path, kairo::sref("")) {
            e->trusted = 1
        }

        return e->trusted != 0
    }

    /// The entries of the directory `d`: those of the tree before when its
    /// StatKey is the same, else what a new listing of it gives. Its
    /// subdirectories go onto `subs`.
    priv fn _take_dir(self, old: *IndexTree, const d: PendingDir, subs: *[PendingDir]) {
        var key    = self._tree.entries[d.entry as usize].key
        var before = IndexDir{}
        if d.old != NO_RECORD && old->entries[d.old as usize].dir != NO_RECORD {
            before = old->dirs[old->entries[d.old as usize].dir as usize]
            if self._entry_stands(old, d.old as usize, key, d.path) {
                self._tree.entries[d.entry as usize].trusted = 1
                for var i = before.first; i < before.first + before.count; ++i {
                    var *e  = &old->entries[i as usize]
                    var now = self._now[i as usize]
                    self._add(
                        old,
                        i,
                        Self::_text(old, e->name_at, e->name_n),
                        if (e->key.kind == KIND_DIR) => (now) else => no_dir(now),
                        d.path,
                        subs,
                    )
                }

                return
            }
        }

        var was: llvm::StringMap<u32>
        for var i = before.first; i < before.first + before.count; ++i {
            var *e = &old->entries[i as usize]
            was[Self::_text(old, e->name_at, e->name_n)] = i
        }

        var found: [FoundName]
        var listed             = list_names(d.path, d.entry == 0, &found)
        var first              = self._tree.entries.size()
        var same               = d.old != NO_RECORD && old->entries[d.old as usize].dir != NO_RECORD
        for *f in found {
            var name = kairo::sref(f->name)
            var file = f->kind == FileType::regular_file
            if f->kind != FileType::directory_file && !is_source_name(name) {
                continue
            }

            // a plain file is looked at only when it is read, on any thread
            var prior = if (was.contains(name)) => (was[name]) else => NO_RECORD
            var now   = kairo::StatKey()
            if prior != NO_RECORD {
                now = self._now[prior as usize]
            } else if file {
                now.kind = KIND_FILE
            } else {
                now = stat_of(d.path.copy() + f->name)
            }

            same = same && prior != NO_RECORD
            self._add(
                old,
                prior,
                name,
                if (f->kind == FileType::directory_file) => (now) else => no_dir(now),
                d.path,
                subs,
            )
        }

        same = same && self._tree.entries.size() - first == before.count as usize
        if self._trust(d.entry, listed, d.path) {
            self._learnt += if (same) => (0) else => 1
            self._relisted += if (same) => (1) else => 0
        }
    }

    /// Adds `name`, a name in `dir` whose StatKey is `now`, with the facts
    /// its entry `prior` in the tree before still has.
    priv fn _add(self,
                 old:        *IndexTree,
                 prior:      u32,
                 const name: llvm::StringRef,
                 const now:  kairo::StatKey,
                 const dir:  string,
                 subs:       *[PendingDir]) {
        var id   = self._tree.entries.size() as u32
        var text = string_from_ref(name)
        var role = role_of(now.kind, name)
        var e    = IndexEntry{}
        e.key     = now
        e.name_at = self._tree.names.size() as u32
        e.name_n  = name.size() as u32
        self._tree.names += text

        if role == EntryRole::Dir {
            subs->push(
                PendingDir { entry: id, old: prior, path: dir.copy() + text + "/" },
            )
        } else if role == EntryRole::Source {
            if prior != NO_RECORD && self._entry_stands(old, prior as usize, now, dir) {
                var *p = &old->entries[prior as usize]
                e.trusted = 1
                e.pin_at  = self._tree.names.size() as u32
                e.pin_n   = p->pin_n
                self._tree.names += string_from_ref(
                    Self::_text(old, p->pin_at, p->pin_n),
                )
            } else {
                self._todo.push(
                    PendingFile { entry: id, path: dir.copy() + text },
                )
            }
        } else if prior == NO_RECORD || !self._entry_stands(old, prior as usize, now, dir) {
            self._learnt += 1
        }

        self._tree.entries.push(e)
    }

    /// Does the check's file system work, on several threads when `weight`,
    /// the number of files, is worth starting them: the StatKeys of
    /// _tree into _now, or with `reading` the pins of _todo. Not on the
    /// compile's pool: its workers can be waiting for the lock this holds.
    priv fn _run(self, reading: bool, weight: usize) {
        self._next.store(0)
        var *me                                   = &self
        var threads: [unsafe *kairo::std::Thread]
        if weight >= IMPORT_INDEX_PARALLEL_MIN {
            for var i: usize = 1; i < self._threads; ++i {
                threads.push(
                    kairo::std::create<kairo::std::Thread>(
                        fn ()|me, reading| {
                            me->_work(reading)
                        },
                    ),
                )
            }
        }

        self._work(reading)
        for t in threads {
            t->join()
            kairo::std::destroy(t)
        }
    }

    /// Takes units of _run's work until none is left. Each writes only its
    /// own elements.
    priv fn _work(self, reading: bool) {
        if reading {
            for var i = self._next.fetch_add(1); i < self._todo.size(); i = self._next.fetch_add(1) {
                self._read_pin(&self._todo[i])
            }

            return
        }

        for var d = self._next.fetch_add(1); d < self._tree.dirs.size(); d = self._next.fetch_add(1) {
            var *dir                         = &self._tree.dirs[d]
            var path: llvm::SmallString<256>
            path.append(kairo::sref(self._tree.paths[d]))
            var base = path.size()
            for var i = dir->first as usize; i < (dir->first + dir->count) as usize; ++i {
                var *e = &self._tree.entries[i]
                path.truncate(base)
                path.append(Self::_text(&self._tree, e->name_at, e->name_n))
                self._now[i] = kairo::stat_key(path.data(), path.size())
            }
        }
    }

    /// Reads `f`'s pin. The StatKey is taken first, so a change made while
    /// the file is read leaves a key that is not the file's.
    priv fn _read_pin(self, f: *PendingFile) {
        var *e = &self._tree.entries[f->entry as usize]
        if e->key.ctime == 0 {
            e->key = stat_of(f->path)
        }

        if e->key.kind == KIND_FILE {
            f->pin = join_import_segments(
                read_module_pin(f->path.copy(), &f->read_ok),
            )
        }
    }

    /// Fills _pins from the tree, an unsaved buffer's pin in the place of its
    /// file's.
    priv fn _collect_pins(self) {
        var buffers = self._buffer_pins()
        self._pins.clear()
        for var d: usize = 0; d < self._tree.dirs.size(); ++d {
            var *dir = &self._tree.dirs[d]
            for var i = dir->first as usize; i < (dir->first + dir->count) as usize; ++i {
                var *e = &self._tree.entries[i]
                if e->key.kind != KIND_FILE || e->pin_n == 0 && buffers.is_empty() {
                    continue
                }

                var name = Self::_text(&self._tree, e->name_at, e->name_n)
                var pin = string_from_ref(
                    Self::_text(&self._tree, e->pin_at, e->pin_n),
                )

                for *b in buffers {
                    if b->dev == e->key.dev && b->ino == e->key.ino && is_source_name(name) {
                        pin = b->pin.copy()
                    }
                }

                if !pin.is_empty() {
                    var skip = with_slash(self._root).size()
                    self._pins.get_or_default(pin)->push(
                        self._tree.paths[d][skip..].copy() + string_from_ref(
                            name,
                        ),
                    )
                }
            }
        }

        for (_, *files) in self._pins {
            files->sort()
        }
    }

    /// The files an unsaved buffer stands for, by device and inode: an
    /// editor's spelling of a path need not be the one the index has.
    priv fn _buffer_pins(self) -> [BufferPin] {
        var out: [BufferPin]
        if self._sm == null || !self._sm->has_overlays() {
            return out
        }

        for *path in self._sm->overlay_paths() {
            var key                            = stat_of(*path)
            var data: kairo::std::ConstPtr<u8> = &null
            var size: usize                    = 0
            if key.kind == KIND_FILE && self._sm->overlay_bytes(Path(*path), &data, &size) {
                out.push(
                    BufferPin {
                        dev: key.dev,
                        ino: key.ino,
                        pin: join_import_segments(
                            read_module_pin_bytes(data, size),
                        ),
                    },
                )
            }
        }

        return out
    }

    /// Reads the stored tree. False when there is none, or it is not one a
    /// compiler of this format wrote whole; it is then listed and read
    /// afresh.
    priv fn _load(self) -> bool {
        if self._file.is_empty() {
            return false
        }

        var buf = llvm::MemoryBuffer::getFile(
            llvm::Twine(kairo::sref(self._file)),
            false,
            false,
        ) // IsText, RequiresNullTerminator

        if buf.getError().value() != 0 {
            return false
        }

        var all = buf.get()->getBuffer()
        if all.size() < HASH_BYTES + COUNT_BYTES
            || kairo::sref(objcache_hash128(all.substr(HASH_BYTES))) != all.substr(
                0,
                HASH_BYTES,
            ) {
            return false
        }

        var unsafe *at              = unsafe (all.data() as unsafe *const u8) + HASH_BYTES
        var        counts: [u64; 3]
        take_bytes(unsafe (&counts[0] as unsafe *u8), &at, COUNT_BYTES)
        var *t     = &self._tree
        var left   = (all.size() - HASH_BYTES - COUNT_BYTES) as u64
        var ebytes = sizeof(IndexEntry) as u64
        var dbytes = sizeof(IndexDir) as u64
        if counts[0] == 0
            || counts[0] > left / ebytes
            || counts[1] > (left - counts[0] * ebytes) / dbytes
            || counts[0] * ebytes + counts[1] * dbytes + counts[2] != left {
            return false
        }

        t->entries.resize(counts[0] as usize, IndexEntry{})
        t->dirs.resize(counts[1] as usize, IndexDir{})
        take_bytes(
            unsafe ((t->entries.data() as unsafe *const IndexEntry) as unsafe *u8),
            &at,
            (counts[0] * ebytes) as usize,
        )

        take_bytes(
            unsafe ((t->dirs.data() as unsafe *const IndexDir) as unsafe *u8),
            &at,
            (counts[1] * dbytes) as usize,
        )

        t->names = string::from_bytes_unchecked(
            unsafe (at as *const u8),
            counts[2] as usize,
        )

        return self._place_dirs()
    }

    /// Derives the loaded directories' paths, checking every index and
    /// offset on the way.
    priv fn _place_dirs(self) -> bool {
        var *t = &self._tree
        var n  = t->dirs.size()
        t->paths.resize(n)
        for var i: usize = 0; i < t->entries.size(); ++i {
            var *e    = &t->entries[i]
            var names = t->names.size() as u64
            if (e->name_at as u64) + (e->name_n as u64) > names
                || (e->pin_at as u64) + (e->pin_n as u64) > names {
                return false
            }
        }

        if t->entries[0].dir != NO_RECORD {
            if n == 0 || t->entries[0].dir != 0 {
                return false
            }

            t->paths[0] = with_slash(self._root)
        }

        for var d: usize = 0; d < n; ++d {
            var *dir = &t->dirs[d]
            var end  = (dir->first as u64) + (dir->count as u64)
            if t->paths[d].is_empty() || end > t->entries.size() as u64 {
                return false
            }

            for var i = dir->first as usize; i < end as usize; ++i {
                var *e = &t->entries[i]
                if e->dir == NO_RECORD {
                    continue
                }

                if (e->dir as usize) <= d || (e->dir as usize) >= n {
                    return false
                }

                t->paths[e->dir as usize] = t->paths[d].copy() + string_from_ref(
                    Self::_text(t, e->name_at, e->name_n),
                ) + "/"
            }
        }

        return true
    }

    /// Stores the tree for the next compile. A cache that cannot be written
    /// is no cache.
    priv fn _store(self) {
        if self._file.is_empty() || !Path::make_parent_dirs(self._file) {
            return
        }

        var *t               = &self._tree
        var counts: [u64; 3]
        counts[0] = t->entries.size() as u64
        counts[1] = t->dirs.size() as u64
        counts[2] = t->names.size() as u64

        var out = bytes_of(unsafe (&counts[0] as unsafe *const u8), COUNT_BYTES)
        out += bytes_of(
            unsafe ((t->entries.data() as unsafe *const IndexEntry) as unsafe *const u8),
            t->entries.size() * sizeof(IndexEntry),
        )

        out += bytes_of(
            unsafe ((t->dirs.data() as unsafe *const IndexDir) as unsafe *const u8),
            t->dirs.size() * sizeof(IndexDir),
        )

        out += t->names
        var dir = Path::parent_of(self._file)
        sweep_older(dir, INDEX_SUFFIX, CACHE_ENTRY_MAX_AGE_NS)
        sweep_leftover_temps(dir, CACHE_PARTIAL_MAX_AGE_NS)
        publish_bytes(self._file, objcache_hash128(kairo::sref(out)) + out)
    }
}

/// The stored tree: the XXH3-128 of the rest as hex digits, the three
/// counts (entries, directories, bytes of names), then the three.
eval HASH_BYTES:  usize = 32
eval COUNT_BYTES: usize = 24

fn bytes_of(p: unsafe *const u8, n: usize) -> string {
    return string_from_ref(
        llvm::StringRef(unsafe (p as unsafe *const c_char), n),
    )
}

/// Copies `n` bytes from `at` to `to` and moves `at` past them.
fn take_bytes(to: unsafe *u8, @inout at: unsafe *const u8, n: usize) {
    if n > 0 {
        __builtin_copy(to, at, n)
        at = unsafe (at + n)
    }
}

/// The directory `dir`, ready for a name to follow.
fn with_slash(const dir: string) -> string {
    return if (dir.ends_with("/")) => (dir.copy()) else => dir.copy() + "/"
}

/// `key`, or that of nothing when it is a directory's: for a name that is no
/// directory itself.
fn no_dir(const key: kairo::StatKey) -> kairo::StatKey {
    return if (key.kind == KIND_DIR) => (kairo::StatKey()) else => key
}

/// The names in `dir` an import can lead to, onto `out`, in the order
/// readdir gives them, a link as a link; false when it could not be read to
/// its end. A name that starts with a dot is no module's. `top` is the search
/// directory.
fn list_names(const dir: string, top: bool, out: *[FoundName]) -> bool {
    var ec: cxx::std::error_code
    var it = llvm::sys::fs::directory_iterator(
        llvm::Twine(kairo::sref(dir)),
        &ec,
        true,
    )

    var end = llvm::sys::fs::directory_iterator()
    while ec.value() == 0 && it != end {
        var name = llvm::sys::path::filename(llvm::StringRef(it->path()))
        if name == kairo::sref(".git") && !top && !searches_nested_checkouts() {
            out->clear()
            return true
        }

        if !name.starts_with(kairo::sref(".")) {
            var path           = llvm::StringRef(it->path())
            var kind: FileType = kairo::dir_entry_type(*it)
            if kind == FileType::type_unknown {
                kind = llvm::sys::fs::get_file_type(llvm::Twine(path), false)
            }

            if kind == FileType::directory_file && kairo::is_dir_link(path.data(), path.size()) {
                kind = FileType::symlink_file
            }

            out->push(FoundName { name: string_from_ref(name), kind: kind })
        }

        it.increment(&ec)
    }

    return ec.value() == 0
}

/// ImportIndex::slack_ns for Test: longer than any tick of a file system
/// clock, short enough to wait for.
eval TEST_SLACK_NS: u64 = 20000000

/// Random edits below one directory, for Test: the same ones on every run.
class IndexTest {
    pub var root:  string
    pub var cache: string
    pub var state: u64    = 88172645463325252

    fn pick(self, n: u64) -> u64 {
        self.state ^= self.state << 13
        self.state ^= self.state >> 7
        self.state ^= self.state << 17
        return self.state % n
    }

    /// A directory up to three levels down; it need not exist.
    fn some_dir(self) -> string {
        var out = self.root.copy()
        for var i = self.pick(4); i > 0; --i {
            out += f"/{(if (self.pick(5) == 0) => ("l") else => "d")}{self.pick(4)}"
        }

        return out
    }

    fn some_file(self) -> string {
        var dir = self.some_dir()
        return if (self.pick(6) == 0) => (dir + f"/l{self.pick(3)}.k")
               else => dir + f"/f{self.pick(9)}.k"
    }

    /// One of nine pins, or from 9 up none; all of one size.
    fn pin_line(self, n: u64) -> string {
        return if (n < 9) => (f"module m{n % 3}::p{n / 3}\n") else => "// module nnn\n"
    }

    /// A source; now and then its pin lies past what a read of the file's
    /// head sees.
    fn some_text(self) -> string {
        var pin  = self.pin_line(self.pick(12))
        var text = pin.copy()
        if self.pick(10) == 0 {
            var pad = "// "
            while pad.size() < 4090 + (self.pick(12) as usize) {
                pad += "x"
            }

            text = pad + "\n" + pin
        }

        return text
    }

    fn edit(self) {
        var p = self.some_file()
        match self.pick(10) {
            case 0, 1 {
                Path::make_parent_dirs(p)
                Path::write_file(p, self.some_text())
            } case 2 {
                Path::remove_file(p)
            } case 3 {
                // one size, and the modification time it had before
                var mtime: u64 = 0
                var size:  u64 = 0
                p = f"{self.root}/n{self.pick(IMPORT_INDEX_PARALLEL_MIN as u64)}.k"
                if file_stat(p, &mtime, &size) {
                    Path::write_file(p, self.pin_line(self.pick(12)))
                    llvm::sys::fs::setLastAccessAndModificationTime(
                        llvm::Twine(kairo::sref(p)),
                        llvm::sys::toTimePoint(
                            (mtime / NS_PER_SEC) as cxx::std::time_t,
                            (mtime % NS_PER_SEC) as u32,
                        ),
                    )
                }
            } case 4 {
                rename_path(p, self.some_file())
            } case 5 {
                rename_path(self.some_dir(), self.some_dir())
            } case 6 {
                // to a directory, a file, itself, one above it or nothing
                var link = self.some_dir() + f"/l{self.pick(4)}"
                if self.pick(3) == 0 {
                    link += ".k"
                }

                Path::remove_file(link)
                llvm::sys::fs::create_link(
                    llvm::Twine(
                        kairo::sref(
                            if (self.pick(2) == 0) => (self.some_dir()) else => self.some_file(),
                        ),
                    ),
                    llvm::Twine(kairo::sref(link)),
                )
            } case 7 {
                var at = if (self.pick(2) == 0) => (p) else => self.some_dir()
                if at != self.root {
                    llvm::sys::fs::setPermissions(
                        llvm::Twine(kairo::sref(at)),
                        if (self.pick(2) == 0) => (llvm::sys::fs::no_perms)
                        else => llvm::sys::fs::owner_all,
                    )
                }
            } case 8 {
                // makes a directory a checkout, or no longer one
                var git = self.some_dir() + "/.git"
                if !Path::exists_at(git) {
                    Path::write_file(git, "")
                } else if git != self.root.copy() + "/.git" {
                    Path::remove_file(git)
                }
            } default {
                self.damage()
            }
        }
    }

    /// Cuts, overwrites or deletes the stored index.
    fn damage(self) {
        var names: [FoundName]
        list_names(self.cache.copy() + "/imports", true, &names)
        for *f in names {
            var p     = self.cache.copy() + "/imports/" + f->name
            var bytes = ""
            var buf = llvm::MemoryBuffer::getFile(
                llvm::Twine(kairo::sref(p)),
                false,
                false,
            ) // IsText, RequiresNullTerminator

            if buf.getError().value() != 0 {
                continue
            }

            var all = buf.get()->getBuffer()
            var cut = self.pick(all.size() as u64 + 1) as usize
            match self.pick(3) {
                case 0 {
                    Path::remove_file(p)
                } case 1 {
                    Path::write_file(p, string_from_ref(all.substr(0, cut)))
                } default {
                    Path::write_file(
                        p,
                        string_from_ref(all.substr(0, cut)) + "?" + string_from_ref(
                            all.substr(cut).drop_front(
                                if (cut < all.size()) => (1) else => 0,
                            ),
                        ),
                    )
                }
            }
        }
    }

    /// Gives back the permissions edit() took, which would keep the tree from
    /// being removed.
    fn unlock(self, const dir: string) {
        llvm::sys::fs::setPermissions(
            llvm::Twine(kairo::sref(dir)),
            llvm::sys::fs::owner_all,
        )

        var names: [FoundName]
        list_names(dir.copy() + "/", true, &names)
        for *f in names {
            if f->kind == FileType::directory_file {
                self.unlock(dir.copy() + "/" + f->name)
            }
        }
    }

    /// Every answer of `index`, as text.
    fn answers(self, index: *ImportIndex) -> string {
        var out = ""
        for var m: usize = 0; m < 3; ++m {
            for var p: usize = 0; p < 3; ++p {
                var path = f"m{m}::p{p}"
                out += path
                for *f in index->files_pinning(path) {
                    out += " " + *f
                }

                out += "\n"
            }
        }

        return out
    }
}

/// What is searched, what is written and what is swept, in the new directory
/// `dir`.
fn test_rules(const dir: string) -> i32 {
    var errors = 0
    var root   = dir.copy() + "/in"
    var cache  = dir.copy() + "/cache"
    var pin    = "module m0::p0\n"
    for const *f in ["/in/real/a.k", "/in/co/b.k", "/in/co/.git", "/out/c.k", "/cache/imports/other.txt"] {
        Path::make_parent_dirs(dir.copy() + *f)
        Path::write_file(dir.copy() + *f, pin)
    }

    // links to a directory in the tree, to one outside it and to the tree
    for const *l in ["real", "../out", "."] {
        llvm::sys::fs::create_link(
            llvm::Twine(kairo::sref(*l)),
            llvm::Twine(kairo::sref(f"{root}/l{l->size()}")),
        )
    }

    // entries older than the sweep's limit: an index, and what is not one
    var old = cache.copy() + "/imports/old.idx"
    Path::write_file(old, pin)
    Path::make_dirs(cache.copy() + "/imports/dir.idx")
    for const *n in ["old.idx", "dir.idx", "other.txt"] {
        llvm::sys::fs::setLastAccessAndModificationTime(
            llvm::Twine(kairo::sref(f"{cache}/imports/{*n}")),
            llvm::sys::toTimePoint(1000 as cxx::std::time_t, 0),
        )
    }

    cxx::std::this_thread::sleep_for(cxx::std::chrono::milliseconds(25))
    root = Path::real_path_of(root)
    var one = ImportIndex(root, cache, 1)
    one.slack_ns = TEST_SLACK_NS
    var got  = one.files_pinning("m0::p0")
    var want = if (searches_nested_checkouts()) => (2 as usize) else => 1
    if got.size() != want || got[want - 1] != "real/a.k" {
        io::println(f"FAIL: {got.size()} files are found, not {want}")
        errors += 1
    }

    if !one.lists(root.copy() + "/real")
        || one.lists(root.copy() + "/co") != searches_nested_checkouts() {
        io::println("FAIL: lists() does not say which directories are searched")
        errors += 1
    }

    var left_out? = one.in_checkout("m0::p0")
    if (left_out == null) != searches_nested_checkouts()
        || left_out != null && left_out.path != root.copy() + "/co/b.k"
        || one.in_checkout("m0::p1") != null {
        io::println(
            "FAIL: in_checkout() does not name the file in the checkout",
        )

        errors += 1
    }

    if Path::exists_at(old)
        || !Path::exists_at(cache.copy() + "/imports/dir.idx")
        || !Path::exists_at(cache.copy() + "/imports/other.txt") {
        io::println("FAIL: the sweep removes the old indexes and nothing else")
        errors += 1
    }

    // An output file beside the sources is no reason to write the index again.
    var kept   = one._file.copy()
    var before = stat_of(kept)
    Path::write_file(root.copy() + "/a.out", pin)
    cxx::std::this_thread::sleep_for(cxx::std::chrono::milliseconds(25))
    var two = ImportIndex(root, cache, 1)
    two.slack_ns = TEST_SLACK_NS
    if two.files_pinning("m0::p0").size() != want
        || two.files_read != 0
        || before.kind != KIND_FILE
        || !same_key(before, stat_of(kept)) {
        io::println("FAIL: an output file has the index written again")
        errors += 1
    }

    return errors
}

/// The answers with a stored index, with one kept in memory and with none,
/// after each of a run of random edits; then several writers at once.
pub fn Test() -> i32 {
    var errors = 0
    var dir    = Path::make_temp_dir("kairo-import-index")
    if dir.is_empty() {
        io::println("FAIL: no temp dir")
        return 1
    }

    var t = IndexTest{}
    t.root  = Path::real_path_of(dir.copy()) + "/tree"
    t.cache = dir.copy() + "/cache"
    Path::make_dirs(t.root)
    for var i: usize = 0; i < IMPORT_INDEX_PARALLEL_MIN; ++i {
        Path::write_file(f"{t.root}/n{i}.k", t.pin_line(i as u64 % 90))
    }

    var held = ImportIndex(t.root, "", 1)
    held.slack_ns = TEST_SLACK_NS
    var known: usize = 0
    for var step: usize = 0; step < 200 && errors == 0; ++step {
        for var i = t.pick(4); i > 0; --i {
            t.edit()
        }

        // half the checks come too soon after the edits for facts to be kept
        if step % 2 == 0 {
            cxx::std::this_thread::sleep_for(cxx::std::chrono::milliseconds(25))
        }

        var none = ImportIndex(t.root, "", 1)
        var want = t.answers(&none)
        for var again = 0; again < 2; ++again {
            var warm = ImportIndex(t.root, t.cache, 4)
            warm.slack_ns = TEST_SLACK_NS
            if t.answers(&warm) != want {
                io::println(
                    f"FAIL: step {step}: the stored index answers differently",
                )

                errors += 1
            }

            known += if (warm.files_read < 100) => (1) else => 0
        }

        held.forget()
        if t.answers(&held) != want {
            io::println(
                f"FAIL: step {step}: the index in memory answers differently",
            )

            errors += 1
        }
    }

    // Damage and too recent edits read everything again; nothing else does.
    if known < 200 {
        io::println(f"FAIL: only {known} of 400 checks used the stored index")
        errors += 1
    }

    // A pin at the end of the head read_module_pin reads first, cut anywhere.
    var pad = "// "
    while pad.size() < 4075 {
        pad += "x"
    }

    for var i: usize = 0; i < 30; ++i {
        pad += "x"
        var text = pad.copy() + "\nmodule m0::p0 // c\n"
        var file = dir.copy() + "/head.k"
        Path::write_file(file, text)
        if join_import_segments(read_module_pin(file.copy())) != "m0::p0" {
            io::println(
                f"FAIL: a pin after {pad.size()} bytes is not read whole",
            )

            errors += 1
        }
    }

    // A file changed too short a time before a check is read by the next too.
    Path::write_file(f"{t.root}/n0.k", t.pin_line(0))
    for var again = 0; again < 2; ++again {
        var soon = ImportIndex(t.root, t.cache, 1)
        t.answers(&soon)
        if soon.files_read == 0 {
            io::println(
                "FAIL: a file changed just before the check is not read again",
            )

            errors += 1
        }
    }

    // Several writers of one index, with files changing under none of them.
    var none                                  = ImportIndex(t.root, "", 1)
    var want                                  = t.answers(&none)
    var bad:     kairo::std::Atomic<usize>    = kairo::std::Atomic<usize>(0)
    var *tree                                 = &t
    var *wrong                                = &bad
    var *right                                = &want
    var writers: [unsafe *kairo::std::Thread]
    for var w: usize = 0; w < 6; ++w {
        writers.push(
            kairo::std::create<kairo::std::Thread>(
                fn ()|tree, wrong, right| {
                    for var i: usize = 0; i < 20; ++i {
                        var one = ImportIndex(tree->root, tree->cache, 1)
                        // unequal slacks, so that some write and some do not
                        one.slack_ns = ((i as u64) % 3) * TEST_SLACK_NS
                        if tree->answers(&one) != *right {
                            wrong->fetch_add(1)
                        }
                    }
                },
            ),
        )
    }

    for w in writers {
        w->join()
        kairo::std::destroy(w)
    }

    if bad.load() != 0 {
        io::println(f"FAIL: {bad.load()} answers differ with several writers")
        errors += 1
    }

    errors += test_rules(dir.copy() + "/rules")
    t.unlock(dir)
    Path::remove_tree(dir)
    return errors
}
