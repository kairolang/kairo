/// --- The Kairo Project ---------------------------- Lib/sys/watch.k --- ///
///
///   sys::watch: changes to files and directories, as events. A `Watcher`
///   is attached to one `sys::poll::Poller`; each completion the poller
///   returns with the watcher's key goes to `Watcher::take`, which fills a
///   `Batch` with the events it carries. A watch covers one name (`Entry`),
///   a directory's entries (`Children`) or a directory and everything below
///   it (`Tree`).
///
///   Events are hints, with four promises a program can build on:
///     - nothing covered is lost silently: every change is followed by an
///       event naming the entry, a `Created`, `Removed` or `Renamed` of a
///       directory above it, a `Rescan` at or above it, or `Stopped`;
///     - the last event about an entry is made after its last change;
///     - lost events are announced (`Rescan`), and so is the end of a watch
///       (`Stopped`, its last event);
///     - a directory that appears in a `Tree` is covered whole before its
///       `Created` is delivered, so walking it then misses nothing.
///   Changes to one entry between two takes may come as one event, an event
///   may repeat, and it may name an entry that is gone by the time it is
///   read: ask sys::fs for the state. A rename inside one watch is one
///   `Renamed`, or `Removed` then `Created` when its two halves cannot be
///   matched; a half waits at most `PAIR_WINDOW` for its partner. A
///   symbolic link is an entry and is never followed.
///
///   Per target:
///     Linux      inotify, a watch per directory
///     FreeBSD    inotify from FreeBSD 15, as on Linux; kqueue before 15
///                (the watcher asks the kernel when it opens)
///     macOS      FSEvents for `Children` and `Tree`, kqueue for `Entry`
///     NetBSD     kqueue, a descriptor per entry, and a listing of a
///                directory each time it changes
///     Windows    ReadDirectoryChangesExW on the completion port, or
///                ReadDirectoryChangesW where the Ex call is missing
///     UEFI, legacy BIOS   a stand-in: sys::fs's changing calls (and
///                writes, set_len and set_times through any handle) tell
///                the open watchers, exactly and at once. A program that
///                imports sys::watch tracks the path of every handle
///                sys::fs opens, from its start; one that does not pays
///                one load and one branch per call and links none of it.
///                A handle to a removed or replaced file names nothing.
///   Where targets differ:
///     - Windows reports a content change when the data reaches the disk,
///       FSEvents after up to 10 ms; Linux and kqueue at once.
///     - `entry` is null where the OS does not say what the name is.
///     - inotify sees no change made on another machine to a network file
///       system, and no write through a memory mapping; /proc and /sys
///       report nothing. A change made through a hard link outside the
///       watch is not seen on Linux or kqueue.
///     - A file system mounted inside a watch after `add` is not covered on
///       Linux and kqueue.
///     - kqueue (NetBSD, FreeBSD before 15) holds each anchor open while
///       its watch lives, so the watch follows it when a directory above it
///       is renamed; the file system it is on cannot be unmounted until the
///       watch ends. macOS follows it too, and does not keep the volume from
///       unmounting. inotify holds no descriptor, so an unmount is never
///       blocked: after a directory above the anchor is renamed, events
///       from directories already covered go on, and the first new directory
///       the old path cannot reach ends the watch with `Stopped(NotFound)`.
///     - kqueue sees the content of a file only when it can open it.
///     - A directory inside a `Tree` that the process may not read stays
///       uncovered, and its parent gets one `Rescan`.
///     - UEFI and a legacy BIOS see only the changes this program makes
///       through sys::fs: another image, a driver or a swapped medium
///       changes the volume unseen.
///
///   Written by hand: the event translation and every backend. The
///   descriptor-based add follows systemd's inotify_add_watch_fd; the
///   FSEvents and kqueue split follows libuv's (MIT license).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*
import module::fs
import module::fs::FileType
import module::handle::RawHandle
import module::os_str::*
import module::poll
import module::poll::Completion
import module::poll::Poller
import module::time

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import builtin::ctypes::c_char
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}

eval if defined!(__APPLE__) {
    import os::darwin::event as kq_event
    import os::darwin::fcntl as darwin_fcntl
    import os::darwin::fsevents as fse
    import os::darwin::libc as kq_libc
    import os::darwin::shim as fse_flags
    import os::posix::misc as posix_misc
} else if defined!(__FreeBSD__) {
    import os::freebsd::event as kq_event
    import os::freebsd::fcntl as ino_fcntl
    import os::freebsd::libc as kq_libc
    import os::freebsd::misc as ino_k
    import os::freebsd::types as ino_types
    import os::posix::misc as posix_misc
} else if defined!(__NetBSD__) {
    import os::netbsd::event as kq_event
    import os::netbsd::libc as kq_libc
    import os::posix::misc as posix_misc
}

eval if defined!(_WIN32) && !defined!(__UEFI__) {
    import builtin::ctypes::c_wchar
    import module::handle::Handle
    import os::windows::misc as win_misc
    import os::windows::shim as win_shim
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winerror_error as winerror
    import os::windows::winnt_misc as winnt
    import module::pipe
}

eval if backend!(uefi, legacy16, legacy) {
    import module::handle
    import module::standin::pipe as standin_pipe
    import module::sync
}

eval if defined!(__linux__) {
    import os::linux::fcntl as ino_fcntl
    import os::linux::misc as linux_misc
    import os::linux::shim as ino_k
    import os::linux::sys as linux_sys
    import os::linux::types as ino_types
    import os::linux::types as linux_types
    import os::posix::misc as posix_misc
}

// --- the API ----------------------------------------------------------------

/// What one watch covers: `Entry` the one name it is given, in its parent
/// directory, which need not exist yet; `Children` a directory and its
/// direct entries; `Tree` a directory and everything below it.
pub enum Scope derives u8 { Entry, Children, Tree }

/// What a watch reports beside names, which it always reports (create,
/// remove, rename).
pub struct What {
    /// `Modified`: the content or size changed.
    pub var content: bool = true
    /// `Metadata`: the mode, owner, times, attributes or link count changed.
    pub var metadata: bool = false
}

/// What a watcher may hold.
pub struct Limits {
    /// The size of each buffer the OS fills, 4096 to 65536 bytes.
    pub var buffer_bytes: usize = 65536
    /// The directories (Linux) or entries (kqueue) a watcher tracks at most;
    /// 0 is the OS's own limit. Reached by `add`, the add raises
    /// `IoError { ResourceLimit }`; reached later, the watch that needed
    /// more ends with `Stopped`.
    pub var max_nodes: usize = 0
}

/// One watch of a watcher. A watcher never gives out the same id twice.
pub struct WatchId {
    /// The id's number.
    pub var value: u32
}

/// One event. A path is relative to the watch's root (for `Entry`, the
/// empty path is the entry itself) and is a view into the `Batch`, valid
/// until the batch is filled again.
///
/// Events are hints, with four promises a program can build on:
/// - nothing covered is lost silently: every change is followed by an event
///   naming the entry, a `Created`, `Removed` or `Renamed` of a directory
///   above it, a `Rescan` at or above it, or `Stopped`;
/// - the last event about an entry is made after its last change;
/// - lost events are announced (`Rescan`), and so is the end of a watch
///   (`Stopped`, its last event);
/// - a directory that appears in a `Tree` is covered whole before its
///   `Created` is delivered, so walking it then misses nothing.
///
/// Changes to one entry between two takes may come as one event, an event
/// may repeat, and it may name an entry that is gone by the time it is read:
/// ask sys::fs for the state. A rename inside one watch is one `Renamed`, or
/// `Removed` then `Created` when its two halves cannot be matched; a half
/// waits at most `PAIR_WINDOW` for its partner. A symbolic link is an entry
/// and is never followed.
pub enum Event {
    /// The entry appeared. A directory in a `Tree` is covered whole, with
    /// everything in it, before this is delivered.
    Created { watch: WatchId, path: OsStr, entry: FileType? },
    /// The entry went away.
    Removed { watch: WatchId, path: OsStr, entry: FileType? },
    /// The entry's content or size changed, or may have.
    Modified { watch: WatchId, path: OsStr },
    /// Something else about the entry changed.
    Metadata { watch: WatchId, path: OsStr },
    /// The entry moved inside the watch, `from` to `to`; nothing is
    /// reported for what is under a renamed directory.
    Renamed { watch: WatchId, from: OsStr, to: OsStr, entry: FileType? },
    /// Events at or under `path` were lost: list it and compare. The watch
    /// covers it again by the time this is delivered.
    Rescan { watch: WatchId, path: OsStr },
    /// The watch ended: its anchor went away, or it could no longer cover
    /// its scope. `error` is what the failing call would have raised. The
    /// last event of the watch; its id is dead.
    Stopped { watch: WatchId, error: IoError },
}

/// How long one half of a rename waits for the other, in nanoseconds.
pub eval PAIR_WINDOW: u64 = 10000000

// held rename halves at most; the oldest is delivered alone to make room
priv eval PAIR_SLOTS: usize = 8
// directories and entries one take lists at most; the rest is left for the next
priv eval WALK_DIRS:    usize = 64
priv eval WALK_ENTRIES: usize = 4096

// "no node"
priv eval NONE: u32 = 0xFFFFFFFF

// an event's kind in a Batch
priv eval K_CREATED:  u8 = 0
priv eval K_REMOVED:  u8 = 1
priv eval K_MODIFIED: u8 = 2
priv eval K_METADATA: u8 = 3
priv eval K_RENAMED:  u8 = 4
priv eval K_RESCAN:   u8 = 5
priv eval K_STOPPED:  u8 = 6

// one event: its kind, the entry's type plus one (0: null), and where its
// paths sit in the batch's text; a Stopped keeps its error in `b_at`, `b_len`
prot struct Rec {
    pub var kind:  u8  = 0
    pub var entry: u8  = 0
    pub var watch: u32 = 0
    pub var a_at:  u32 = 0
    pub var a_len: u32 = 0
    pub var b_at:  u32 = 0
    pub var b_len: u32 = 0
}

/// The events of one `take`. Keeps its storage between takes, so a quiet
/// watcher allocates nothing. Moves, never copies.
pub class Batch {
    priv var _recs: [Rec]
    priv var _text: [u8]

    /// An empty batch.
    pub fn Batch(self) { }

    /// Takes the events and their storage from `other`.
    @move
    pub fn Batch(self, other: Self) {
        self._recs = other._recs
        self._text = other._text
    }

    /// The number of events.
    pub fn count(const self) -> usize {
        return self._recs.size()
    }

    /// Event `i`, its paths viewing this batch.
    pub fn op [] (const self, i: usize) -> Event {
        const r             = self._recs[i]
        const id            = WatchId { value: r.watch }
        const a             = self.view(r.a_at, r.a_len)
        var   ty: FileType? = null
        if r.entry != 0 {
            ty = (r.entry - 1) as FileType
        }

        return match r.kind {
            case K_CREATED  => Event::Created { watch: id, path: a, entry: ty }
            case K_REMOVED  => Event::Removed { watch: id, path: a, entry: ty }
            case K_MODIFIED => Event::Modified { watch: id, path: a }
            case K_METADATA => Event::Metadata { watch: id, path: a }
            case K_RENAMED  => Event::Renamed {
                watch: id,
                from:  a,
                to:    self.view(r.b_at, r.b_len),
                entry: ty,
            }
            case K_RESCAN   => Event::Rescan { watch: id, path: a }
            default         => Event::Stopped {
                watch: id,
                error: IoError { kind: r.b_at as u8 as ErrorKind, code: r.b_len as i32 },
            }
        }
    }

    /// Each event in turn.
    pub fn op in (const self) -> yield Event {
        for var i: usize = 0; i < self._recs.size(); ++i {
            yield self[i]
        }
    }

    priv fn view(const self, at: u32, len: u32) -> OsStr {
        const t: [const u8;] = self._text
        return OsStr::from_bytes(t[(at as usize)..((at + len) as usize)])
    }

    prot fn clear(self) {
        self._recs.clear()
        self._text.clear()
    }

    // where the next path's text starts
    prot fn mark(const self) -> u32 {
        return self._text.size() as u32
    }

    prot fn text_size(const self) -> usize {
        return self._text.size()
    }

    // the text from `at` to the end
    prot fn text_view(const self, at: u32) -> [const u8;] {
        const t: [const u8;] = self._text
        return t[(at as usize)..t.size()]
    }

    prot fn truncate_text(self, at: u32) {
        self._text.truncate(at as usize)
    }

    prot fn put(self, b: [const u8;]) {
        for var i: usize = 0; i < b.size(); ++i {
            self._text.push(b[i])
        }
    }

    prot fn put_byte(self, c: u8) {
        self._text.push(c)
    }

    // UTF-16 with no terminator, as WTF-8
    prot fn put_wide(self, s: [const u16;]) {
        push_wtf8(&self._text, s)
    }

    // An event whose paths are the text from `a` to `b` and from `b` to the
    // end (the second only for a rename).
    prot fn push(self, kind: u8, watch: u32, entry: FileType?, a: u32, b: u32) {
        var r = Rec { kind: kind, watch: watch, a_at: a, a_len: b - a }
        if entry != null {
            r.entry = (entry as u8) + 1
        }

        if kind == K_RENAMED {
            r.b_at  = b
            r.b_len = self.mark() - b
        } else {
            r.a_len = self.mark() - a
        }

        self._recs.push(r)
    }

    // Drops every event of watch `watch`; their text stays until the next clear.
    prot fn purge(self, watch: u32) {
        var k: usize = 0
        for var i: usize = 0; i < self._recs.size(); ++i {
            if self._recs[i].watch != watch {
                self._recs[k] = self._recs[i]
                k += 1
            }
        }

        self._recs.truncate(k)
    }

    prot fn push_stopped(self, watch: u32, e: IoError) {
        self._recs.push(
            Rec { kind: K_STOPPED, watch: watch, b_at: e.kind as u8, b_len: e.code as u32 },
        )
    }

    // Appends every event of `other`.
    prot fn take_from(self, @inout other: Batch) {
        const base = self.mark()
        for var i: usize = 0; i < other._recs.size(); ++i {
            var r = other._recs[i]
            if r.kind != K_STOPPED {
                r.a_at = r.a_at + base
                r.b_at = r.b_at + base
            }

            self._recs.push(r)
        }

        self.put(other._text)
        other.clear()
    }
}

// --- portable cores: plain functions of their inputs, tested on Linux --------

// A hash table from u64 keys to u32 values, open addressing with linear
// probing and backward-shift removal; one key may hold several values. At
// most half full.
prot struct Slot {
    pub var key:  u64  = 0
    pub var val:  u32  = 0
    pub var used: bool = false
}

prot class Table {
    priv var _s: [Slot]
    priv var _n: usize  = 0

    pub fn Table(self) { }

    @copy fn Table(self, const other: Self) = delete
    @move fn Table(self, other: Self) = delete

    priv fn home(const self, key: u64) -> usize {
        return ((key * 0x9E3779B97F4A7C15) >> 32) as usize & (self._s.size() - 1)
    }

    pub fn size(const self) -> usize {
        return self._n
    }

    // The position of the first entry under `key`, or null.
    pub fn first(const self, key: u64) -> usize? {
        if self._n == 0 {
            return null
        }

        return self.scan(key, self.home(key))
    }

    // The position of the next entry under `key` after position `at`.
    pub fn next(const self, key: u64, at: usize) -> usize? {
        return self.scan(key, (at + 1) & (self._s.size() - 1))
    }

    priv fn scan(const self, key: u64, from: usize) -> usize? {
        const mask = self._s.size() - 1
        var   i    = from
        while self._s[i].used {
            if self._s[i].key == key {
                return i
            }

            i = (i + 1) & mask
        }

        return null
    }

    pub fn val(const self, at: usize) -> u32 {
        return self._s[at].val
    }

    pub fn set_val(self, at: usize, v: u32) {
        self._s[at].val = v
    }

    // The first value under `key`, or null.
    pub fn get(const self, key: u64) -> u32? {
        const at? = self.first(key)
        if at == null {
            return null
        }

        return self._s[at].val
    }

    pub fn insert(self, key: u64, v: u32) {
        if 2 * (self._n + 1) > self._s.size() {
            self.grow()
        }

        const mask = self._s.size() - 1
        var   i    = self.home(key)
        while self._s[i].used {
            i = (i + 1) & mask
        }

        self._s[i] = Slot { key: key, val: v, used: true }
        self._n += 1
    }

    // Removes the entry `key` -> `v`; false when there is none.
    pub fn remove(self, key: u64, v: u32) -> bool {
        var at? = self.first(key)
        while at != null {
            if self._s[at].val == v {
                self.remove_at(at)
                return true
            }

            at = self.next(key, at)
        }

        return false
    }

    pub fn remove_at(self, at: usize) {
        const mask = self._s.size() - 1
        var   i    = at
        var   j    = at
        self._s[i].used = false
        self._n -= 1
        loop {
            j = (j + 1) & mask
            if !self._s[j].used {
                return
            }

            // an entry stays when its home lies cyclically in (i, j]
            const h     = self.home(self._s[j].key)
            const stays = if i <= j => (h > i && h <= j) else => (h > i || h <= j)
            if !stays {
                self._s[i]      = self._s[j]
                self._s[j].used = false
                i               = j
            }
        }
    }

    pub fn clear(self) {
        self._s.clear()
        self._n = 0
    }

    priv fn grow(self) {
        var cap = self._s.size() * 2
        if cap < 16 {
            cap = 16
        }

        var old: [Slot] = self._s
        self._s = []
        self._s.reserve(cap)
        for var i: usize = 0; i < cap; ++i {
            self._s.push(Slot())
        }

        self._n = 0
        for var i: usize = 0; i < old.size(); ++i {
            if old[i].used {
                self.insert(old[i].key, old[i].val)
            }
        }
    }
}

// FNV-1a of a name: the child index's half of a key
prot fn name_hash(b: [const u8;]) -> u32 {
    var h: u32 = 0x811C9DC5
    for var i: usize = 0; i < b.size(); ++i {
        h = (h ^ b[i]) * 0x01000193
    }

    return h
}

prot fn same_bytes(a: [const u8;], b: [const u8;]) -> bool {
    if a.size() != b.size() {
        return false
    }

    for var i: usize = 0; i < a.size(); ++i {
        if a[i] != b[i] {
            return false
        }
    }

    return true
}

// One held half of a rename: the key it pairs by (an inotify cookie, a file
// id), two words of the backend's, its name, and when it must be delivered
// alone.
prot struct Half {
    pub var used:     bool = false
    pub var key:      u64  = 0
    pub var a:        u32  = 0
    pub var b:        u32  = 0
    pub var deadline: u64  = 0
    pub var seq:      u64  = 0
    pub var name:     [u8]
}

// The held halves. A ninth evicts the oldest, which the caller delivers
// alone first.
prot class Pairs {
    priv var _h:   [Half]
    priv var _seq: u64    = 0

    pub fn Pairs(self) {
        for var i: usize = 0; i < PAIR_SLOTS; ++i {
            self._h.push(Half())
        }
    }

    @copy fn Pairs(self, const other: Self) = delete
    @move fn Pairs(self, other: Self) = delete

    // A free slot, or null when all are held.
    pub fn free(const self) -> usize? {
        for var i: usize = 0; i < PAIR_SLOTS; ++i {
            if !self._h[i].used {
                return i
            }
        }

        return null
    }

    // The slot held longest; only when one is held.
    pub fn oldest(const self) -> usize? {
        var best: usize? = null
        for var i: usize = 0; i < PAIR_SLOTS; ++i {
            if self._h[i].used && (best == null || self._h[i].seq < self._h[best].seq) {
                best = i
            }
        }

        return best
    }

    // Holds a half in slot `i`, which must be free.
    pub fn hold(self, i: usize, key: u64, a: u32, b: u32, name: [const u8;], deadline: u64) {
        self._seq += 1
        self._h[i].used     = true
        self._h[i].key      = key
        self._h[i].a        = a
        self._h[i].b        = b
        self._h[i].deadline = deadline
        self._h[i].seq      = self._seq
        self._h[i].name.clear()
        for var k: usize = 0; k < name.size(); ++k {
            self._h[i].name.push(name[k])
        }
    }

    pub fn find(const self, key: u64) -> usize? {
        for var i: usize = 0; i < PAIR_SLOTS; ++i {
            if self._h[i].used && self._h[i].key == key {
                return i
            }
        }

        return null
    }

    // The held slot whose deadline passed first at `now`, or null.
    pub fn expired(const self, now: u64) -> usize? {
        const i? = self.oldest()
        if i != null && self._h[i].deadline <= now {
            return i
        }

        return null
    }

    // The earliest deadline, or null when nothing is held.
    pub fn earliest(const self) -> u64? {
        const i? = self.oldest()
        if i == null {
            return null
        }

        return self._h[i].deadline
    }

    pub fn used(const self, i: usize) -> bool {
        return self._h[i].used
    }

    pub fn a(const self, i: usize) -> u32 {
        return self._h[i].a
    }

    pub fn b(const self, i: usize) -> u32 {
        return self._h[i].b
    }

    pub fn key(const self, i: usize) -> u64 {
        return self._h[i].key
    }

    pub fn name(const self, i: usize) -> [const u8;] {
        return self._h[i].name
    }

    pub fn release(self, i: usize) {
        self._h[i].used = false
    }

    pub fn clear(self) {
        for var i: usize = 0; i < PAIR_SLOTS; ++i {
            self._h[i].used = false
        }
    }
}

// The directories a cover-before-deliver walk has yet to list, oldest
// first, and the share of them one take lists (the Linux and kqueue
// backends alike). A node queued twice, or no longer waiting, is skipped by
// the backend and does not count.
prot class Walk {
    pub var queue:  [u32]
    pub var at:     usize = 0
    pub var dirs:   usize = 0 // listed in this share
    pub var ents:   usize = 0
    pub var walked: usize = 0 // the directories the last share listed

    pub fn Walk(self) { }

    @copy fn Walk(self, const other: Self) = delete
    @move fn Walk(self, other: Self) = delete

    pub fn push(self, n: u32) {
        self.queue.push(n)
    }

    pub fn waiting(const self) -> bool {
        return self.at < self.queue.size()
    }

    pub fn clear(self) {
        self.queue.clear()
        self.at = 0
    }

    // Starts a share.
    pub fn start(self) {
        self.dirs = 0
        self.ents = 0
    }

    // The next queued node while the share has room for `dirs` directories
    // and `ents` entries, else NONE.
    pub fn next(self, dirs: usize, ents: usize) -> u32 {
        if self.at >= self.queue.size() || self.dirs >= dirs || self.ents >= ents {
            return NONE
        }

        self.at += 1
        return self.queue[self.at - 1]
    }

    // One directory of the share was listed, with `listed` entries.
    pub fn listed(self, listed: usize) {
        self.dirs += 1
        self.ents += listed
    }

    // Ends the share; an emptied queue gives its memory back to reuse.
    pub fn end(self) {
        self.walked = self.dirs
        if self.at >= self.queue.size() {
            self.clear()
        }
    }
}

// One name of a directory listing, for the kqueue backend's comparison:
// its name, device and inode, and type.
prot struct Ent {
    pub var name: [u8]
    pub var dev:  u64  = 0
    pub var ino:  u64  = 0
    pub var ty:   u8   = 0    // FileType + 1, 0 unknown
    pub var node: u32  = NONE // the old listing: the entry's node
}

// What changed between two listings of one directory.
prot eval D_ADDED:   u8 = 0
prot eval D_REMOVED: u8 = 1
prot eval D_RENAMED: u8 = 2 // `old` and `new` name one inode
prot eval D_CHANGED: u8 = 3 // one name, another inode (replaced)
prot eval D_DROPPED: u8 = 4 // a name a rename in the same listing replaced: no event

prot struct Diff {
    pub var kind: u8    = 0
    pub var old:  usize = 0 // index in the old listing
    pub var cur:  usize = 0 // index in the new listing
}

priv fn ent_less(a: [const u8;], b: [const u8;]) -> bool {
    const n = if a.size() < b.size() => a.size() else => b.size()
    for var i: usize = 0; i < n; ++i {
        if a[i] != b[i] {
            return a[i] < b[i]
        }
    }

    return a.size() < b.size()
}

// The order of `ents` by name, as indices.
priv fn by_name(const ents: [Ent], @inout order: [usize]) {
    order.clear()
    for var i: usize = 0; i < ents.size(); ++i {
        order.push(i)
    }

    // heapsort: a directory of many entries is compared on each change
    const n     = order.size()
    var   start = n / 2
    while start > 0 {
        start -= 1
        sift(ents, &order, start, n)
    }

    var end = n
    while end > 1 {
        end -= 1
        const t = order[0]
        order[0]   = order[end]
        order[end] = t
        sift(ents, &order, 0, end)
    }
}

// Moves order[at] down the max-heap order[0..n] by name.
priv fn sift(const ents: [Ent], @inout order: [usize], at: usize, n: usize) {
    var i = at
    loop {
        var   big = i
        const l   = 2 * i + 1
        const r   = l + 1
        if l < n && ent_less(ents[order[big]].name, ents[order[l]].name) {
            big = l
        }

        if r < n && ent_less(ents[order[big]].name, ents[order[r]].name) {
            big = r
        }

        if big == i {
            return
        }

        const t = order[i]
        order[i]   = order[big]
        order[big] = t
        i          = big
    }
}

// Compares the listing `old` of a directory with `new`: a name in both with
// the same inode is unchanged; a name gone and a name come that share an
// inode are one rename; the rest are removed and added. `out` is cleared.
prot fn compare(const old: [Ent], const cur: [Ent], @inout out: [Diff]) {
    out.clear()
    var oi: [usize]
    var ni: [usize]
    by_name(old, &oi)
    by_name(cur, &ni)
    var gone: [usize]
    var came: [usize]
    var i:    usize   = 0
    var j:    usize   = 0
    while i < oi.size() || j < ni.size() {
        if j >= ni.size() || (i < oi.size() && ent_less(old[oi[i]].name, cur[ni[j]].name)) {
            gone.push(oi[i])
            i += 1
        } else if i >= oi.size() || ent_less(cur[ni[j]].name, old[oi[i]].name) {
            came.push(ni[j])
            j += 1
        } else {
            const a = oi[i]
            const b = ni[j]
            // one name, another inode: either end may be half of a rename
            if old[a].ino != cur[b].ino || old[a].dev != cur[b].dev {
                gone.push(a)
                came.push(b)
            }

            i += 1
            j += 1
        }
    }

    // renames first: the inode moved from one name to another
    var taken: [bool]
    for var c: usize = 0; c < came.size(); ++c {
        taken.push(false)
    }

    var left: [usize]
    for var g: usize = 0; g < gone.size(); ++g {
        const a      = gone[g]
        var   paired = false
        for var c: usize = 0; c < came.size(); ++c {
            const b = came[c]
            if !taken[c] && old[a].ino == cur[b].ino && old[a].dev == cur[b].dev {
                out.push(Diff { kind: D_RENAMED, old: a, cur: b })
                taken[c] = true
                paired   = true
                break
            }
        }

        if !paired {
            left.push(a)
        }
    }

    // a name whose old inode went and whose new one is a rename's target was
    // replaced by that rename: it needs no event of its own
    for var g: usize = 0; g < left.size(); ++g {
        const a           = left[g]
        var   kind        = D_REMOVED
        var   with: usize = 0
        for var c: usize = 0; c < came.size(); ++c {
            if same_bytes(old[a].name, cur[came[c]].name) {
                kind     = if taken[c] => D_DROPPED else => D_CHANGED
                with     = came[c]
                taken[c] = true
            }
        }

        out.push(Diff { kind: kind, old: a, cur: with })
    }

    for var c: usize = 0; c < came.size(); ++c {
        if !taken[c] {
            out.push(Diff { kind: D_ADDED, cur: came[c] })
        }
    }
}

// One FSEvents record, its flags read into words that mean the same on
// every target, for `settle`.
prot struct FsRec {
    pub var created:  bool = false
    pub var removed:  bool = false
    pub var renamed:  bool = false
    pub var modified: bool = false // content
    pub var meta:     bool = false // inode metadata, owner, Finder info, xattrs
    pub var rescan:   bool = false // MustScanSubDirs, or events dropped
    pub var root:     bool = false // RootChanged
    pub var mount:    bool = false // Mount or Unmount
}

// what `settle` says a record is, in order
prot eval S_NONE:        u8 = 0
prot eval S_CREATED:     u8 = 1
prot eval S_REMOVED:     u8 = 2
prot eval S_RENAME_TO:   u8 = 3 // the half at the new name
prot eval S_RENAME_FROM: u8 = 4 // the half at the old name
prot eval S_RESCAN:      u8 = 5
prot eval S_STOPPED:     u8 = 6
prot eval S_MODIFIED:    u8 = 7
prot eval S_METADATA:    u8 = 8

// What one FSEvents record means, given whether its path exists now (one
// lstat). A record is the union of what happened to the path within the
// latency, in no order, so created and removed both set is settled by the
// path: present means its latest transition was a creation. The name kinds
// come first, then `Modified` and `Metadata` as `content` and `meta` say.
prot fn settle(r: FsRec, exists: bool, @inout kinds: [u8]) {
    kinds.clear()
    if r.root {
        kinds.push(S_STOPPED)
        return
    }

    if r.rescan || r.mount {
        kinds.push(S_RESCAN)
        return
    }

    if r.renamed {
        kinds.push(if exists => S_RENAME_TO else => S_RENAME_FROM)
    } else if r.created || r.removed {
        // the flags carry no order: what is there now is the latest transition
        kinds.push(if exists => S_CREATED else => S_REMOVED)
    }

    if !exists {
        return
    }

    if r.modified {
        kinds.push(S_MODIFIED)
    }

    if r.meta {
        kinds.push(S_METADATA)
    }
}

// The directory part and the last name of `p` (no trailing separator):
// (index where the name starts, end of the directory part); a path with no
// separator has an empty directory part.
prot fn split_last(p: [const u8;], sep: u8) -> usize {
    var i = p.size()
    while i > 0 && p[i - 1] != sep {
        i -= 1
    }

    return i
}

eval if defined!(KAIRO_SYS_TEST) {
    /// Test builds only: the portable cores, driven by tables.

    /// Inserts each key with its index as the value, removes those at odd
    /// indices, and returns the values found for `key`, comma-separated.
    pub fn test_table(keys: [const u64;], key: u64) -> string {
        var t = Table()
        for var i: usize = 0; i < keys.size(); ++i {
            t.insert(keys[i], i as u32)
        }

        for var i: usize = 1; i < keys.size(); i += 2 {
            t.remove(keys[i], i as u32)
        }

        var out = ""
        var at? = t.first(key)
        while at != null {
            if out.size() != 0 {
                out.push_string(",")
            }

            out.push_string(f"{t.val(at)}")
            at = t.next(key, at)
        }

        return out
    }

    /// Holds halves with the keys given at the times given (ns), then
    /// returns, per step of `ask` (a key to find or 0 for "the expired one
    /// at time t"), the slot's key or 0.
    pub fn test_pairs(keys:  [const u64;],
                      times: [const u64;],
                      ask:   [const u64;],
                      at:    u64) -> string {
        var p   = Pairs()
        var out = ""
        for var i: usize = 0; i < keys.size(); ++i {
            var slot = p.free() ?? PAIR_SLOTS
            if slot == PAIR_SLOTS {
                slot = p.oldest() ?? 0
                out.push_string(f"evict {p.key(slot)};")
                p.release(slot)
            }

            p.hold(slot, keys[i], 0, 0, b"n", times[i] + PAIR_WINDOW)
        }

        for var i: usize = 0; i < ask.size(); ++i {
            var s: usize? = null
            if ask[i] == 0 {
                s = p.expired(at)
            } else {
                s = p.find(ask[i])
            }

            if s == null {
                out.push_string("0;")
            } else {
                out.push_string(f"{p.key(s)};")
                p.release(s)
            }
        }

        return out
    }

    /// Compares two listings given as "name:inode" words separated by
    /// spaces; one line per change, "+name", "-name", "name>name", "~name".
    pub fn test_compare(old: string, cur: string) -> string {
        var a: [Ent]
        var b: [Ent]
        test_ents(old, &a)
        test_ents(cur, &b)
        var d: [Diff]
        compare(a, b, &d)
        var out = ""
        for var i: usize = 0; i < d.size(); ++i {
            match d[i].kind {
                case D_ADDED {
                    out.push_string("+")
                    out.push_string(string::from_utf8(b[d[i].cur].name) ?? "?")
                } case D_REMOVED {
                    out.push_string("-")
                    out.push_string(string::from_utf8(a[d[i].old].name) ?? "?")
                } case D_RENAMED {
                    out.push_string(string::from_utf8(a[d[i].old].name) ?? "?")
                    out.push_string(">")
                    out.push_string(string::from_utf8(b[d[i].cur].name) ?? "?")
                } case D_DROPPED {
                    out.push_string("!")
                    out.push_string(string::from_utf8(a[d[i].old].name) ?? "?")
                } default {
                    out.push_string("~")
                    out.push_string(string::from_utf8(b[d[i].cur].name) ?? "?")
                }
            }

            out.push_string(" ")
        }

        return out
    }

    priv fn test_ents(s: string, @inout out: [Ent]) {
        const b        = s.bytes()
        var   i: usize = 0
        while i < b.size() {
            var e = Ent()
            while i < b.size() && b[i] != 0x3A {
                e.name.push(b[i])
                i += 1
            }

            i += 1
            while i < b.size() && b[i] != 0x20 {
                e.ino = e.ino * 10 + (b[i] - 0x30) as u64
                i += 1
            }

            i += 1
            out.push(e)
        }
    }

    /// Settles one FSEvents record given as letters (c created, r removed,
    /// n renamed, m modified, a metadata, s rescan, R root, M mount) and
    /// whether the path exists; the kinds as letters.
    pub fn test_settle(flags: string, exists: bool) -> string {
        var   r = FsRec()
        const b = flags.bytes()
        for var i: usize = 0; i < b.size(); ++i {
            match b[i] {
                case 0x63 {
                    r.created = true
                } case 0x72 {
                    r.removed = true
                } case 0x6E {
                    r.renamed = true
                } case 0x6D {
                    r.modified = true
                } case 0x61 {
                    r.meta = true
                } case 0x73 {
                    r.rescan = true
                } case 0x52 {
                    r.root = true
                } case 0x4D {
                    r.mount = true
                }
                default { }
            }
        }

        var k: [u8]
        settle(r, exists, &k)
        var out = ""
        for var i: usize = 0; i < k.size(); ++i {
            const c = k[i]
            match c {
                case S_CREATED {
                    out.push_string("C")
                } case S_REMOVED {
                    out.push_string("D")
                } case S_RENAME_TO {
                    out.push_string("T")
                } case S_RENAME_FROM {
                    out.push_string("F")
                } case S_RESCAN {
                    out.push_string("S")
                } case S_STOPPED {
                    out.push_string("X")
                } case S_MODIFIED {
                    out.push_string("m")
                } case S_METADATA {
                    out.push_string("a")
                }
                default { }
            }
        }

        return out
    }
}

// --- the watcher -------------------------------------------------------------

// a watcher's life
priv eval CLOSED:  u8 = 0
priv eval OPEN:    u8 = 1
priv eval CLOSING: u8 = 2

// One watch: its id, what it covers, and where its backend keeps it.
prot struct Watch {
    pub var id:    u32   = 0
    pub var scope: Scope = Scope::Tree
    pub var what:  What
    pub var live:  bool  = false
    pub var root:  u32   = NONE        // Linux, kqueue: the anchor's node
    pub var entry: u32   = NONE        // Linux, kqueue: the node of an `Entry` watch's entry
    pub var name:  [u8]                // `Entry`: the entry's name
    pub var path:  [u8]                // the anchor's resolved path
}

/// Reports changes under the paths it is given, through one `Poller`. It
/// cannot be copied or moved: from `open` until the `take` that returns
/// false it stays at one address, since the poller holds its operations.
/// Used on the poller's thread.
///
/// How a target watches:
/// - Linux: inotify, a watch per directory.
/// - FreeBSD: inotify from FreeBSD 15, as on Linux; kqueue before 15 (the
///   watcher asks the kernel when it opens).
/// - macOS: FSEvents for `Children` and `Tree`, kqueue for `Entry`.
/// - NetBSD: kqueue, a descriptor per entry, and a listing of a directory
///   each time it changes.
/// - Windows: ReadDirectoryChangesExW on the completion port, or
///   ReadDirectoryChangesW where the Ex call is missing.
/// - UEFI and legacy BIOS: sys::fs's changing calls (and writes, set_len and
///   set_times through any handle) tell the open watchers, exactly and at
///   once. A program that imports sys::watch tracks the path of every
///   handle sys::fs opens, from its start; one that does not pays one load
///   and one branch per call and links none of it. A handle to a removed or
///   replaced file names nothing.
///
/// Where targets differ:
/// - Windows reports a content change when the data reaches the disk,
///   FSEvents after up to 10 ms; Linux and kqueue at once.
/// - `entry` of an event is null where the OS does not say what the name is.
/// - inotify sees no change made on another machine to a network file
///   system, and no write through a memory mapping; /proc and /sys report
///   nothing. A change made through a hard link outside the watch is not
///   seen on Linux or kqueue.
/// - A file system mounted inside a watch after `add` is not covered on
///   Linux and kqueue.
/// - kqueue (NetBSD, FreeBSD before 15) holds each anchor open while its
///   watch lives, so the watch follows it when a directory above it is
///   renamed; the file system it is on cannot be unmounted until the watch
///   ends. macOS follows it too, and does not keep the volume from
///   unmounting. inotify holds no descriptor, so an unmount is never
///   blocked: after a directory above the anchor is renamed, events from
///   directories already covered go on, and the first new directory the old
///   path cannot reach ends the watch with `Stopped(NotFound)`.
/// - kqueue sees the content of a file only when it can open it.
/// - A directory inside a `Tree` that the process may not read stays
///   uncovered, and its parent gets one `Rescan`.
/// - UEFI and a legacy BIOS see only the changes this program makes through
///   sys::fs: another image, a driver or a swapped medium changes the volume
///   unseen.
pub class Watcher {
    prot var key:     usize    = 0
    prot var state:   u8       = CLOSED
    prot var flight:  usize    = 0 // OS operations started and not yet taken
    prot var limits:  Limits
    prot var next:    u32      = 1
    prot var ws:      [Watch]
    prot var late:    Batch // events made outside `take`, delivered by the next
    prot var pairs:   Pairs
    prot var adding:  usize    = 0xFFFFFFFF // the watch `add` is making: its failure is raised, not Stopped
    prot var add_err: IoError? = null
    prot var pv:      [u32] // scratch: a path's nodes, for put_path
    eval if defined!(__linux__) || defined!(__FreeBSD__) {
        prot var ie: InoEngine
    }

    eval if !defined!(__linux__) {
        prot var e: Engine
    }

    eval if defined!(__FreeBSD__) {
        prot var ino: bool = false // the inotify engine is in use, not kqueue
    }

    /// A watcher with no watches, not yet opened.
    pub fn Watcher(self) { }

    @copy fn Watcher(self, const other: Self) = delete
    @move fn Watcher(self, other: Self) = delete

    /// Ends every watch and frees what the watcher holds.
    pub fn op finally(self) {
        if self.state != CLOSED {
            crash!("sys::watch: a Watcher dropped while it is open or closing")
        }
    }

    /// Attaches the watcher's own handles to `p` under `key`: every
    /// completion `p.wait` returns with that key is the watcher's, for
    /// `take`. Raises when the OS has no handle or memory left (an
    /// `IoError` of kind `ResourceLimit` past inotify's instance limit).
    /// Unsafe: the poller keeps the watcher's address until the last `take`.
    pub fn open(self, @inout p: Poller, key: usize, limits: Limits) unsafe panic(SpawnError!) {
        if self.state != CLOSED {
            crash!("sys::watch: open of a Watcher that is open")
        }

        var l = limits
        if l.buffer_bytes < 4096 {
            l.buffer_bytes = 4096
        }

        if l.buffer_bytes > 65536 {
            l.buffer_bytes = 65536
        }

        self.key     = key
        self.limits  = l
        self.flight  = 0
        self.adding  = 0xFFFFFFFF
        self.add_err = null
        self.ws.clear()
        self.late.clear()
        self.pairs.clear()
        os_open(&self, &p)
        self.state = OPEN
    }

    /// Starts watching `path` with `scope`. Every change in scope made
    /// after this returns is covered. The anchor (the directory itself, or
    /// for `Entry` its parent) must exist; symbolic links in its path are
    /// resolved once, here. Raises `NotFound`, `PermissionDenied`,
    /// `Unsupported` (this file system reports no changes), `IoError` of
    /// kind `NotADirectory` (`Children` or `Tree` on a file),
    /// `InvalidInput` (an `Entry` path with no name) or `ResourceLimit`
    /// (the OS's watch or descriptor limit, or `max_nodes`).
    pub fn add(self, @inout p: Poller, path: OsStr, scope: Scope, what: What) unsafe panic(FsError!) -> WatchId {
        if self.state != OPEN {
            crash!("sys::watch: add on a Watcher that is not open")
        }

        if self.next == 0 {
            panic IoError { kind: ErrorKind::ResourceLimit, code: 0 }
        }

        const id = self.next
        // a slot of a watch that ended and whose backend let go is used again
        var wi = self.ws.size()
        for var i: usize = 0; i < self.ws.size(); ++i {
            if !self.ws[i].live && os_released(self, i) {
                wi = i
                break
            }
        }

        if wi == self.ws.size() {
            self.ws.push(Watch { id: id, scope: scope, what: what, live: true })
        } else {
            self.ws[wi] = Watch { id: id, scope: scope, what: what, live: true }
        }

        self.adding  = wi
        self.add_err = null
        try {
            os_add(&self, &p, wi, path)
        } catch e {
            drop_watch(&self, wi)
            self.adding = 0xFFFFFFFF
            panic e
        }

        self.adding = 0xFFFFFFFF
        self.next   = id + 1
        return WatchId { value: id }
    }

    /// Ends the watch `id`: no event with it is delivered after this
    /// returns. An id that is unknown or ended already is left alone.
    pub fn remove(self, @inout p: Poller, id: WatchId) unsafe {
        if self.state != OPEN {
            return
        }

        for var wi: usize = 0; wi < self.ws.size(); ++wi {
            if self.ws[wi].id == id.value && self.ws[wi].live {
                os_remove(&self, &p, wi)
                self.ws[wi].live = false
                // what the watch made outside a take is not delivered either
                self.late.purge(id.value)
                return
            }
        }
    }

    /// Takes one completion `p.wait` returned with the watcher's key:
    /// clears `out` and fills it with the events it carries. Work it leaves
    /// for later signals itself through the poller. False exactly once,
    /// for the last completion after `close`; the watcher may then be
    /// dropped or opened again. A completion that is not the watcher's is
    /// a crash.
    pub fn take(self, @inout p: Poller, c: Completion, @inout out: Batch) unsafe -> bool {
        out.clear()
        if self.state == CLOSED {
            crash!("sys::watch: take on a Watcher that is not open")
        }

        if self.late.count() != 0 {
            out.take_from(&self.late)
        }

        return os_take(&self, &p, c, &out)
    }

    /// Ends every watch and cancels the watcher's operations. Each still
    /// completes once; the `take` of the last returns false. When none is
    /// left in flight and the OS takes no new one, the watcher ends here:
    /// no take follows, and it may be dropped or opened again.
    pub fn close(self, @inout p: Poller) unsafe {
        if self.state != OPEN {
            return
        }

        self.state = CLOSING
        for var wi: usize = 0; wi < self.ws.size(); ++wi {
            self.ws[wi].live = false
        }

        self.late.clear()
        os_close(&self, &p)
    }

    eval if defined!(KAIRO_SYS_TEST) {
        /// Test builds only: the watch records the watcher holds, live or not.
        pub fn test_slots(const self) -> usize {
            return self.ws.size()
        }
    }

    eval if defined!(_WIN32) && !defined!(__UEFI__) && defined!(KAIRO_SYS_TEST) {
        /// Test builds only: whether ReadDirectoryChangesExW is in use.
        pub fn test_extended(const self) -> bool {
            return ex_fn != 0
        }

        /// Test builds only: the next read of a directory handle fails at
        /// once with `code`.
        pub fn test_fail_issue(self, code: i32) {
            test_issue_fails = code
        }

        /// Test builds only: the directory handles the watcher holds.
        pub fn test_roots(const self) -> usize {
            return self.e.roots.size()
        }

        /// Test builds only: the next `n` life reads fail at once.
        pub fn test_fail_life(self, n: i32) {
            test_life_fails = n
        }

        /// Test builds only: cancels the life read as if it had failed.
        pub fn test_end_life(self, @inout p: Poller) unsafe {
            p.cancel(&self.e.lsrc, &self.e.lrec)
        }
    }

    eval if defined!(__linux__) && defined!(KAIRO_SYS_TEST) {
        /// Test builds only: handles `records`, raw inotify records, as if
        /// read from the watcher's descriptor, into `out`.
        pub fn test_feed(self, records: [const u8;], @inout out: Batch) {
            out.clear()
            self.ie.fed.clear()
            for var i: usize = 0; i < records.size(); ++i {
                self.ie.fed.push(records[i])
            }

            unsafe lx_parse(&self, &out, unsafe (&self.ie.fed[0] as unsafe *u8), self.ie.fed.size())
            unsafe lx_rearm(&self)
        }

        /// Test builds only: the inotify descriptor of watch `id`'s anchor.
        pub fn test_wd(const self, id: WatchId) -> i32 {
            for var wi: usize = 0; wi < self.ws.size(); ++wi {
                if self.ws[wi].id == id.value {
                    return self.ie.nodes[self.ws[wi].root as usize].wd
                }
            }

            return -1
        }

        /// Test builds only: marks `wd` as reissued by the kernel while its
        /// old watch's IN_IGNORED is unread.
        pub fn test_ambiguous(self, wd: i32) {
            self.ie.amb.insert(wd as u64, 0)
        }

        /// Test builds only: the directories the watcher tracks.
        pub fn test_nodes(const self) -> usize {
            return self.ie.count
        }

        /// Test builds only: whether the poller refuses the watcher's
        /// resubmits, as when it has no room left.
        pub fn test_refuse(self, on: bool) {
            lx_refusing = on
        }

        /// Test builds only: the directories the last take covered.
        pub fn test_walked(const self) -> usize {
            return self.ie.walk.walked
        }

        /// Test builds only: the covers every origin still waits for, all
        /// counted; zero once nothing is pending.
        pub fn test_open(const self) -> usize {
            var sum: usize = 0
            for var i: usize = 0; i < self.ie.nodes.size(); ++i {
                sum += self.ie.nodes[i].open as usize
            }

            return sum
        }
    }
}

// One completion's parts. A ChildExited is never a watcher's.
prot struct Done {
    pub var key:   usize    = 0
    pub var token: usize    = 0
    pub var bytes: usize    = 0
    pub var err:   IoError? = null
    pub var gone:  bool     = false // cancelled
}

priv fn decode(c: Completion) -> Done {
    match c {
        case .Finished(const key, const token, const bytes) {
            return Done { key: key, token: token, bytes: bytes }
        } case .Failed(const key, const token, const error) {
            return Done { key: key, token: token, err: error }
        } case .Cancelled(const key, const token) {
            return Done { key: key, token: token, gone: true }
        } default {
            crash!("sys::watch: take of a completion that is not the watcher's")
        }
    }
}

// The error a watch ends with when it needs more than a limit allows.
priv fn limit_error(code: i32) -> IoError {
    return IoError { kind: ErrorKind::ResourceLimit, code: code }
}

// Ends watch `wi` with `Stopped { err }`: the last event of the watch. While
// `add` makes the watch, the error is raised by the add instead.
priv fn stop_watch(@inout w: Watcher, @inout out: Batch, wi: usize, err: IoError) {
    if !w.ws[wi].live {
        return
    }

    if w.adding == wi {
        if w.add_err == null {
            w.add_err = err
        }

        return
    }

    drop_watch(&w, wi)
    out.push_stopped(w.ws[wi].id, err)
}

// Watch `wi` is dead: its backend lets go of it, and what that made for it
// outside a take is not delivered (`late` holds no event of a dead id).
priv fn drop_watch(@inout w: Watcher, wi: usize) {
    w.ws[wi].live = false
    os_drop(&w, wi)
    w.late.purge(w.ws[wi].id)
}

// Delivers alone, now, each held rename half of `owner` about `name`: no
// newer event about a name may come before it (W3, W6). The owner and the
// name are the backend's: a directory's descriptor and a name (Linux), a
// watch and a path below its root (kqueue, FSEvents).
priv fn flush_held(@inout w: Watcher, @inout out: Batch, owner: u32, name: [const u8;]) unsafe {
    for var s: usize = 0; s < PAIR_SLOTS; ++s {
        if w.pairs.used(s) && os_half_owner(w, s) == owner && same_bytes(w.pairs.name(s), name) {
            os_flush_half(&w, &out, s)
        }
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // The parent and the name of node `x` of the engine in use.
    priv inline fn node_parent(const w: Watcher, x: u32) -> u32 {
        eval if defined!(__FreeBSD__) {
            if !w.ino {
                return w.e.nodes[x as usize].parent
            }
        }

        eval if defined!(__linux__) || defined!(__FreeBSD__) {
            return w.ie.nodes[x as usize].parent
        } else {
            return w.e.nodes[x as usize].parent
        }
    }

    priv inline fn node_name(const w: Watcher, x: u32) -> [const u8;] {
        eval if defined!(__FreeBSD__) {
            if !w.ino {
                return w.e.nodes[x as usize].name
            }
        }

        eval if defined!(__linux__) || defined!(__FreeBSD__) {
            return w.ie.nodes[x as usize].name
        } else {
            return w.e.nodes[x as usize].name
        }
    }

    // The path of node `n` below its watch's root, then `name`, into `out`
    // (the inotify and kqueue backends' nodes alike).
    priv fn put_path(@inout w: Watcher, @inout out: Batch, n: u32, name: [const u8;]) {
        const start = out.mark()
        w.pv.clear()
        var x = n
        while x != NONE && node_parent(w, x) != NONE {
            w.pv.push(x)
            x = node_parent(w, x)
        }

        var k = w.pv.size()
        while k > 0 {
            k -= 1
            if out.mark() != start {
                out.put_byte(0x2F)
            }

            out.put(node_name(w, w.pv[k]))
        }

        if name.size() != 0 {
            if out.mark() != start {
                out.put_byte(0x2F)
            }

            out.put(name)
        }
    }
}

// The anchor of an `Entry` watch: `path`'s directory, resolved. Its last
// name is the entry, kept in the watch; a path with no name (empty, "." or
// "..", or a Windows drive) is InvalidInput. Windows, UEFI and a legacy
// BIOS take "\" beside "/".
priv fn entry_anchor(@inout w: Watcher, wi: usize, path: OsStr) panic(FsError!) -> OsString {
    eval if defined!(_WIN32) || backend!(uefi, legacy16, legacy) {
        const windows = true
    } else {
        const windows = false
    }

    var b   = path.bytes()
    var end = b.size()
    while end > 1 && (b[end - 1] == 0x2F || (windows && b[end - 1] == 0x5C)) {
        end -= 1
    }

    b = b[0..end]
    var i = end
    while i > 0 && b[i - 1] != 0x2F && !(windows && b[i - 1] == 0x5C) {
        i -= 1
    }

    const name = b[i..end]
    if name.size() == 0
        || same_bytes(name, b".")
        || same_bytes(name, b"..")
        || (windows && name.size() == 2 && name[1] == 0x3A) {
        panic IoError { kind: ErrorKind::InvalidInput, code: cold::invalid_input() }
    }

    for var k: usize = 0; k < name.size(); ++k {
        w.ws[wi].name.push(name[k])
    }

    if i == 0 {
        return fs::canonicalize(OsStr::of("."))
    }

    // the separator stays where the directory is a root ("/", "C:\")
    if i == 1 || windows {
        return fs::canonicalize(OsStr::from_bytes(b[0..i]))
    }

    return fs::canonicalize(OsStr::from_bytes(b[0..(i - 1)]))
}

// A view of `n` bytes at `p`. Unsafe: they stay unchanged while it is used.
priv inline fn bytes_at(p: unsafe *const u8, n: usize) unsafe -> [const u8;] {
    return Slice<const u8>(p, n)
}

// --- Linux, FreeBSD 15 and later: inotify -------------------------------------

eval if defined!(__linux__) || defined!(__FreeBSD__) {
    // The calls the engine makes, each returning what Linux's raw calls do: the
    // result, or -errno. FreeBSD has inotify from 15 (its ABI is Linux's:
    // sys/inotify.h), reached by number since the 14.4 floor's libc lacks it.
    eval if defined!(__linux__) {
        priv type InoTimerSpec = linux_types::KernelItimerspec

        priv inline fn ino_init() unsafe -> isize {
            return linux_sys::inotify_init1(
                ino_k::IN_NONBLOCK | ino_k::IN_CLOEXEC,
            )
        }

        priv inline fn ino_add(ifd: i32, path: unsafe *const c_char, mask: u32) unsafe -> isize {
            return linux_sys::inotify_add_watch(ifd, path, mask)
        }

        priv inline fn ino_rm(ifd: i32, wd: i32) unsafe -> isize {
            return linux_sys::inotify_rm_watch(ifd, wd)
        }

        priv inline fn ino_openat(dfd:   i32,
                                  path:  unsafe *const c_char,
                                  flags: i32) unsafe -> isize {
            return linux_sys::openat(dfd, path, flags, 0)
        }

        priv inline fn ino_close(fd: i32) unsafe {
            linux_sys::close(fd)
        }

        priv inline fn ino_timer() unsafe -> isize {
            return linux_sys::timerfd_create(
                posix_misc::CLOCK_MONOTONIC,
                linux_misc::TFD_CLOEXEC | linux_misc::TFD_NONBLOCK,
            )
        }

        priv inline fn ino_settime(fd: i32, it: unsafe *const InoTimerSpec) unsafe {
            linux_sys::timerfd_settime(fd, 0, it, &null)
        }
    } else {
        priv type InoTimerSpec = ino_types::Itimerspec

        priv inline fn ino_ret(r: i32) -> isize {
            return if r == -1 => -(cold::libc_code() as isize) else => r as isize
        }

        priv inline fn ino_init() unsafe -> isize {
            return ino_ret(
                kq_libc::inotify_init1(ino_k::IN_NONBLOCK | ino_k::IN_CLOEXEC),
            )
        }

        priv inline fn ino_add_at(ifd:  i32,
                                  dfd:  i32,
                                  path: unsafe *const c_char,
                                  mask: u32) unsafe -> isize {
            return ino_ret(kq_libc::inotify_add_watch_at(ifd, dfd, path, mask))
        }

        priv inline fn ino_add(ifd: i32, path: unsafe *const c_char, mask: u32) unsafe -> isize {
            return ino_add_at(ifd, posix_fcntl::AT_FDCWD, path, mask)
        }

        priv inline fn ino_rm(ifd: i32, wd: i32) unsafe -> isize {
            return ino_ret(kq_libc::inotify_rm_watch(ifd, wd))
        }

        priv inline fn ino_openat(dfd:   i32,
                                  path:  unsafe *const c_char,
                                  flags: i32) unsafe -> isize {
            return ino_ret(posix_libc::openat(dfd, path, flags, 0))
        }

        priv inline fn ino_close(fd: i32) unsafe {
            posix_libc::close(fd)
        }

        // TFD_CLOEXEC and TFD_NONBLOCK are the open flags (sys/timerfd.h)
        priv inline fn ino_timer() unsafe -> isize {
            return ino_ret(
                kq_libc::timerfd_create(
                    posix_misc::CLOCK_MONOTONIC,
                    posix_fcntl::O_CLOEXEC | posix_fcntl::O_NONBLOCK,
                ),
            )
        }

        priv inline fn ino_settime(fd: i32, it: unsafe *const InoTimerSpec) unsafe {
            kq_libc::timerfd_settime(fd, 0, it, &null)
        }
    }

    // a node's state
    priv eval FREE:    u8 = 0
    priv eval COVERED: u8 = 1 // its watch exists and it was listed
    priv eval PENDING: u8 = 2 // waiting for its watch or its listing

    // a node's kind
    priv eval DIR:   u8 = 0 // a directory of a `Children` or `Tree` watch, or an anchor
    priv eval ENTRY: u8 = 1 // the entry of an `Entry` watch

    // a descriptor's map value after inotify_rm_watch, until its IN_IGNORED is read
    priv eval RETIRING: u32 = 0xFFFFFFFE

    // listings of one directory that may fail partway before its watch ends
    priv eval LIST_TRIES: u8 = 3

    // what lx_open answers when a watch without its anchor's descriptor finds
    // the anchor no longer at its path
    priv eval MOVED: i32 = 0x40000001

    // One covered directory of one watch, or the entry of an `Entry` watch.
    prot struct Node {
        pub var watch:  u32  = NONE
        pub var parent: u32  = NONE
        pub var child:  u32  = NONE // first child
        pub var next:   u32  = NONE // next sibling; on the free list, the next free node
        pub var same:   u32  = NONE // the next node with the same descriptor
        pub var origin: u32  = NONE // PENDING: the node whose event waits for this one
        pub var open:   u32  = 0 // an origin: the nodes still PENDING for it
        pub var outer:  u32  = NONE // an origin moved under a waiting one: that one counts it in `open`
        pub var wd:     i32  = -1 // -1: no inotify watch
        pub var dev:    u64  = 0
        pub var ino:    u64  = 0 // 0: not known yet
        pub var state:  u8   = FREE
        pub var kind:   u8   = DIR
        pub var rescan: bool = false // an origin whose event is Rescan, not Created
        pub var relist: bool = false // an origin whose cover lists again what is already covered
        pub var mark:   bool = false // in the subtree lx_reorigin is moving
        pub var tries:  u8   = 0 // listings of it that failed partway
        pub var held:   bool = false // moved away, its rename's other half not seen yet
        pub var seen:   bool = false // found by the listing of a rescan
        pub var dying:  bool = false // in a subtree being dropped
        pub var name:   [u8]
    }

    prot class InoEngine {
        pub var ifd:     i32          = -1
        pub var tfd:     i32          = -1
        pub var isrc:    poll::Source
        pub var iop:     poll::Op
        pub var tsrc:    poll::Source
        pub var top:     poll::Op
        pub var ibuf:    [u8]
        pub var tbuf:    [u8; 8]
        pub var at:      usize        = 0 // the next record of `ibuf` not handled yet
        pub var end:     usize        = 0 // the bytes the last read gave
        pub var reading: bool         = false // the inotify read is in flight
        pub var timing:  bool         = false // the timer read is in flight
        pub var armed:   u64          = 0 // the timer's deadline; 0: disarmed
        pub var proc:    bool         = true // /proc/self/fd names a descriptor
        pub var nodes:   [Node]
        pub var free:    u32          = NONE
        pub var count:   usize        = 0 // nodes in use
        pub var wds:     Table // descriptor -> first node, or RETIRING
        pub var kids:    Table // (parent, name hash) -> node
        pub var amb:     Table // descriptors reissued while their IN_IGNORED is unread
        pub var walk:    Walk // PENDING nodes, oldest first; a stale entry is skipped
        pub var unread:  [u32] // (origin, node) pairs: a directory that could not be read
        pub var chain:   [u32] // scratch: a node's ancestors
        pub var pathv:   [u32] // scratch: a path's nodes
        pub var copy:    [u32] // scratch: one descriptor's nodes
        pub var stack:   [u32] // scratch: a subtree
        pub var text:    [u8] // scratch: a path for an os call
        pub var nm:      [u8] // scratch: a name taken from a held half
        pub var fed:     [u8] // KAIRO_SYS_TEST: records fed by test_feed

        pub fn InoEngine(self) { }

        @copy fn InoEngine(self, const other: Self) = delete
        @move fn InoEngine(self, other: Self) = delete
    }

    priv inline fn ix(n: u32) -> usize {
        return n as usize
    }

    priv fn lx_now() -> u64 {
        return time::monotonic_ns()
    }

    // False, raising nothing, when the kernel has no inotify (FreeBSD
    // before 15): the caller takes kqueue instead.
    priv fn ie_open(@inout w: Watcher, @inout p: Poller) unsafe panic(SpawnError!) -> bool {
        const ifd = ino_init()
        if (ifd as usize) >= cold::ERR_MIN {
            eval if defined!(__FreeBSD__) {
                if ifd == -(posix_errno::EINVAL as isize)
                    || ifd == -(posix_errno::ENOSYS as isize) {
                    return false
                }
            }

            cold::spawn_neg(ifd)
        }

        const tfd = ino_timer()
        if (tfd as usize) >= cold::ERR_MIN {
            ino_close(ifd as i32)
            cold::spawn_neg(tfd)
        }

        w.ie.ifd   = ifd as i32
        w.ie.tfd   = tfd as i32
        w.ie.at    = 0
        w.ie.end   = 0
        w.ie.armed = 0
        w.ie.ibuf.clear()
        w.ie.ibuf.resize(w.limits.buffer_bytes, 0)
        try {
            p.attach(&w.ie.isrc, RawHandle { value: ifd }, w.key)
            try {
                p.attach(&w.ie.tsrc, RawHandle { value: tfd }, w.key)
            } catch e {
                try {
                    p.detach(&w.ie.isrc)
                } catch d { }

                panic e
            }
        } catch e {
            ino_close(w.ie.ifd)
            ino_close(w.ie.tfd)
            w.ie.ifd = -1
            w.ie.tfd = -1
            panic e
        }

        lx_resubmit(&w, &p)
        return true
    }

    // Starts the reads that are idle: the inotify read once its records are
    // all handled, the timer's always.
    priv fn lx_resubmit(@inout w: Watcher, @inout p: Poller) unsafe {
        if !w.ie.reading && w.ie.at >= w.ie.end {
            var view: [u8;] = w.ie.ibuf[0..w.ie.ibuf.size()]
            try {
                lx_test_refuse()
                p.submit_read(&w.ie.isrc, &w.ie.iop, &view, null)
                w.ie.reading = true
                w.flight += 1
            } catch e {
                lx_fail_all(&w, IoError { kind: ErrorKind::Other, code: 0 })
            }
        }

        if !w.ie.timing {
            var view: [u8;] = w.ie.tbuf[0..8]
            try {
                lx_test_refuse()
                p.submit_read(&w.ie.tsrc, &w.ie.top, &view, null)
                w.ie.timing = true
                w.flight += 1
            } catch e {
                lx_fail_all(&w, IoError { kind: ErrorKind::Other, code: 0 })
            }
        }
    }

    // test builds: whether the poller refuses the resubmits from now on
    priv static lx_refusing: bool = false

    // A resubmit the poller refuses, in a test build that asked for one.
    priv inline fn lx_test_refuse() panic(NetError!) {
        eval if defined!(KAIRO_SYS_TEST) {
            if lx_refusing {
                panic IoError { kind: ErrorKind::Other, code: 0 }
            }
        }
    }

    // The watcher can no longer read its descriptor: every watch ends.
    priv fn lx_fail_all(@inout w: Watcher, err: IoError) {
        for var wi: usize = 0; wi < w.ws.size(); ++wi {
            stop_watch(&w, &w.late, wi, err)
        }
    }

    priv fn ie_take(@inout w:   Watcher,
                    @inout p:   Poller,
                    c:          Completion,
                    @inout out: Batch) unsafe -> bool {
        const d    = decode(c)
        const ck   = d.key
        const ct   = d.token
        const cb   = d.bytes
        const err? = d.err
        const gone = d.gone

        const ino = unsafe (&w.ie.iop as unsafe *poll::Op) as usize
        const tim = unsafe (&w.ie.top as unsafe *poll::Op) as usize
        if ck != w.key || (ct != ino && ct != tim) {
            crash!("sys::watch: take of a completion that is not the watcher's")
        }

        w.flight -= 1
        if ct == ino {
            w.ie.reading = false
            w.ie.at      = 0
            w.ie.end     = 0
            if !gone && err == null {
                w.ie.end = cb
            }
        } else {
            w.ie.timing = false
            w.ie.armed  = 0
        }

        if w.state == CLOSING {
            if w.flight == 0 {
                lx_finish(&w, &p)
                return false
            }

            return true
        }

        if err != null && ct == ino {
            lx_fail_all(&w, err)
            out.take_from(&w.late)
        }

        lx_work(&w, &out)
        lx_resubmit(&w, &p)
        // a refused resubmit ended the watches: their Stopped comes now, since
        // nothing may complete after this take
        if w.late.count() != 0 {
            out.take_from(&w.late)
        }

        lx_rearm(&w)
        return true
    }

    // Everything one take does: held halves whose time passed, a share of
    // the pending walk, then the records read, until the batch is full.
    priv fn lx_work(@inout w: Watcher, @inout out: Batch) unsafe {
        lx_expire(&w, &out)
        lx_walk(&w, &out, WALK_DIRS, WALK_ENTRIES)
        if w.ie.at < w.ie.end {
            const unsafe *base = unsafe (&w.ie.ibuf[0] as unsafe *u8)
            lx_parse_from(&w, &out, base, w.ie.end, 4 * w.limits.buffer_bytes)
        }

        if w.late.count() != 0 {
            out.take_from(&w.late)
        }
    }

    // The timer: now when work is left, else at the first held half's
    // deadline, else off.
    priv fn lx_rearm(@inout w: Watcher) unsafe {
        var at: u64 = 0
        if w.ie.at < w.ie.end || w.ie.walk.waiting() || w.late.count() != 0 {
            at = 1
        } else {
            const d? = w.pairs.earliest()
            if d != null {
                at = d
            }
        }

        if at == w.ie.armed {
            return
        }

        var it: InoTimerSpec
        it.it_interval.tv_sec  = 0
        it.it_interval.tv_nsec = 0
        it.it_value.tv_sec     = 0
        it.it_value.tv_nsec    = 0
        if at != 0 {
            const now = lx_now()
            var   d   = if at > now => at - now else => 1
            if at == 1 {
                d = 1
            }

            it.it_value.tv_sec  = (d / 1000000000) as i64
            it.it_value.tv_nsec = (d % 1000000000) as i64
        }

        ino_settime(w.ie.tfd, unsafe &it)
        w.ie.armed = at
    }

    priv fn ie_close(@inout w: Watcher, @inout p: Poller) unsafe {
        if w.ie.reading {
            p.cancel(&w.ie.isrc, &w.ie.iop)
        }

        if w.ie.timing {
            p.cancel(&w.ie.tsrc, &w.ie.top)
        }

        // the poller refused a resubmit: nothing will complete, the
        // watcher ends here
        if w.flight == 0 {
            lx_finish(&w, &p)
        }
    }

    // The last operation of a closing watcher was taken: nothing of the
    // poller's refers to it now.
    priv fn lx_finish(@inout w: Watcher, @inout p: Poller) unsafe {
        try {
            p.detach(&w.ie.isrc)
            p.detach(&w.ie.tsrc)
        } catch e { }

        ino_close(w.ie.ifd)
        ino_close(w.ie.tfd)
        w.ie.ifd = -1
        w.ie.tfd = -1
        w.ie.nodes.clear()
        w.ie.free  = NONE
        w.ie.count = 0
        w.ie.wds.clear()
        w.ie.kids.clear()
        w.ie.amb.clear()
        w.ie.walk.clear()
        w.ie.unread.clear()
        w.ie.at  = 0
        w.ie.end = 0
        w.pairs.clear()
        w.ws.clear()
        w.state = CLOSED
    }

    // --- nodes ---

    priv fn lx_new(@inout w: Watcher, wi: usize, parent: u32, name: [const u8;], kind: u8) -> u32 {
        var n = w.ie.free
        if n == NONE {
            n = w.ie.nodes.size() as u32
            w.ie.nodes.push(Node())
        } else {
            w.ie.free = w.ie.nodes[ix(n)].next
        }

        const i = ix(n)
        w.ie.nodes[i].watch  = wi as u32
        w.ie.nodes[i].parent = parent
        w.ie.nodes[i].child  = NONE
        w.ie.nodes[i].next   = NONE
        w.ie.nodes[i].same   = NONE
        w.ie.nodes[i].origin = NONE
        w.ie.nodes[i].open   = 0
        w.ie.nodes[i].outer  = NONE
        w.ie.nodes[i].wd     = -1
        w.ie.nodes[i].dev    = 0
        w.ie.nodes[i].ino    = 0
        w.ie.nodes[i].state  = COVERED
        w.ie.nodes[i].kind   = kind
        w.ie.nodes[i].rescan = false
        w.ie.nodes[i].relist = false
        w.ie.nodes[i].mark   = false
        w.ie.nodes[i].tries  = 0
        w.ie.nodes[i].held   = false
        w.ie.nodes[i].seen   = false
        w.ie.nodes[i].dying  = false
        w.ie.nodes[i].name.clear()
        for var k: usize = 0; k < name.size(); ++k {
            w.ie.nodes[i].name.push(name[k])
        }

        if parent != NONE && kind == DIR {
            w.ie.nodes[i].next           = w.ie.nodes[ix(parent)].child
            w.ie.nodes[ix(parent)].child = n
            w.ie.kids.insert(lx_kid_key(parent, name), n)
        }

        w.ie.count += 1
        return n
    }

    priv inline fn lx_kid_key(parent: u32, name: [const u8;]) -> u64 {
        return ((parent as u64) << 32) | (name_hash(name) as u64)
    }

    // The child directory `name` of `parent`, or NONE.
    priv fn lx_child(const w: Watcher, parent: u32, name: [const u8;]) -> u32 {
        const key = lx_kid_key(parent, name)
        var   at? = w.ie.kids.first(key)
        while at != null {
            const v = w.ie.kids.val(at)
            if w.ie.nodes[ix(v)].parent == parent && same_bytes(w.ie.nodes[ix(v)].name, name) {
                return v
            }

            at = w.ie.kids.next(key, at)
        }

        return NONE
    }

    // Takes `n` out of its parent's list of children.
    priv fn lx_unlink_child(@inout w: Watcher, n: u32) {
        const parent = w.ie.nodes[ix(n)].parent
        if parent == NONE || w.ie.nodes[ix(n)].kind != DIR {
            return
        }

        w.ie.kids.remove(lx_kid_key(parent, w.ie.nodes[ix(n)].name), n)
        if w.ie.nodes[ix(parent)].child == n {
            w.ie.nodes[ix(parent)].child = w.ie.nodes[ix(n)].next
        } else {
            var at = w.ie.nodes[ix(parent)].child
            while at != NONE && w.ie.nodes[ix(at)].next != n {
                at = w.ie.nodes[ix(at)].next
            }

            if at != NONE {
                w.ie.nodes[ix(at)].next = w.ie.nodes[ix(n)].next
            }
        }

        w.ie.nodes[ix(n)].next = NONE
    }

    // Moves the directory `n` under `parent` as `name`.
    priv fn lx_relink(@inout w: Watcher, n: u32, parent: u32, name: [const u8;]) {
        lx_unlink_child(&w, n)
        w.ie.nodes[ix(n)].name.clear()
        for var k: usize = 0; k < name.size(); ++k {
            w.ie.nodes[ix(n)].name.push(name[k])
        }

        w.ie.nodes[ix(n)].parent     = parent
        w.ie.nodes[ix(n)].next       = w.ie.nodes[ix(parent)].child
        w.ie.nodes[ix(parent)].child = n
        w.ie.kids.insert(lx_kid_key(parent, name), n)
    }

    // Records that `n` holds the inotify watch `wd`.
    priv fn lx_link_wd(@inout w: Watcher, n: u32, wd: i32) {
        w.ie.nodes[ix(n)].wd = wd
        const at? = w.ie.wds.first(wd as u64)
        if at == null {
            w.ie.nodes[ix(n)].same = NONE
            w.ie.wds.insert(wd as u64, n)
            return
        }

        const first = w.ie.wds.val(at)
        if first == RETIRING {
            // the kernel gave the descriptor out again while the old
            // watch's IN_IGNORED is unread: until it is read, a record of
            // this descriptor may be either watch's
            w.ie.amb.insert(wd as u64, 0)
            w.ie.nodes[ix(n)].same = NONE
        } else {
            w.ie.nodes[ix(n)].same = first
        }

        w.ie.wds.set_val(at, n)
    }

    // Takes `n` off its descriptor; the inotify watch goes when no node
    // holds it. Its map entry stays, RETIRING, until its IN_IGNORED is read.
    priv fn lx_unlink_wd(@inout w: Watcher, n: u32) unsafe {
        const wd = w.ie.nodes[ix(n)].wd
        if wd == -1 {
            return
        }

        w.ie.nodes[ix(n)].wd = -1
        const at? = w.ie.wds.first(wd as u64)
        if at == null {
            return
        }

        var first = w.ie.wds.val(at)
        if first == n {
            first = w.ie.nodes[ix(n)].same
            if first == NONE {
                ino_rm(w.ie.ifd, wd)
                w.ie.wds.set_val(at, RETIRING)
            } else {
                w.ie.wds.set_val(at, first)
            }
        } else {
            var x = first
            while x != NONE && x != RETIRING && w.ie.nodes[ix(x)].same != n {
                x = w.ie.nodes[ix(x)].same
            }

            if x != NONE && x != RETIRING {
                w.ie.nodes[ix(x)].same = w.ie.nodes[ix(n)].same
            }
        }

        w.ie.nodes[ix(n)].same = NONE
    }

    // Frees one node whose children are freed or are being freed.
    priv fn lx_free(@inout w: Watcher, @inout out: Batch, n: u32) unsafe {
        const i = ix(n)
        if w.ie.nodes[i].state == FREE {
            return
        }

        lx_unlink_wd(&w, n)
        const parent = w.ie.nodes[i].parent
        if parent != NONE && w.ie.nodes[ix(parent)].dying {
            // the parent goes too: its list of children goes with it
            w.ie.kids.remove(lx_kid_key(parent, w.ie.nodes[i].name), n)
        } else {
            lx_unlink_child(&w, n)
        }

        if w.ie.nodes[i].state == PENDING {
            const o = w.ie.nodes[i].origin
            if o != NONE && o != n {
                lx_release(&w, &out, o)
            }
        }

        const up = w.ie.nodes[i].outer
        w.ie.nodes[i].outer = NONE
        if up != NONE {
            lx_release(&w, &out, up)
        }

        lx_forget_unread(&w, n)
        w.ie.nodes[i].state  = FREE
        w.ie.nodes[i].wd     = -1
        w.ie.nodes[i].child  = NONE
        w.ie.nodes[i].parent = NONE
        w.ie.nodes[i].origin = NONE
        w.ie.nodes[i].open   = 0
        w.ie.nodes[i].dying  = false
        w.ie.nodes[i].held   = false
        w.ie.nodes[i].name.clear()
        w.ie.nodes[i].next = w.ie.free
        w.ie.free          = n
        w.ie.count -= 1
    }

    // Frees `n` and everything under it; no event is made for them.
    priv fn lx_drop(@inout w: Watcher, @inout out: Batch, n: u32) unsafe {
        if n == NONE || w.ie.nodes[ix(n)].state == FREE {
            return
        }

        const base = w.ie.stack.size()
        w.ie.stack.push(n)
        var k = base
        while k < w.ie.stack.size() {
            const x = w.ie.stack[k]
            w.ie.nodes[ix(x)].dying = true
            var c = w.ie.nodes[ix(x)].child
            while c != NONE {
                w.ie.stack.push(c)
                c = w.ie.nodes[ix(c)].next
            }

            k += 1
        }

        // the top is unlinked from a parent that stays
        w.ie.nodes[ix(n)].dying = false
        lx_unlink_child(&w, n)
        w.ie.nodes[ix(n)].dying = true
        while w.ie.stack.size() > base {
            const x = w.ie.stack[w.ie.stack.size() - 1]
            w.ie.stack.pop()
            w.ie.nodes[ix(x)].parent = if x == n => NONE else => w.ie.nodes[ix(x)].parent
            lx_free(&w, &out, x)
        }
    }

    // Whether nothing of the backend's refers to watch `wi` any more.
    priv fn ie_released(const w: Watcher, wi: usize) -> bool {
        return w.ws[wi].root == NONE && w.ws[wi].entry == NONE
    }

    // Drops every node of watch `wi`, and lets its anchor go.
    priv fn ie_drop(@inout w: Watcher, wi: usize) {
        unsafe {
            const r  = w.ws[wi].root
            const en = w.ws[wi].entry
            w.ws[wi].root  = NONE
            w.ws[wi].entry = NONE
            if en != NONE {
                lx_free(&w, &w.late, en)
            }

            lx_drop(&w, &w.late, r)
        }
    }

    priv fn ie_remove(@inout w: Watcher, @inout p: Poller, wi: usize) unsafe {
        w.ws[wi].live = false
        ie_drop(&w, wi)
        lx_rearm(&w)
    }

    // --- pending covers ---

    // `n` waits to be watched and listed; `o`'s event waits for it.
    priv fn lx_pend(@inout w: Watcher, n: u32, o: u32) {
        if w.ie.nodes[ix(n)].state == PENDING {
            return
        }

        w.ie.nodes[ix(n)].state  = PENDING
        w.ie.nodes[ix(n)].origin = o
        w.ie.nodes[ix(o)].open += 1
        w.ie.walk.push(n)
    }

    // The subtree `c` moved: each of its nodes still waiting for an origin
    // outside it now waits for `o` instead, so the old origin no longer
    // counts it and `o`'s event comes only after the whole subtree is covered.
    // An old origin left with nothing to wait for reports now.
    priv fn lx_reorigin(@inout w: Watcher, @inout out: Batch, c: u32, o: u32) unsafe {
        const base = w.ie.stack.size()
        w.ie.stack.push(c)
        var k = base
        while k < w.ie.stack.size() {
            const x = w.ie.stack[k]
            w.ie.nodes[ix(x)].mark = true
            var y = w.ie.nodes[ix(x)].child
            while y != NONE {
                w.ie.stack.push(y)
                y = w.ie.nodes[ix(y)].next
            }

            k += 1
        }

        var done: [u32]
        for var i: usize = base; i < w.ie.stack.size(); ++i {
            const x = w.ie.stack[i]
            // an origin in the subtree reports through its own event: `o`
            // counts it as one, or `o`'s Created could come before it (I2)
            const root = (w.ie.nodes[ix(x)].state == PENDING && w.ie.nodes[ix(x)].origin == x)
                || (w.ie.nodes[ix(x)].state != PENDING && w.ie.nodes[ix(x)].open != 0)
            const up = w.ie.nodes[ix(x)].outer
            if (root || x == o) && up != o && (up == NONE || !w.ie.nodes[ix(up)].mark) {
                if x == o {
                    w.ie.nodes[ix(x)].outer = NONE
                } else {
                    w.ie.nodes[ix(x)].outer = o
                    w.ie.nodes[ix(o)].open += 1
                }

                if up != NONE {
                    w.ie.nodes[ix(up)].open -= 1
                    if w.ie.nodes[ix(up)].open == 0 {
                        done.push(up)
                    }
                }
            }

            const old = w.ie.nodes[ix(x)].origin
            if w.ie.nodes[ix(x)].state != PENDING
                || old == o
                || (old != NONE && w.ie.nodes[ix(old)].mark) {
                continue
            }

            w.ie.nodes[ix(x)].origin = o
            w.ie.nodes[ix(o)].open += 1
            if old != NONE {
                w.ie.nodes[ix(old)].open -= 1
                if w.ie.nodes[ix(old)].open == 0 {
                    done.push(old)
                }
            }
        }

        for var i: usize = base; i < w.ie.stack.size(); ++i {
            w.ie.nodes[ix(w.ie.stack[i])].mark = false
        }

        w.ie.stack.truncate(base)
        if o == c {
            lx_pend(&w, c, c)
        }

        for var i: usize = 0; i < done.size(); ++i {
            if w.ie.nodes[ix(done[i])].state != FREE && w.ie.nodes[ix(done[i])].open == 0 {
                lx_deliver(&w, &out, done[i])
            }
        }
    }

    // One node `o` waited for is done: `o`'s event is delivered when it was
    // the last.
    priv fn lx_release(@inout w: Watcher, @inout out: Batch, o: u32) unsafe {
        w.ie.nodes[ix(o)].open -= 1
        if w.ie.nodes[ix(o)].open == 0
            && !w.ie.nodes[ix(o)].dying
            && w.ie.nodes[ix(o)].state != FREE {
            lx_deliver(&w, &out, o)
        }
    }

    // `n` is covered: its origin's event is delivered when it was the last.
    priv fn lx_settle(@inout w: Watcher, @inout out: Batch, n: u32) unsafe {
        const o = w.ie.nodes[ix(n)].origin
        w.ie.nodes[ix(n)].origin = NONE
        if w.ie.nodes[ix(n)].state == PENDING {
            w.ie.nodes[ix(n)].state = COVERED
        }

        if o != NONE {
            lx_release(&w, &out, o)
        }
    }

    // Whether an event at `n` is held back: `n` or a directory above it
    // waits for its cover, or moved away with its rename unmatched.
    priv fn lx_quiet(const w: Watcher, n: u32) -> bool {
        var x = n
        while x != NONE {
            if w.ie.nodes[ix(x)].state == PENDING
                || w.ie.nodes[ix(x)].held
                || w.ie.nodes[ix(x)].open != 0 {
                return true
            }

            x = w.ie.nodes[ix(x)].parent
        }

        return false
    }

    // The origin a directory appearing under `n` reports through: the
    // nearest one above it that still waits, or null.
    priv fn lx_origin_above(const w: Watcher, n: u32) -> u32 {
        var x = n
        while x != NONE {
            if w.ie.nodes[ix(x)].state == PENDING {
                return w.ie.nodes[ix(x)].origin
            }

            if w.ie.nodes[ix(x)].open != 0 {
                return x
            }

            x = w.ie.nodes[ix(x)].parent
        }

        return NONE
    }

    // Every node under origin `o` is covered: `Created(o)` or `Rescan(o)`,
    // then the rescans of directories it could not read. An origin under
    // another that still waits reports through that one.
    priv fn lx_deliver(@inout w: Watcher, @inout out: Batch, o: u32) unsafe {
        const wi     = ix(w.ie.nodes[ix(o)].watch)
        const rescan = w.ie.nodes[ix(o)].rescan
        const up     = w.ie.nodes[ix(o)].outer
        w.ie.nodes[ix(o)].rescan = false
        w.ie.nodes[ix(o)].relist = false
        w.ie.nodes[ix(o)].outer  = NONE
        if !w.ws[wi].live {
            return
        }

        const parent = w.ie.nodes[ix(o)].parent
        if parent == NONE || !lx_quiet(w, parent) {
            if rescan {
                lx_emit(&w, &out, K_RESCAN, wi, o, b"", null)
            } else if parent != NONE {
                lx_emit(&w, &out, K_CREATED, wi, o, b"", FileType::Dir)
            }
        }

        var k: usize = 0
        while k + 1 < w.ie.unread.size() {
            if w.ie.unread[k] == o && up != NONE {
                // the outer origin's event covers it: its rescans wait with it
                w.ie.unread[k] = up
                k += 2
            } else if w.ie.unread[k] == o {
                const d = w.ie.unread[k + 1]
                w.ie.unread[k]     = w.ie.unread[w.ie.unread.size() - 2]
                w.ie.unread[k + 1] = w.ie.unread[w.ie.unread.size() - 1]
                w.ie.unread.pop()
                w.ie.unread.pop()
                if w.ie.nodes[ix(d)].state != FREE && w.ws[ix(w.ie.nodes[ix(d)].watch)].live {
                    lx_emit(&w, &out, K_RESCAN, wi, d, b"", null)
                }
            } else {
                k += 2
            }
        }

        if up != NONE {
            lx_release(&w, &out, up)
        }
    }

    priv fn lx_forget_unread(@inout w: Watcher, n: u32) {
        var k: usize = 0
        while k + 1 < w.ie.unread.size() {
            if w.ie.unread[k] == n || w.ie.unread[k + 1] == n {
                w.ie.unread[k]     = w.ie.unread[w.ie.unread.size() - 2]
                w.ie.unread[k + 1] = w.ie.unread[w.ie.unread.size() - 1]
                w.ie.unread.pop()
                w.ie.unread.pop()
            } else {
                k += 2
            }
        }
    }

    // Covers pending directories until the queue is empty or the budget
    // is spent.
    priv fn lx_walk(@inout w: Watcher, @inout out: Batch, dirs: usize, ents: usize) unsafe {
        w.ie.walk.start()
        loop {
            const x = w.ie.walk.next(dirs, ents)
            if x == NONE {
                break
            }

            if w.ie.nodes[ix(x)].state == PENDING {
                w.ie.walk.listed(lx_cover(&w, &out, x))
            }
        }

        w.ie.walk.end()
    }

    // A directory `n` cannot read: it stays uncovered, and its parent gets
    // one Rescan when its origin reports.
    priv fn lx_unreadable(@inout w: Watcher, @inout out: Batch, n: u32) unsafe {
        const o      = w.ie.nodes[ix(n)].origin
        const parent = w.ie.nodes[ix(n)].parent
        w.ie.unread.push(o)
        w.ie.unread.push(if parent == NONE => n else => parent)
        lx_settle(&w, &out, n)
    }

    // Watches and lists the pending directory `n`; each directory found in
    // it is pending too. The watch comes before the listing, so a change
    // made after the listing has an event (the cover-before-deliver step).
    // Returns the entries listed.
    priv fn lx_cover(@inout w: Watcher, @inout out: Batch, n: u32) unsafe -> usize {
        const wi = ix(w.ie.nodes[ix(n)].watch)
        const o  = w.ie.nodes[ix(n)].origin
        const rescan = o != NONE && (w.ie.nodes[ix(o)].rescan || w.ie.nodes[ix(o)].relist)
        const fd = lx_open(
            &w,
            n,
            posix_fcntl::O_RDONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_NOFOLLOW | posix_fcntl::O_CLOEXEC,
        )

        if fd < 0 {
            const code = -fd
            match code {
                case MOVED {
                    stop_watch(
                        &w,
                        &out,
                        wi,
                        IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT },
                    )
                } case posix_errno::EACCES {
                    lx_unreadable(&w, &out, n)
                } case posix_errno::ENOENT,
                     posix_errno::ENOTDIR,
                     posix_errno::ELOOP,
                     posix_errno::ESTALE {
                    // gone or replaced: its own record says so, or has
                    if w.ie.nodes[ix(n)].parent == NONE {
                        stop_watch(
                            &w,
                            &out,
                            wi,
                            IoError { kind: ErrorKind::NotFound, code: code },
                        )
                    } else {
                        lx_drop(&w, &out, n)
                    }
                } default {
                    stop_watch(&w, &out, wi, io_error(code))
                }
            }

            return 0
        }

        var st: posix_types::Stat
        posix_libc::fstat(fd, unsafe &st)
        const dev = st.st_dev
        const ino = st.st_ino
        if w.ie.nodes[ix(n)].wd == -1
            || w.ie.nodes[ix(n)].ino != ino
            || w.ie.nodes[ix(n)].dev != dev {
            lx_unlink_wd(&w, n)
            const code = lx_add_watch(&w, n, fd, lx_mask(w, wi, DIR))
            if code != 0 {
                ino_close(fd)
                match code {
                    case posix_errno::EACCES {
                        lx_unreadable(&w, &out, n)
                    } case posix_errno::ENOSPC {
                        stop_watch(&w, &out, wi, limit_error(code))
                    } default {
                        stop_watch(&w, &out, wi, io_error(code))
                    }
                }

                return 0
            }
        }

        w.ie.nodes[ix(n)].dev = dev
        w.ie.nodes[ix(n)].ino = ino
        if w.ws[wi].scope != Scope::Tree {
            ino_close(fd)
            lx_settle(&w, &out, n)
            return 0
        }

        if rescan {
            var c = w.ie.nodes[ix(n)].child
            while c != NONE {
                w.ie.nodes[ix(c)].seen = false
                c                      = w.ie.nodes[ix(c)].next
            }
        }

        var listed: usize = 0
        var failed: bool  = false
        try {
            var r = fs::DirReader::from_fd(fd)
            for ent in r {
                listed += 1
                var dir = false
                if ent.file_type != null {
                    dir = ent.file_type == FileType::Dir
                } else {
                    var s: posix_types::Stat
                    var cp                   = CPath(ent.name)
                    if posix_libc::fstatat(
                        fd,
                        unsafe cp.c_ptr(),
                        unsafe &s,
                        posix_fcntl::AT_SYMLINK_NOFOLLOW,
                    ) == 0 {
                        dir = (s.st_mode & posix_misc::S_IFMT) == posix_misc::S_IFDIR
                    }
                }

                if !dir {
                    continue
                }

                const name = ent.name.bytes()
                const c    = lx_child(w, n, name)
                if c != NONE {
                    if rescan {
                        w.ie.nodes[ix(c)].seen = true
                        lx_pend(&w, c, o)
                    }

                    continue
                }

                if !w.ws[wi].live {
                    break
                }

                if w.limits.max_nodes != 0 && w.ie.count >= w.limits.max_nodes {
                    stop_watch(&w, &out, wi, limit_error(0))
                    break
                }

                const k = lx_new(&w, wi, n, name, DIR)
                w.ie.nodes[ix(k)].seen = true
                lx_pend(&w, k, o)
            }
        } catch e: PermissionDenied {
            failed = true
        } catch e {
            // a listing that failed partway (EIO, out of memory) leaves the
            // node waiting: the walk lists it again, and gives up after a
            // few tries with the watch's end, never with a gap
            failed = true
            if w.ws[wi].live && w.ie.nodes[ix(n)].state == PENDING {
                w.ie.nodes[ix(n)].tries += 1
                if w.ie.nodes[ix(n)].tries < LIST_TRIES {
                    w.ie.walk.push(n)
                    return listed
                }

                stop_watch(
                    &w,
                    &out,
                    wi,
                    IoError { kind: ErrorKind::Other, code: 0 },
                )

                return listed
            }
        }

        if !w.ws[wi].live || w.ie.nodes[ix(n)].state == FREE {
            return listed
        }

        if rescan && !failed {
            var c = w.ie.nodes[ix(n)].child
            while c != NONE {
                const next = w.ie.nodes[ix(c)].next
                if !w.ie.nodes[ix(c)].seen {
                    lx_drop(&w, &out, c)
                }

                c = next
            }
        }

        if failed {
            lx_unreadable(&w, &out, n)
        } else {
            lx_settle(&w, &out, n)
        }

        return listed
    }

    // The inotify mask of a node of watch `wi`.
    priv fn lx_mask(const w: Watcher, wi: usize, kind: u8) -> u32 {
        const what = w.ws[wi].what
        if kind == ENTRY {
            var m = ino_k::IN_MASK_ADD | ino_k::IN_EXCL_UNLINK
            if what.content {
                m = m | ino_k::IN_MODIFY
            }

            if what.metadata {
                m = m | ino_k::IN_ATTRIB
            }

            return m
        }

        var m = ino_k::IN_CREATE | ino_k::IN_DELETE | ino_k::IN_MOVED_FROM | ino_k::IN_MOVED_TO | ino_k::IN_DELETE_SELF | ino_k::IN_MOVE_SELF | ino_k::IN_ONLYDIR | ino_k::IN_EXCL_UNLINK | ino_k::IN_MASK_ADD
        if w.ws[wi].scope != Scope::Entry {
            if what.content {
                m = m | ino_k::IN_MODIFY
            }

            if what.metadata {
                m = m | ino_k::IN_ATTRIB
            }
        }

        return m
    }

    // Adds the inotify watch of `n` through its open descriptor `fd`:
    // /proc/self/fd names the inode the descriptor holds, so a rename or a
    // link swapped in after the open cannot move the watch. Without /proc,
    // by the path, which cannot follow a link at its last name. 0, or the
    // errno.
    priv fn lx_add_watch(@inout w: Watcher, n: u32, fd: i32, mask: u32) unsafe -> i32 {
        var r:      isize = 0
        var by_path       = true
        eval if defined!(__FreeBSD__) {
            // no /proc/self/fd: a directory is named by its descriptor and
            // ".", an entry by its path
            if w.ie.nodes[ix(n)].kind != ENTRY {
                by_path = false
                w.ie.text.clear()
                w.ie.text.push(0x2E)
                w.ie.text.push(0)
                r = ino_add_at(
                    w.ie.ifd,
                    fd,
                    unsafe (&w.ie.text[0] as unsafe *u8 as unsafe *const c_char),
                    mask,
                )
            }
        } else {
            if w.ie.proc {
                w.ie.text.clear()
                const pre = b"/proc/self/fd/"
                for var i: usize = 0; i < pre.size(); ++i {
                    w.ie.text.push(pre[i])
                }

                lx_put_dec(&w.ie.text, fd as u32)
                w.ie.text.push(0)
                r = ino_add(
                    w.ie.ifd,
                    unsafe (&w.ie.text[0] as unsafe *u8 as unsafe *const c_char),
                    mask,
                )

                if r == -(posix_errno::ENOENT as isize) {
                    w.ie.proc = false
                } else {
                    by_path = false
                }
            }
        }

        if by_path {
            lx_abs_path(&w, n)
            w.ie.text.push(0)
            var m = mask | ino_k::IN_DONT_FOLLOW
            r = ino_add(
                w.ie.ifd,
                unsafe (&w.ie.text[0] as unsafe *u8 as unsafe *const c_char),
                m,
            )
        }

        if (r as usize) >= cold::ERR_MIN {
            return (-r) as i32
        }

        if w.ie.nodes[ix(n)].wd != (r as i32) {
            lx_link_wd(&w, n, r as i32)
        }

        return 0
    }

    priv fn lx_put_dec(@inout out: [u8], v: u32) {
        var digits: [u8; 10]
        var k:      usize    = 0
        var x                = v
        loop {
            digits[k] = 0x30 + (x % 10) as u8
            k += 1
            x = x / 10
            if x == 0 {
                break
            }
        }

        while k > 0 {
            k -= 1
            out.push(digits[k])
        }
    }

    // The anchor's path and the names down to `n` (an entry node: its
    // name in the anchor), into `w.ie.text`, unterminated.
    priv fn lx_abs_path(@inout w: Watcher, n: u32) {
        const wi = ix(w.ie.nodes[ix(n)].watch)
        w.ie.text.clear()
        for var i: usize = 0; i < w.ws[wi].path.size(); ++i {
            w.ie.text.push(w.ws[wi].path[i])
        }

        w.ie.pathv.clear()
        var x = n
        while x != NONE && w.ie.nodes[ix(x)].parent != NONE {
            w.ie.pathv.push(x)
            x = w.ie.nodes[ix(x)].parent
        }

        if w.ie.nodes[ix(n)].kind == ENTRY {
            w.ie.text.push(0x2F)
            for var i: usize = 0; i < w.ws[wi].name.size(); ++i {
                w.ie.text.push(w.ws[wi].name[i])
            }

            return
        }

        var k = w.ie.pathv.size()
        while k > 0 {
            k -= 1
            w.ie.text.push(0x2F)
            const y = ix(w.ie.pathv[k])
            for var i: usize = 0; i < w.ie.nodes[y].name.size(); ++i {
                w.ie.text.push(w.ie.nodes[y].name[i])
            }
        }
    }

    // Opens node `n` with `flags`, one name at a time from the anchor's
    // descriptor and never following a link, each directory checked against
    // the device and inode its node recorded. The descriptor, or -errno.
    priv fn lx_open(@inout w: Watcher, n: u32, flags: i32) unsafe -> i32 {
        const wi = ix(w.ie.nodes[ix(n)].watch)
        w.ie.chain.clear()
        var x = n
        while x != NONE {
            w.ie.chain.push(x)
            x = w.ie.nodes[ix(x)].parent
        }

        if w.ie.nodes[ix(n)].kind == ENTRY {
            // an entry is opened in its anchor, the watch's root
            w.ie.chain.clear()
            w.ie.chain.push(n)
            w.ie.chain.push(w.ws[wi].root)
        }

        const step = posix_fcntl::O_DIRECTORY | posix_fcntl::O_NOFOLLOW | posix_fcntl::O_CLOEXEC | ino_fcntl::O_PATH
        var   k          = w.ie.chain.size() - 1
        const root       = w.ie.chain[k]
        var   fd:  isize = 0
        // by the anchor's path, never a held descriptor: a directory above it
        // renamed leaves the watch unable to reach it, which ends the watch
        w.ie.text.clear()
        for var i: usize = 0; i < w.ws[wi].path.size(); ++i {
            w.ie.text.push(w.ws[wi].path[i])
        }

        w.ie.text.push(0)
        fd = ino_openat(
            posix_fcntl::AT_FDCWD,
            unsafe (&w.ie.text[0] as unsafe *u8 as unsafe *const c_char),
            if k == 0 => flags else => step,
        )

        if (fd as usize) >= cold::ERR_MIN {
            const code = (-fd) as i32
            return if code == posix_errno::ENOENT || code == posix_errno::ENOTDIR => -MOVED
                   else => -code
        }

        if w.ie.nodes[ix(root)].ino != 0
            && !lx_same(
                fd as i32,
                w.ie.nodes[ix(root)].dev,
                w.ie.nodes[ix(root)].ino,
            ) {
            ino_close(fd as i32)
            return -MOVED
        }

        while k > 0 {
            k -= 1
            const y = w.ie.chain[k]
            w.ie.text.clear()
            if w.ie.nodes[ix(y)].kind == ENTRY {
                for var i: usize = 0; i < w.ws[wi].name.size(); ++i {
                    w.ie.text.push(w.ws[wi].name[i])
                }
            } else {
                for var i: usize = 0; i < w.ie.nodes[ix(y)].name.size(); ++i {
                    w.ie.text.push(w.ie.nodes[ix(y)].name[i])
                }
            }

            w.ie.text.push(0)
            const nfd = ino_openat(
                fd as i32,
                unsafe (&w.ie.text[0] as unsafe *u8 as unsafe *const c_char),
                if k == 0 => flags else => step,
            )

            ino_close(fd as i32)
            if (nfd as usize) >= cold::ERR_MIN {
                return (nfd as i32)
            }

            fd = nfd
            // a directory above `n` replaced since it was covered: its own event says so
            if k != 0
                && w.ie.nodes[ix(y)].ino != 0
                && !lx_same(
                    fd as i32,
                    w.ie.nodes[ix(y)].dev,
                    w.ie.nodes[ix(y)].ino,
                ) {
                ino_close(fd as i32)
                return -posix_errno::ENOENT
            }
        }

        return fd as i32
    }

    priv fn lx_same(fd: i32, dev: u64, ino: u64) unsafe -> bool {
        var st: posix_types::Stat
        if posix_libc::fstat(fd, unsafe &st) != 0 {
            return true
        }

        return st.st_dev == dev && st.st_ino == ino
    }

    // --- events ---

    priv fn lx_emit(@inout w:   Watcher,
                    @inout out: Batch,
                    kind:       u8,
                    wi:         usize,
                    n:          u32,
                    name:       [const u8;],
                    ty:         FileType?) {
        if !w.ws[wi].live {
            return
        }

        const a = out.mark()
        if w.ws[wi].scope != Scope::Entry {
            put_path(&w, &out, n, name)
        }

        out.push(kind, w.ws[wi].id, ty, a, a)
    }

    priv fn lx_emit_rename(@inout w:   Watcher,
                           @inout out: Batch,
                           wi:         usize,
                           from:       u32,
                           fname:      [const u8;],
                           to:         u32,
                           tname:      [const u8;],
                           ty:         FileType?) {
        if !w.ws[wi].live {
            return
        }

        const a = out.mark()
        put_path(&w, &out, from, fname)
        const b = out.mark()
        put_path(&w, &out, to, tname)
        out.push(K_RENAMED, w.ws[wi].id, ty, a, b)
    }

    // Handles the records of `n` bytes at `base` from `w.ie.at`, until the
    // batch's text passes `cap`.
    priv fn lx_parse_from(@inout w:   Watcher,
                          @inout out: Batch,
                          base:       unsafe *u8,
                          n:          usize,
                          cap:        usize) unsafe {
        while w.ie.at + 16 <= n && out.text_size() < cap {
            const unsafe *h     = (base + w.ie.at) as unsafe *const ino_types::InotifyEventHead
            const        wd     = h->wd
            const        mask   = h->mask
            const        cookie = h->cookie
            const        len    = h->len as usize
            var          name   = bytes_at(base + w.ie.at + 16, len)
            var          end    = 0 as usize
            while end < len && name[end] != 0 {
                end += 1
            }

            name = name[0..end]
            w.ie.at += 16 + len
            lx_record(&w, &out, wd, mask, cookie, name)
        }
    }

    // Test builds: every record of `n` bytes at `base`.
    priv fn lx_parse(@inout w: Watcher, @inout out: Batch, base: unsafe *u8, n: usize) unsafe {
        const at  = w.ie.at
        const end = w.ie.end
        w.ie.at = 0
        lx_parse_from(&w, &out, base, n, 0xFFFFFFFF)
        w.ie.at  = at
        w.ie.end = end
        out.take_from(&w.late)
    }

    priv fn lx_record(@inout w:   Watcher,
                      @inout out: Batch,
                      wd:         i32,
                      mask:       u32,
                      cookie:     u32,
                      name:       [const u8;]) unsafe {
        if wd == -1 {
            if (mask & ino_k::IN_Q_OVERFLOW) != 0 {
                lx_overflow(&w, &out)
            }

            return
        }

        const at? = w.ie.wds.first(wd as u64)
        if at == null {
            // a descriptor never added, or whose IN_IGNORED was read: stale
            return
        }

        if (mask & ino_k::IN_IGNORED) != 0 {
            lx_ignored(&w, &out, wd, at)
            return
        }

        const first = w.ie.wds.val(at)
        if first == RETIRING {
            return
        }

        lx_chain(&w, first)
        if w.ie.amb.first(wd as u64) != null {
            // either watch's record: what it says is lost, so it widens to a rescan
            for var k: usize = 0; k < w.ie.copy.size(); ++k {
                const x  = w.ie.copy[k]
                const wi = ix(w.ie.nodes[ix(x)].watch)
                if w.ws[wi].live {
                    lx_emit(&w, &out, K_RESCAN, wi, x, b"", null)
                }
            }

            return
        }

        if name.size() != 0 && (mask & (ino_k::IN_MOVED_FROM | ino_k::IN_MOVED_TO)) != 0 {
            lx_move(&w, &out, wd, mask, cookie, name)
            return
        }

        // a held half with this name in this directory goes first, so the
        // events about the name stay in order
        if name.size() != 0 {
            flush_held(&w, &out, wd as u32, name)
            lx_chain(&w, first)
        }

        for var k: usize = 0; k < w.ie.copy.size(); ++k {
            const x = w.ie.copy[k]
            if w.ie.nodes[ix(x)].state != FREE && w.ie.nodes[ix(x)].wd == wd {
                lx_node_event(&w, &out, x, mask, name)
            }
        }
    }

    // The nodes that hold the descriptor whose first node is `first`, into
    // `w.ie.copy`: handling one may free another.
    priv fn lx_chain(@inout w: Watcher, first: u32) {
        w.ie.copy.clear()
        var x = first
        while x != NONE && x != RETIRING {
            w.ie.copy.push(x)
            x = w.ie.nodes[ix(x)].same
        }
    }

    // The kernel ended the watch `wd`: removed by sys, or its directory
    // was deleted or unmounted. An anchor that went ends its watch.
    priv fn lx_ignored(@inout w: Watcher, @inout out: Batch, wd: i32, at: usize) unsafe {
        if w.ie.amb.first(wd as u64) != null {
            // the old watch's: the descriptor is the new watch's alone from here
            w.ie.amb.remove(wd as u64, 0)
            return
        }

        const first = w.ie.wds.val(at)
        w.ie.wds.remove_at(at)
        if first == RETIRING {
            return
        }

        lx_chain(&w, first)
        for var k: usize = 0; k < w.ie.copy.size(); ++k {
            const x = w.ie.copy[k]
            w.ie.nodes[ix(x)].wd   = -1
            w.ie.nodes[ix(x)].same = NONE
        }

        for var k: usize = 0; k < w.ie.copy.size(); ++k {
            const x = w.ie.copy[k]
            if w.ie.nodes[ix(x)].state == FREE {
                continue
            }

            const wi = ix(w.ie.nodes[ix(x)].watch)
            if w.ie.nodes[ix(x)].parent == NONE
                && w.ie.nodes[ix(x)].kind == DIR
                && w.ws[wi].root == x {
                stop_watch(
                    &w,
                    &out,
                    wi,
                    IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT },
                )
            }
        }
    }

    // One record of `x`'s descriptor that names no move.
    priv fn lx_node_event(@inout w:   Watcher,
                          @inout out: Batch,
                          x:          u32,
                          mask:       u32,
                          name:       [const u8;]) unsafe {
        const wi = ix(w.ie.nodes[ix(x)].watch)
        if !w.ws[wi].live {
            return
        }

        const what            = w.ws[wi].what
        const isdir           = (mask & ino_k::IN_ISDIR) != 0
        const ty:   FileType? = if isdir => FileType::Dir else => null
        if w.ie.nodes[ix(x)].kind == ENTRY {
            if name.size() != 0 {
                return
            }

            if (mask & ino_k::IN_MODIFY) != 0 && what.content {
                lx_emit(&w, &out, K_MODIFIED, wi, x, b"", null)
            } else if (mask & ino_k::IN_ATTRIB) != 0 && what.metadata {
                lx_emit(&w, &out, K_METADATA, wi, x, b"", null)
            }

            return
        }

        if name.size() == 0 {
            if (mask & (ino_k::IN_DELETE_SELF | ino_k::IN_MOVE_SELF | ino_k::IN_UNMOUNT)) != 0 {
                if w.ws[wi].root == x {
                    stop_watch(
                        &w,
                        &out,
                        wi,
                        IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT },
                    )
                }

                return
            }

            if (mask & ino_k::IN_ATTRIB) != 0
                && w.ws[wi].root == x
                && w.ws[wi].scope != Scope::Entry
                && what.metadata
                && !lx_quiet(w, x) {
                lx_emit(&w, &out, K_METADATA, wi, x, b"", null)
            }

            return
        }

        if w.ws[wi].scope == Scope::Entry {
            if !same_bytes(name, w.ws[wi].name) {
                return
            }

            if (mask & ino_k::IN_CREATE) != 0 {
                lx_entry_came(&w, &out, wi)
            } else if (mask & ino_k::IN_DELETE) != 0 {
                lx_entry_left(&w, &out, wi)
            }

            return
        }

        const quiet = lx_quiet(w, x)
        if (mask & ino_k::IN_CREATE) != 0 {
            if isdir && w.ws[wi].scope == Scope::Tree {
                lx_new_dir(&w, &out, wi, x, name, quiet)
            } else if !quiet {
                lx_emit(&w, &out, K_CREATED, wi, x, name, ty)
            }
        } else if (mask & ino_k::IN_DELETE) != 0 {
            if isdir && w.ws[wi].scope == Scope::Tree {
                lx_drop(&w, &out, lx_child(w, x, name))
            }

            if !quiet {
                lx_emit(&w, &out, K_REMOVED, wi, x, name, ty)
            }
        } else if (mask & ino_k::IN_MODIFY) != 0 {
            if what.content && !quiet {
                lx_emit(&w, &out, K_MODIFIED, wi, x, name, null)
            }
        } else if (mask & ino_k::IN_ATTRIB) != 0 {
            if what.metadata && !quiet {
                lx_emit(&w, &out, K_METADATA, wi, x, name, null)
            }
        }
    }

    // A directory `name` appeared under `x` in a `Tree`: it is covered,
    // whole, before its `Created` is delivered.
    priv fn lx_new_dir(@inout w:   Watcher,
                       @inout out: Batch,
                       wi:         usize,
                       x:          u32,
                       name:       [const u8;],
                       quiet:      bool) unsafe {
        if lx_child(w, x, name) != NONE {
            return
        }

        if w.limits.max_nodes != 0 && w.ie.count >= w.limits.max_nodes {
            stop_watch(&w, &out, wi, limit_error(0))
            return
        }

        const k = lx_new(&w, wi, x, name, DIR)
        var   o = NONE
        if quiet {
            o = lx_origin_above(w, x)
        }

        lx_pend(&w, k, if o == NONE => k else => o)
    }

    // The entry of `Entry` watch `wi` appeared: its own watch is added (on
    // the new file, when it replaced another), then `Created`.
    priv fn lx_entry_came(@inout w: Watcher, @inout out: Batch, wi: usize) unsafe {
        var ty: FileType? = null
        lx_entry_cover(&w, &out, wi, &ty)
        if w.ws[wi].live {
            lx_emit(&w, &out, K_CREATED, wi, w.ws[wi].root, b"", ty)
        }
    }

    priv fn lx_entry_left(@inout w: Watcher, @inout out: Batch, wi: usize) unsafe {
        const en = w.ws[wi].entry
        if en != NONE {
            w.ws[wi].entry = NONE
            lx_free(&w, &out, en)
        }

        lx_emit(&w, &out, K_REMOVED, wi, w.ws[wi].root, b"", null)
    }

    // Watches the file or directory an `Entry` watch names, if it is
    // there; `ty` gets its type. No node when the watch asks for neither
    // content nor metadata.
    priv fn lx_entry_cover(@inout w:   Watcher,
                           @inout out: Batch,
                           wi:         usize,
                           @inout ty:  FileType?) unsafe {
        var en = w.ws[wi].entry
        if en == NONE {
            en             = lx_new(&w, wi, NONE, b"", ENTRY)
            w.ws[wi].entry = en
        }

        const fd = lx_open(
            &w,
            en,
            ino_fcntl::O_PATH | posix_fcntl::O_NOFOLLOW | posix_fcntl::O_CLOEXEC,
        )

        if fd < 0 {
            w.ws[wi].entry = NONE
            lx_free(&w, &out, en)
            if -fd == MOVED {
                stop_watch(
                    &w,
                    &out,
                    wi,
                    IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT },
                )
            }

            return
        }

        var st: posix_types::Stat
        if posix_libc::fstat(fd, unsafe &st) == 0 {
            const m = st.st_mode & posix_misc::S_IFMT
            ty = match m {
                case posix_misc::S_IFDIR => FileType::Dir
                case posix_misc::S_IFREG => FileType::File
                case posix_misc::S_IFLNK => FileType::Symlink
                default => FileType::Other
            }

            // the same file still there: its watch stays
            if w.ie.nodes[ix(en)].wd != -1
                && w.ie.nodes[ix(en)].ino == st.st_ino
                && w.ie.nodes[ix(en)].dev == st.st_dev {
                ino_close(fd)
                return
            }

            lx_unlink_wd(&w, en)
            w.ie.nodes[ix(en)].dev = st.st_dev
            w.ie.nodes[ix(en)].ino = st.st_ino
        }

        const what = w.ws[wi].what
        if what.content || what.metadata {
            const code = lx_add_watch(&w, en, fd, lx_mask(w, wi, ENTRY))
            if code == posix_errno::ENOSPC {
                stop_watch(&w, &out, wi, limit_error(code))
            }
        }

        ino_close(fd)
    }

    // --- renames ---

    priv fn lx_move(@inout w:   Watcher,
                    @inout out: Batch,
                    wd:         i32,
                    mask:       u32,
                    cookie:     u32,
                    name:       [const u8;]) unsafe {
        const isdir = (mask & ino_k::IN_ISDIR) != 0
        // an older half about this name goes first
        if (mask & ino_k::IN_MOVED_TO) != 0 {
            const mine? = w.pairs.find(cookie)
            for var k: usize = 0; k < PAIR_SLOTS; ++k {
                if (mine == null || mine != k)
                    && w.pairs.used(k)
                    && w.pairs.a(k) == wd as u32
                    && same_bytes(w.pairs.name(k), name) {
                    lx_flush_slot(&w, &out, k)
                }
            }
        } else {
            flush_held(&w, &out, wd as u32, name)
        }

        if (mask & ino_k::IN_MOVED_FROM) != 0 {
            var s = w.pairs.free() ?? PAIR_SLOTS
            if s == PAIR_SLOTS {
                s = w.pairs.oldest() ?? 0
                lx_flush_slot(&w, &out, s)
            }

            w.pairs.hold(
                s,
                cookie,
                wd as u32,
                isdir as u32,
                name,
                lx_now() + PAIR_WINDOW,
            )

            // what is under a moved directory waits with it
            if isdir {
                const first? = w.ie.wds.get(wd as u64)
                if first != null {
                    lx_chain(&w, first)
                    for var k: usize = 0; k < w.ie.copy.size(); ++k {
                        const c = lx_child(w, w.ie.copy[k], name)
                        if c != NONE {
                            w.ie.nodes[ix(c)].held = true
                        }
                    }
                }
            }

            return
        }

        var s? = w.pairs.find(cookie)
        // a partner later than the window: the half went out alone already
        if s != null && w.pairs.expired(lx_now()) == s {
            lx_flush_slot(&w, &out, s)
            s = null
        }

        if s == null {
            lx_resolve(&w, &out, -1, b"", wd, name, isdir)
            return
        }

        const fwd = w.pairs.a(s) as i32
        w.ie.nm.clear()
        const held = w.pairs.name(s)
        for var i: usize = 0; i < held.size(); ++i {
            w.ie.nm.push(held[i])
        }

        w.pairs.release(s)
        var from: [u8] = w.ie.nm
        w.ie.nm = []
        lx_resolve(&w, &out, fwd, from, wd, name, isdir)
        w.ie.nm = from
    }

    // A held half delivered alone: its partner did not come in time, or
    // its slot is needed.
    priv fn lx_flush_slot(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        const fwd        = w.pairs.a(s) as i32
        const isdir      = w.pairs.b(s) != 0
        var   from: [u8] = []
        const held       = w.pairs.name(s)
        for var i: usize = 0; i < held.size(); ++i {
            from.push(held[i])
        }

        w.pairs.release(s)
        lx_resolve(&w, &out, fwd, from, -1, b"", isdir)
    }

    // flush_held's hooks: a half belongs to its directory's descriptor
    priv fn ie_half_owner(const w: Watcher, s: usize) -> u32 {
        return w.pairs.a(s)
    }

    priv fn ie_flush_half(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        lx_flush_slot(&w, &out, s)
    }

    priv fn lx_expire(@inout w: Watcher, @inout out: Batch) unsafe {
        const now = lx_now()
        loop {
            const s? = w.pairs.expired(now)
            if s == null {
                return
            }

            lx_flush_slot(&w, &out, s)
        }
    }

    // The node of watch `wi` among the nodes of descriptor `wd`, or NONE.
    priv fn lx_node_of(const w: Watcher, wd: i32, wi: usize) -> u32 {
        if wd == -1 {
            return NONE
        }

        var x = w.ie.wds.get(wd as u64) ?? NONE
        while x != NONE && x != RETIRING {
            if ix(w.ie.nodes[ix(x)].watch) == wi && w.ie.nodes[ix(x)].kind == DIR {
                return x
            }

            x = w.ie.nodes[ix(x)].same
        }

        return NONE
    }

    // One rename: `fname` in directory `fwd` to `tname` in `twd`; either
    // side -1 when it is outside every watch (or its half was not seen).
    // Each watch with a node on either side reports what it saw.
    priv fn lx_resolve(@inout w:   Watcher,
                       @inout out: Batch,
                       fwd:        i32,
                       fname:      [const u8;],
                       twd:        i32,
                       tname:      [const u8;],
                       isdir:      bool) unsafe {
        const ty: FileType? = if isdir => FileType::Dir else => null
        for var wi: usize = 0; wi < w.ws.size(); ++wi {
            if !w.ws[wi].live {
                continue
            }

            const fr = lx_node_of(w, fwd, wi)
            const tr = lx_node_of(w, twd, wi)
            if fr == NONE && tr == NONE {
                continue
            }

            if w.ws[wi].scope == Scope::Entry {
                const left = fr != NONE && same_bytes(fname, w.ws[wi].name)
                const came = tr != NONE && same_bytes(tname, w.ws[wi].name)
                if came {
                    lx_entry_came(&w, &out, wi)
                } else if left {
                    lx_entry_left(&w, &out, wi)
                }

                continue
            }

            const tree = w.ws[wi].scope == Scope::Tree
            if fr != NONE && tr != NONE {
                const qf = lx_quiet(w, fr)
                const qt = lx_quiet(w, tr)
                if isdir && tree {
                    const c   = lx_child(w, fr, fname)
                    const old = lx_child(w, tr, tname)
                    if old != NONE && old != c {
                        lx_drop(&w, &out, old)
                    }

                    if c == NONE {
                        lx_new_dir(&w, &out, wi, tr, tname, qt)
                        continue
                    }

                    w.ie.nodes[ix(c)].held = false
                    lx_relink(&w, c, tr, tname)
                    if qf && !qt {
                        // events under it were held back: listed again, all
                        // of it, then reported as if it came
                        w.ie.nodes[ix(c)].rescan = false
                        w.ie.nodes[ix(c)].relist = true
                        lx_reorigin(&w, &out, c, c)
                        continue
                    }

                    if qt {
                        // what waits under it now reports through the origin above
                        const up = lx_origin_above(w, tr)
                        lx_reorigin(&w, &out, c, if up == NONE => c else => up)
                    }
                }

                if !qf && !qt {
                    lx_emit_rename(&w, &out, wi, fr, fname, tr, tname, ty)
                } else if !qf {
                    lx_emit(&w, &out, K_REMOVED, wi, fr, fname, ty)
                } else if !qt {
                    lx_emit(&w, &out, K_CREATED, wi, tr, tname, ty)
                }
            } else if fr != NONE {
                if isdir && tree {
                    lx_drop(&w, &out, lx_child(w, fr, fname))
                }

                if !lx_quiet(w, fr) {
                    lx_emit(&w, &out, K_REMOVED, wi, fr, fname, ty)
                }
            } else {
                if isdir && tree {
                    lx_new_dir(&w, &out, wi, tr, tname, lx_quiet(w, tr))
                } else if !lx_quiet(w, tr) {
                    lx_emit(&w, &out, K_CREATED, wi, tr, tname, ty)
                }
            }
        }
    }

    // --- overflow ---

    // inotify dropped records: every watch is listed again from its root
    // and reports `Rescan("")` once covered.
    priv fn lx_overflow(@inout w: Watcher, @inout out: Batch) unsafe {
        w.pairs.clear()
        for var i: usize = 0; i < w.ie.nodes.size(); ++i {
            w.ie.nodes[i].held = false
        }

        for var wi: usize = 0; wi < w.ws.size(); ++wi {
            if !w.ws[wi].live {
                continue
            }

            const r = w.ws[wi].root
            match w.ws[wi].scope {
                case Scope::Entry {
                    var ty: FileType? = null
                    lx_entry_cover(&w, &out, wi, &ty)
                    if w.ws[wi].live {
                        lx_emit(&w, &out, K_RESCAN, wi, r, b"", null)
                    }
                } case Scope::Children {
                    lx_emit(&w, &out, K_RESCAN, wi, r, b"", null)
                } case Scope::Tree {
                    w.ie.nodes[ix(r)].rescan = true
                    if w.ie.nodes[ix(r)].state != PENDING {
                        lx_pend(&w, r, r)
                    } else {
                        // a walk under way restarts from the root
                        w.ie.walk.push(r)
                    }
                }
            }
        }
    }

    // --- add ---

    priv fn ie_add(@inout w: Watcher, @inout p: Poller, wi: usize, path: OsStr) unsafe panic(FsError!) {
        const scope  = w.ws[wi].scope
        var   anchor = OsString()
        if scope == Scope::Entry {
            anchor = entry_anchor(&w, wi, path)
        } else {
            anchor = fs::canonicalize(path)
        }

        const ab = anchor.bytes()
        for var k: usize = 0; k < ab.size(); ++k {
            w.ws[wi].path.push(ab[k])
        }

        // the anchor: a directory, opened by its resolved path only to add the
        // watch; no descriptor stays open, so its file system can unmount
        var cp = CPath(anchor.as_os_str())
        const fd = ino_openat(
            posix_fcntl::AT_FDCWD,
            unsafe cp.c_ptr(),
            ino_fcntl::O_PATH | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC,
        )

        if (fd as usize) >= cold::ERR_MIN {
            cold::fs_neg(fd)
        }

        const root = lx_new(&w, wi, NONE, b"", DIR)
        w.ws[wi].root = root
        const code = lx_add_watch(&w, root, fd as i32, lx_mask(w, wi, DIR))
        var st: posix_types::Stat
        posix_libc::fstat(fd as i32, unsafe &st)
        if code != 0 {
            w.ws[wi].root = NONE
            ino_close(fd as i32)
            lx_free(&w, &w.late, root)
            if code == posix_errno::ENOSPC {
                panic limit_error(code)
            }

            cold::fail_fs(code)
        }

        w.ie.nodes[ix(root)].dev = st.st_dev
        w.ie.nodes[ix(root)].ino = st.st_ino
        ino_close(fd as i32)
        match scope {
            case Scope::Tree {
                // the whole tree is covered before add returns
                lx_pend(&w, root, root)
                while w.ie.walk.waiting() {
                    lx_walk(&w, &w.late, 0xFFFFFFFF, 0xFFFFFFFF)
                }
            } case Scope::Entry {
                var ty: FileType? = null
                lx_entry_cover(&w, &w.late, wi, &ty)
            }
            default { }
        }

        if w.add_err != null {
            const e = w.add_err ?? limit_error(0)
            w.ws[wi].live = false
            ie_drop(&w, wi)
            panic e
        }

        lx_rearm(&w)
    }
}

// Linux has no other engine
eval if defined!(__linux__) {
    priv fn os_open(@inout w: Watcher, @inout p: Poller) unsafe panic(SpawnError!) {
        ie_open(&w, &p)
    }

    priv fn os_add(@inout w: Watcher, @inout p: Poller, wi: usize, path: OsStr) unsafe panic(FsError!) {
        ie_add(&w, &p, wi, path)
    }

    priv fn os_remove(@inout w: Watcher, @inout p: Poller, wi: usize) unsafe {
        ie_remove(&w, &p, wi)
    }

    priv fn os_take(@inout w:   Watcher,
                    @inout p:   Poller,
                    c:          Completion,
                    @inout out: Batch) unsafe -> bool {
        return ie_take(&w, &p, c, &out)
    }

    priv fn os_close(@inout w: Watcher, @inout p: Poller) unsafe {
        ie_close(&w, &p)
    }

    priv fn os_drop(@inout w: Watcher, wi: usize) {
        ie_drop(&w, wi)
    }

    priv fn os_released(const w: Watcher, wi: usize) -> bool {
        return ie_released(w, wi)
    }

    priv fn os_half_owner(const w: Watcher, s: usize) -> u32 {
        return ie_half_owner(w, s)
    }

    priv fn os_flush_half(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        ie_flush_half(&w, &out, s)
    }
}

// --- Windows: ReadDirectoryChangesExW on the completion port -----------------

eval if defined!(_WIN32) && !defined!(__UEFI__) {
    // what one directory handle of a watch is for
    priv eval MAIN: u8 = 0 // names, and content when asked: the anchor, recursive for `Tree`
    priv eval META: u8 = 1 // the metadata filters alone, for telling `Metadata` from `Modified`
    priv eval UP:   u8 = 2 // the anchor's parent: the anchor's own removal, rename and metadata

    // One directory handle and its operation. On the heap, so it stays in
    // place while the OS may write its buffer.
    prot class Root {
        pub var src:     poll::Source
        pub var rec:     poll::Op
        pub var h:       isize        = -1
        pub var buf:     [u8]
        pub var watch:   usize        = 0
        pub var role:    u8           = MAIN
        pub var filter:  u32          = 0
        pub var subtree: bool         = false
        pub var ex:      bool         = false // extended records
        pub var flight:  bool         = false
        pub var dead:    bool         = false // its watch ended: freed when its operation is taken
        pub var has_old: bool         = false // a RENAMED_OLD_NAME was the last record of the last completion
        pub var old:     [u8] // its path
        pub var name:    [u16] // UP: the anchor's name in its parent
        pub var dir:     [u8] // the directory the handle is on

        pub fn Root(self) { }

        @copy fn Root(self, const other: Self) = delete
        @move fn Root(self, other: Self) = delete
    }

    prot class Engine {
        pub var roots: [unsafe *Root]
        pub var kill:  [unsafe *Root] // ended inside a take: cancelled at its end
        pub var wide:  [u16]          // scratch: a full path
        pub var units: [u16]          // scratch: a long name
        pub var ids:   [u64]          // per watch: the anchor's volume serial and file index,
        pub var idx:   [u64]          // read at add, to tell the anchor from what replaced it
        // a read always in flight on a private pipe, for the watcher's whole
        // life: close cancels it, so the last take comes even with no watch
        pub var lsrc:    poll::Source
        pub var lrec:    poll::Op
        pub var lbuf:    [u8; 1]
        pub var lread:   isize        = -1
        pub var lwrite:  isize        = -1
        pub var lflight: bool         = false

        pub fn Engine(self) { }

        @copy fn Engine(self, const other: Self) = delete
        @move fn Engine(self, other: Self) = delete
    }

    eval if defined!(KAIRO_SYS_TEST) {
        // test builds: the code the next win_issue fails with at once, or 0
        priv static test_issue_fails: i32 = 0
        // test builds: the life reads still to fail at once
        priv static test_life_fails: i32 = 0
    }

    // ReadDirectoryChangesExW, looked up once: 0 when kernel32 lacks it
    priv static ex_fn:     usize = 0
    priv static ex_probed: bool  = false

    priv fn win_ex() -> usize {
        if !ex_probed {
            var name: [u16]
            for const c in b"kernel32.dll" {
                name.push(c as u16)
            }

            name.push(0)
            unsafe {
                const unsafe *k = win::GetModuleHandleW(
                    &name[0] as unsafe *const u16 as unsafe *const c_wchar,
                )

                if k != &null {
                    ex_fn = win::GetProcAddress(
                        k,
                        "ReadDirectoryChangesExW".c_str(),
                    ) as usize
                }
            }

            ex_probed = true
        }

        return ex_fn
    }

    priv inline fn hnd(v: isize) -> win_types::HANDLE {
        return unsafe ((v as usize) as unsafe *void)
    }

    priv fn os_open(@inout w: Watcher, @inout p: Poller) unsafe panic(SpawnError!) {
        w.e.roots.clear()
        w.e.kill.clear()
        win_ex()
        var ends = pipe::create(true)
        w.e.lread  = Handle::release(ends.read).value
        w.e.lwrite = Handle::release(ends.write).value
        try {
            p.attach(&w.e.lsrc, RawHandle { value: w.e.lread }, w.key)
        } catch e {
            win::CloseHandle(hnd(w.e.lread))
            win::CloseHandle(hnd(w.e.lwrite))
            panic e
        }

        if !win_life(&w, &p) {
            cold::fail_spawn(winerror::ERROR_INVALID_HANDLE as i32)
        }
    }

    // Starts the life read; false when the poller refused it.
    priv fn win_life(@inout w: Watcher, @inout p: Poller) unsafe -> bool {
        eval if defined!(KAIRO_SYS_TEST) {
            if test_life_fails > 0 {
                test_life_fails -= 1
                return false
            }
        }

        var view: [u8;] = w.e.lbuf[0..1]
        try {
            p.submit_read(&w.e.lsrc, &w.e.lrec, &view, null)
        } catch e {
            return false
        }

        w.e.lflight = true
        w.flight += 1
        return true
    }

    // Opens the directory `path` for change records.
    priv fn win_open_dir(path: [const u8;]) panic(FsError!) -> isize {
        var wp = WPath(OsStr::from_bytes(path))
        if wp.invalid() {
            cold::fail_fs(cold::path_error(wp.nul()))
        }

        const share = winnt::FILE_SHARE_READ | winnt::FILE_SHARE_WRITE | winnt::FILE_SHARE_DELETE
        const unsafe *h = unsafe win::CreateFileW(
            unsafe wp.c_ptr(),
            winnt::FILE_LIST_DIRECTORY,
            share,
            &null,
            win_misc::OPEN_EXISTING,
            winbase::FILE_FLAG_BACKUP_SEMANTICS | winbase::FILE_FLAG_OVERLAPPED,
            &null,
        )

        if h == win::invalid_handle_value() {
            cold::fs_sentinel()
        }

        return unsafe (h as usize) as isize
    }

    // The attributes of `path`, or INVALID_FILE_ATTRIBUTES.
    priv fn win_attrs(path: [const u8;]) -> u32 {
        var wp = WPath(OsStr::from_bytes(path))
        if wp.invalid() {
            return win_misc::INVALID_FILE_ATTRIBUTES
        }

        return unsafe win::GetFileAttributesW(unsafe wp.c_ptr())
    }

    // The volume serial and file index of the directory `path`, or false.
    priv fn win_id(path: [const u8;], @inout vol: u64, @inout idx: u64) -> bool {
        var wp = WPath(OsStr::from_bytes(path))
        if wp.invalid() {
            return false
        }

        const share = winnt::FILE_SHARE_READ | winnt::FILE_SHARE_WRITE | winnt::FILE_SHARE_DELETE
        const unsafe *h = unsafe win::CreateFileW(
            unsafe wp.c_ptr(),
            0,
            share,
            &null,
            win_misc::OPEN_EXISTING,
            winbase::FILE_FLAG_BACKUP_SEMANTICS,
            &null,
        )

        if h == win::invalid_handle_value() {
            return false
        }

        var info: win_types::BY_HANDLE_FILE_INFORMATION
        const ok = unsafe win::GetFileInformationByHandle(h, unsafe &info) != 0
        unsafe win::CloseHandle(h)
        vol = info.dwVolumeSerialNumber
        idx = ((info.nFileIndexHigh as u64) << 32) | (info.nFileIndexLow as u64)
        return ok
    }

    // Whether watch `wi`'s anchor is still at its path: the same directory,
    // not one made in its place.
    priv fn win_anchor_here(const w: Watcher, wi: usize) -> bool {
        var vol: u64 = 0
        var idx: u64 = 0
        return win_id(w.ws[wi].path, &vol, &idx) && vol == w.e.ids[wi] && idx == w.e.idx[wi]
    }

    // Starts the next read of `r`. 0, or the code it failed with at once.
    priv fn win_issue(@inout w: Watcher, @inout p: Poller, r: unsafe *Root) unsafe -> i32 {
        eval if defined!(KAIRO_SYS_TEST) {
            if test_issue_fails != 0 {
                const code = test_issue_fails
                test_issue_fails = 0
                return code
            }
        }

        const        len                 = r->buf.size() as u32
        const unsafe *at                 = (&r->buf[0]) as unsafe *u8 as unsafe *void
        var unsafe   *ov                 = p.adopt(&r->src, &r->rec)
        var          ok: win_types::BOOL = 0
        if r->ex {
            ok = win::ReadDirectoryChangesExW(
                ex_fn as unsafe *void,
                hnd(r->h),
                at,
                len,
                r->subtree as i32,
                r->filter,
                &null,
                ov,
                win_shim::READ_DIRECTORY_NOTIFY_EXTENDED_INFORMATION,
            )

            if ok == 0 {
                // the Ex call is for NTFS alone: elsewhere the plain one
                const code = cold::win_code()
                p.unadopt(&r->src, &r->rec)
                if code != winerror::ERROR_INVALID_PARAMETER as i32
                    && code != winerror::ERROR_INVALID_FUNCTION as i32
                    && code != winerror::ERROR_NOT_SUPPORTED as i32 {
                    return code
                }

                r->ex = false
                ov    = p.adopt(&r->src, &r->rec)
            }
        }

        if !r->ex {
            ok = win::ReadDirectoryChangesW(
                hnd(r->h),
                at,
                len,
                r->subtree as i32,
                r->filter,
                &null,
                ov,
            )
        }

        if ok == 0 {
            const code = cold::win_code()
            p.unadopt(&r->src, &r->rec)
            return code
        }

        r->flight = true
        w.flight += 1
        return 0
    }

    // A handle for watch `wi`, attached and reading.
    priv fn win_root(@inout w: Watcher, @inout p: Poller, wi: usize, path: [const u8;], role: u8, filter: u32, subtree: bool) unsafe panic(FsError!) -> unsafe *Root {
        const        h     = win_open_dir(path)
        var          *made = @create Root()
        const unsafe *r    = unsafe (made as unsafe *Root)
        r->h     = h
        r->watch = wi
        for var k: usize = 0; k < path.size(); ++k {
            r->dir.push(path[k])
        }

        r->role    = role
        r->filter  = filter
        r->subtree = subtree
        r->ex      = ex_fn != 0
        r->buf.resize(w.limits.buffer_bytes, 0)
        try {
            p.attach_queued(&r->src, RawHandle { value: h }, w.key)
        } catch e {
            win::CloseHandle(hnd(h))
            @destroy made
            cold::fail_fs(winerror::ERROR_INVALID_HANDLE as i32)
        }

        const code = win_issue(&w, &p, r)
        if code != 0 {
            try {
                p.detach(&r->src)
            } catch e { }

            win::CloseHandle(hnd(h))
            @destroy made
            if code == winerror::ERROR_INVALID_FUNCTION as i32 {
                panic Unsupported { code: code }
            }

            cold::fail_fs(code)
        }

        w.e.roots.push(r)
        return r
    }

    priv fn os_add(@inout w: Watcher, @inout p: Poller, wi: usize, path: OsStr) unsafe panic(FsError!) {
        const scope  = w.ws[wi].scope
        const what   = w.ws[wi].what
        var   anchor = OsString()
        if scope == Scope::Entry {
            anchor = entry_anchor(&w, wi, path)
        } else {
            anchor = fs::canonicalize(path)
        }

        const ab = anchor.bytes()
        for var k: usize = 0; k < ab.size(); ++k {
            w.ws[wi].path.push(ab[k])
        }

        const attrs = win_attrs(ab)
        if attrs != win_misc::INVALID_FILE_ATTRIBUTES
            && (attrs & winnt::FILE_ATTRIBUTE_DIRECTORY) == 0 {
            panic IoError { kind: ErrorKind::NotADirectory, code: winerror::ERROR_DIRECTORY as i32 }
        }

        while w.e.ids.size() <= wi {
            w.e.ids.push(0)
            w.e.idx.push(0)
        }

        var vol: u64 = 0
        var idx: u64 = 0
        win_id(ab, &vol, &idx)
        w.e.ids[wi] = vol
        w.e.idx[wi] = idx
        const names = (winnt::FILE_NOTIFY_CHANGE_FILE_NAME | winnt::FILE_NOTIFY_CHANGE_DIR_NAME) as u32
        const content = (winnt::FILE_NOTIFY_CHANGE_SIZE | winnt::FILE_NOTIFY_CHANGE_LAST_WRITE) as u32
        const meta = (winnt::FILE_NOTIFY_CHANGE_ATTRIBUTES | winnt::FILE_NOTIFY_CHANGE_SECURITY | winnt::FILE_NOTIFY_CHANGE_CREATION) as u32
        const tree = scope == Scope::Tree
        try {
            win_root(
                &w,
                &p,
                wi,
                ab,
                MAIN,
                names | (if what.content => content else => 0),
                tree,
            )

            if what.metadata {
                win_root(&w, &p, wi, ab, META, meta, tree)
            }

            // the anchor's parent says when the anchor goes or is renamed
            // away (every scope: an Entry's anchor is the entry's directory);
            // a volume's root has none. Where the parent may not be listed the
            // watch has no such handle: a removed anchor still fails its own
            // read, and a rename of it away goes unseen.
            if true {
                var i = ab.size()
                while i > 0 && ab[i - 1] != 0x5C {
                    i -= 1
                }

                if i > 0 && i < ab.size() && !(i == 3 && ab[1] == 0x3A)
                    || (i == 3 && ab[1] == 0x3A && ab.size() > 3) {
                    const parent              = if i == 3 => ab[0..3] else => ab[0..(i - 1)]
                    const upmeta              = what.metadata && scope != Scope::Entry
                    var   up:    unsafe *Root = &null
                    try {
                        up = win_root(
                            &w,
                            &p,
                            wi,
                            parent,
                            UP,
                            names | (if upmeta => meta else => 0),
                            false,
                        )
                    } catch e: PermissionDenied { }

                    if up != &null {
                        var wp = WPath(
                            OsStr::from_bytes(ab[i..ab.size()]),
                            true,
                        )

                        const unsafe *u       = unsafe (wp.c_ptr() as unsafe *const u16)
                        var          k: usize = 0
                        while *(u + k) != 0 {
                            up->name.push(*(u + k))
                            k += 1
                        }
                    }
                }
            }
        } catch e {
            win_drop_now(&w, &p, wi)
            panic e
        }
    }

    // Takes the handles of watch `wi` back at once (a failed add).
    priv fn win_drop_now(@inout w: Watcher, @inout p: Poller, wi: usize) unsafe {
        for var i: usize = 0; i < w.e.roots.size(); ++i {
            const unsafe *r = w.e.roots[i]
            if r->watch == wi && !r->dead {
                r->dead = true
                p.cancel(&r->src, &r->rec)
            }
        }
    }

    // flush_held's hooks: Windows holds a half inside its handle's record
    // and pairs it within one completion, so no slot is ever held
    priv fn os_half_owner(const w: Watcher, s: usize) -> u32 {
        return NONE
    }

    priv fn os_flush_half(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        w.pairs.release(s)
    }

    // Whether no handle of watch `wi` is left; a cancelled one goes when
    // its completion is taken.
    priv fn os_released(const w: Watcher, wi: usize) -> bool {
        for var i: usize = 0; i < w.e.roots.size(); ++i {
            if unsafe w.e.roots[i]->watch == wi {
                return false
            }
        }

        return true
    }

    // Watch `wi` ended inside a take: its handles are cancelled when it ends.
    priv fn os_drop(@inout w: Watcher, wi: usize) {
        for var i: usize = 0; i < w.e.roots.size(); ++i {
            const unsafe *r = w.e.roots[i]
            if r->watch == wi && !r->dead {
                r->dead = true
                w.e.kill.push(r)
            }
        }
    }

    priv fn os_remove(@inout w: Watcher, @inout p: Poller, wi: usize) unsafe {
        w.ws[wi].live = false
        win_drop_now(&w, &p, wi)
    }

    priv fn os_close(@inout w: Watcher, @inout p: Poller) unsafe {
        for var i: usize = 0; i < w.e.roots.size(); ++i {
            const unsafe *r = w.e.roots[i]
            r->dead = true
            if r->flight {
                p.cancel(&r->src, &r->rec)
            }
        }

        // the life read gives the last take even with no handle in flight;
        // one that ended in an error is started again here to be cancelled
        if !w.e.lflight && !win_life(&w, &p) && w.flight == 0 {
            // nothing left to complete: the watcher ends here
            win_finish(&w, &p)
            return
        }

        if w.e.lflight {
            p.cancel(&w.e.lsrc, &w.e.lrec)
        }
    }

    // Frees a root whose operation was taken: nothing can write its buffer now.
    priv fn win_free(@inout w: Watcher, @inout p: Poller, r: unsafe *Root) unsafe {
        try {
            p.detach(&r->src)
        } catch e { }

        win::CloseHandle(hnd(r->h))
        for var i: usize = 0; i < w.e.roots.size(); ++i {
            if w.e.roots[i] == r {
                w.e.roots[i] = w.e.roots[w.e.roots.size() - 1]
                w.e.roots.pop()
                break
            }
        }

        @destroy unsafe (r as *Root)
    }

    priv fn win_finish(@inout w: Watcher, @inout p: Poller) unsafe {
        while w.e.roots.size() != 0 {
            win_free(&w, &p, w.e.roots[w.e.roots.size() - 1])
        }

        try {
            p.detach(&w.e.lsrc)
        } catch e { }

        win::CloseHandle(hnd(w.e.lread))
        win::CloseHandle(hnd(w.e.lwrite))
        w.e.lread  = -1
        w.e.lwrite = -1
        w.e.kill.clear()
        w.pairs.clear()
        w.ws.clear()
        w.state = CLOSED
    }

    priv fn os_take(@inout w:   Watcher,
                    @inout p:   Poller,
                    c:          Completion,
                    @inout out: Batch) unsafe -> bool {
        const d    = decode(c)
        const ck   = d.key
        const ct   = d.token
        const cb   = d.bytes
        const err? = d.err
        const gone = d.gone

        if ck == w.key && ct == (&w.e.lrec as unsafe *poll::Op) as usize {
            // no one writes the pipe: the life read ends when close cancels
            // it, or in an error, and then it is started again
            w.e.lflight = false
            w.flight -= 1
            if w.state == CLOSING {
                if w.flight == 0 {
                    win_finish(&w, &p)
                    return false
                }

                return true
            }

            win_life(&w, &p)
            return true
        }

        var r: unsafe *Root = &null
        for var i: usize = 0; i < w.e.roots.size(); ++i {
            if (&w.e.roots[i]->rec as unsafe *poll::Op) as usize == ct {
                r = w.e.roots[i]
            }
        }

        if ck != w.key || r == &null {
            crash!("sys::watch: take of a completion that is not the watcher's")
        }

        r->flight = false
        w.flight -= 1
        if w.state == CLOSING {
            win_free(&w, &p, r)
            if w.flight == 0 {
                win_finish(&w, &p)
                return false
            }

            return true
        }

        if r->dead || gone || !w.ws[r->watch].live {
            win_free(&w, &p, r)
            return true
        }

        const wi = r->watch
        if err != null {
            const e = err ?? IoError { kind: ErrorKind::Other, code: 0 }
            if e.code == winerror::ERROR_NOTIFY_ENUM_DIR {
                win_lost(&w, &out, r)
            } else {
                // a deleted anchor fails its own read (access denied)
                const there = win_anchor_here(w, wi)
                stop_watch(
                    &w,
                    &out,
                    wi,
                    if there => e
                    else => IoError {
                        kind: ErrorKind::NotFound,
                        code: winerror::ERROR_FILE_NOT_FOUND as i32,
                    },
                )
            }
        } else if cb == 0 {
            win_lost(&w, &out, r)
        } else {
            win_records(&w, &out, r, cb)
        }

        win_kill(&w, &p, r)
        if r->dead || !w.ws[wi].live {
            if !r->flight {
                win_free(&w, &p, r)
            }

            return true
        }

        const code = win_issue(&w, &p, r)
        if code != 0 {
            const there = win_anchor_here(w, wi)
            stop_watch(
                &w,
                &out,
                wi,
                if there => io_error(code)
                else => IoError { kind: ErrorKind::NotFound, code: code },
            )

            win_kill(&w, &p, r)
            win_free(&w, &p, r)
        }

        return true
    }

    // The watches that ended in this take give their handles back now: each
    // in flight is cancelled, and freed when that completion is taken. `r`,
    // whose completion is being taken, is left to the caller to free.
    priv fn win_kill(@inout w: Watcher, @inout p: Poller, r: unsafe *Root) unsafe {
        while w.e.kill.size() != 0 {
            const unsafe *k = w.e.kill[w.e.kill.size() - 1]
            w.e.kill.pop()
            if k->flight {
                p.cancel(&k->src, &k->rec)
            } else if k != r {
                win_free(&w, &p, k)
            }
        }
    }

    // The OS dropped records (its buffer overflowed): the handle still
    // covers everything, so a rescan of the whole watch is all that is lost.
    priv fn win_lost(@inout w: Watcher, @inout out: Batch, r: unsafe *Root) unsafe {
        const wi = r->watch
        r->has_old = false
        if r->role == UP {
            // the parent's records were lost: the anchor may have gone with them
            if !win_anchor_here(w, wi) {
                stop_watch(
                    &w,
                    &out,
                    wi,
                    IoError {
                        kind: ErrorKind::NotFound,
                        code: winerror::ERROR_FILE_NOT_FOUND as i32,
                    },
                )
            }

            return
        }

        const a = out.mark()
        out.push(K_RESCAN, w.ws[wi].id, null, a, a)
    }

    // ASCII case folded; NTFS compares names without case.
    priv fn win_same_name(a: [const u16;], b: [const u16;]) -> bool {
        if a.size() != b.size() {
            return false
        }

        for var i: usize = 0; i < a.size(); ++i {
            var x = a[i]
            var y = b[i]
            if x >= 0x41 && x <= 0x5A {
                x += 0x20
            }

            if y >= 0x41 && y <= 0x5A {
                y += 0x20
            }

            if x != y {
                return false
            }
        }

        return true
    }

    // The entry's type from an extended record's attributes.
    priv fn win_type(attrs: u32, tag: u32) -> FileType {
        if (attrs & winnt::FILE_ATTRIBUTE_REPARSE_POINT) != 0
            && tag == winnt::IO_REPARSE_TAG_SYMLINK {
            return FileType::Symlink
        }

        if (attrs & winnt::FILE_ATTRIBUTE_DIRECTORY) != 0 {
            return FileType::Dir
        }

        return FileType::File
    }

    // `name` below the directory `dir` as a full path, terminated, into `w.e.wide`.
    priv fn win_full(@inout w: Watcher, dir: [const u8;], name: [const u16;]) {
        w.e.wide.clear()
        var          wp       = WPath(OsStr::from_bytes(dir))
        const unsafe *u       = unsafe (wp.c_ptr() as unsafe *const u16)
        var          k: usize = 0
        unsafe {
            while *(u + k) != 0 {
                w.e.wide.push(*(u + k))
                k += 1
            }
        }

        w.e.wide.push(0x5C)
        for var i: usize = 0; i < name.size(); ++i {
            w.e.wide.push(name[i])
        }

        w.e.wide.push(0)
    }

    // Whether `part`, one name, has the shape of a short (8.3) alias the
    // file system made: at most 8 units, then at most one dot and 3 more,
    // `~` and digits ending the first part, no lowercase letter, space or
    // character a short name cannot hold. A long name with `~` in it is
    // taken as it is.
    priv fn win_short_shape(part: [const u16;]) -> bool {
        var dot = part.size()
        for var i: usize = 0; i < part.size(); ++i {
            const c = part[i]
            match c {
                case 0x2E {
                    if dot != part.size() {
                        return false
                    }

                    dot = i
                } case 0x61..=0x7A,   0x20, 0x2B, 0x2C, 0x3B, 0x3D, 0x5B, 0x5D,
                       0x80..=0xFFFF {
                    return false
                }
                default { }
            }
        }

        if dot == 0 || dot > 8 || part.size() - dot > 4 {
            return false
        }

        var k = dot
        while k > 0 && part[k - 1] >= 0x30 && part[k - 1] <= 0x39 {
            k -= 1
        }

        return k < dot && k > 1 && part[k - 1] == 0x7E
    }

    // A name with a part shaped like a short (8.3) alias: its long form,
    // into `w.e.units`; false when the entry is gone and it cannot be
    // expanded.
    priv fn win_long(@inout w: Watcher, dir: [const u8;], name: [const u16;]) -> bool {
        w.e.units.clear()
        var alias       = false
        var at:   usize = 0
        for var i: usize = 0; i <= name.size(); ++i {
            if i == name.size() || name[i] == 0x5C {
                alias = alias || win_short_shape(name[at..i])
                at    = i + 1
            }

            if i < name.size() {
                w.e.units.push(name[i])
            }
        }

        if !alias {
            return true
        }

        win_full(&w, dir, name)
        var buf: [u16]
        buf.resize(32768, 0)
        const n = unsafe win::GetLongPathNameW(
            unsafe (&w.e.wide[0] as unsafe *const u16 as unsafe *const c_wchar),
            unsafe (&buf[0] as unsafe *u16 as unsafe *c_wchar),
            32768,
        )

        if n == 0 || n >= 32768 {
            return false
        }

        // the anchor's own part stays as it is; what follows it is the name
        const skip = w.e.wide.size() - 1 - name.size()
        w.e.units.clear()
        for var i: usize = skip; i < (n as usize); ++i {
            w.e.units.push(buf[i])
        }

        return true
    }

    priv fn win_records(@inout w:   Watcher,
                        @inout out: Batch,
                        r:          unsafe *Root,
                        bytes:      usize) unsafe {
        const wi    = r->watch
        const role  = r->role
        const what  = w.ws[wi].what
        const entry = w.ws[wi].scope == Scope::Entry
        // the entry's name as UTF-16, to compare a record's name with
        var en: [u16]
        if entry || role == UP {
            if role == UP {
                for var i: usize = 0; i < r->name.size(); ++i {
                    en.push(r->name[i])
                }
            } else {
                var wp = WPath(OsStr::from_bytes(w.ws[wi].name), true)
                const unsafe *u       = unsafe (wp.c_ptr() as unsafe *const u16)
                var          k: usize = 0
                while *(u + k) != 0 {
                    en.push(*(u + k))
                    k += 1
                }
            }
        }

        const unsafe *base       = &r->buf[0] as unsafe *u8
        var          off:  usize = 0
        var          first       = true
        loop {
            // a watch that ended on an earlier record of this buffer: Stopped is its last event
            if off + 12 > bytes || !w.ws[wi].live {
                break
            }

            const unsafe *rec                     = base + off
            const        next                     = *(rec as unsafe *const u32)
            const        action                   = *((rec + 4) as unsafe *const u32) as i32
            var          ty:    FileType?         = null
            var          nlen:  usize             = 0
            var          nat:   unsafe *const u16 = &null
            if r->ex {
                const unsafe *x = rec as unsafe *const win_types::FILE_NOTIFY_EXTENDED_INFORMATION
                nlen = (x->FileNameLength / 2) as usize
                nat  = (&x->FileName) as unsafe *const void as unsafe *const u16
                ty   = win_type(x->FileAttributes, x->ReparsePointTag)
            } else {
                nlen = (*((rec + 8) as unsafe *const u32) / 2) as usize
                nat  = (rec + 12) as unsafe *const u16
            }

            const name = Slice<const u16>(nat, nlen)
            // an OLD_NAME held from the last completion pairs with this one's first record
            if r->has_old && (!first || action != winnt::FILE_ACTION_RENAMED_NEW_NAME) {
                const a = out.mark()
                out.put(r->old)
                out.push(K_REMOVED, w.ws[wi].id, null, a, a)
                r->has_old = false
            }

            first = false
            const dir: [const u8;] = r->dir
            if role == UP || entry {
                // the name may be a short alias of the entry's or the anchor's
                if !win_long(&w, dir, name) {
                    if role == UP {
                        if !win_anchor_here(w, wi) {
                            stop_watch(
                                &w,
                                &out,
                                wi,
                                IoError {
                                    kind: ErrorKind::NotFound,
                                    code: winerror::ERROR_FILE_NOT_FOUND as i32,
                                },
                            )
                        }
                    } else {
                        const a = out.mark()
                        out.push(K_RESCAN, w.ws[wi].id, null, a, a)
                    }
                } else if win_same_name(w.e.units, en) {
                    win_own(&w, &out, r, action, ty)
                }
            } else if !win_long(&w, dir, name) {
                // a short name of an entry that is gone: its directory is rescanned
                var cut = name.size()
                while cut > 0 && name[cut - 1] != 0x5C {
                    cut -= 1
                }

                const a = out.mark()
                out.put_wide(
                    name[0..(if cut == 0 => 0 as usize else => cut - 1)],
                )

                out.push(K_RESCAN, w.ws[wi].id, null, a, a)
            } else {
                if ty == null
                    && !r->ex
                    && (action == winnt::FILE_ACTION_ADDED
                        || action == winnt::FILE_ACTION_RENAMED_NEW_NAME) {
                    win_full(&w, dir, w.e.units)
                    const at = unsafe win::GetFileAttributesW(
                        unsafe (&w.e.wide[0] as unsafe *const u16 as unsafe *const c_wchar),
                    )

                    if at != win_misc::INVALID_FILE_ATTRIBUTES {
                        ty = win_type(at, 0)
                    }
                }

                win_named(&w, &out, r, action, ty)
            }

            if next == 0 {
                break
            }

            off += next as usize
        }
    }

    // A record about the name in `w.e.units` of a `Children` or `Tree` watch.
    priv fn win_named(@inout w:   Watcher,
                      @inout out: Batch,
                      r:          unsafe *Root,
                      action:     i32,
                      ty:         FileType?) unsafe {
        const wi = r->watch
        const id = w.ws[wi].id
        if r->role == META {
            if action == winnt::FILE_ACTION_MODIFIED {
                const a = out.mark()
                out.put_wide(w.e.units)
                out.push(K_METADATA, id, null, a, a)
            }

            return
        }

        if action == winnt::FILE_ACTION_RENAMED_OLD_NAME {
            r->old.clear()
            push_wtf8(&r->old, w.e.units)
            r->has_old = true
            return
        }

        const a = out.mark()
        if action == winnt::FILE_ACTION_RENAMED_NEW_NAME && r->has_old {
            out.put(r->old)
            const b = out.mark()
            out.put_wide(w.e.units)
            out.push(K_RENAMED, id, ty, a, b)
            r->has_old = false
            return
        }

        out.put_wide(w.e.units)
        match action {
            case winnt::FILE_ACTION_ADDED,
                 winnt::FILE_ACTION_RENAMED_NEW_NAME {
                out.push(K_CREATED, id, ty, a, a)
            } case winnt::FILE_ACTION_REMOVED {
                out.push(K_REMOVED, id, if r->ex => ty else => null, a, a)
            } case winnt::FILE_ACTION_MODIFIED where w.ws[wi].what.content {
                out.push(K_MODIFIED, id, null, a, a)
            }
            default { }
        }
    }

    // A record about the watch's own name: the entry of an `Entry` watch,
    // or the anchor seen from its parent.
    priv fn win_own(@inout w:   Watcher,
                    @inout out: Batch,
                    r:          unsafe *Root,
                    action:     i32,
                    ty:         FileType?) unsafe {
        const wi = r->watch
        const id = w.ws[wi].id
        const a  = out.mark()
        if r->role == UP {
            match action {
                case winnt::FILE_ACTION_REMOVED,
                     winnt::FILE_ACTION_RENAMED_OLD_NAME {
                    stop_watch(
                        &w,
                        &out,
                        wi,
                        IoError {
                            kind: ErrorKind::NotFound,
                            code: winerror::ERROR_FILE_NOT_FOUND as i32,
                        },
                    )
                } case winnt::FILE_ACTION_MODIFIED where w.ws[wi].what.metadata {
                    out.push(K_METADATA, id, null, a, a)
                }
                default { }
            }

            return
        }

        if r->role == META {
            if action == winnt::FILE_ACTION_MODIFIED {
                out.push(K_METADATA, id, null, a, a)
            }

            return
        }

        match action {
            case winnt::FILE_ACTION_ADDED,
                 winnt::FILE_ACTION_RENAMED_NEW_NAME {
                var t? = ty
                if t == null {
                    var full: [u8]
                    for var i: usize = 0; i < w.ws[wi].path.size(); ++i {
                        full.push(w.ws[wi].path[i])
                    }

                    full.push(0x5C)
                    for var i: usize = 0; i < w.ws[wi].name.size(); ++i {
                        full.push(w.ws[wi].name[i])
                    }

                    const at = win_attrs(full)
                    if at != win_misc::INVALID_FILE_ATTRIBUTES {
                        t = win_type(at, 0)
                    }
                }

                out.push(K_CREATED, id, t, a, a)
            } case winnt::FILE_ACTION_REMOVED,
                 winnt::FILE_ACTION_RENAMED_OLD_NAME {
                out.push(K_REMOVED, id, null, a, a)
            } case winnt::FILE_ACTION_MODIFIED where w.ws[wi].what.content {
                out.push(K_MODIFIED, id, null, a, a)
            }
            default { }
        }
    }
}

// --- macOS, FreeBSD, NetBSD: kqueue, and FSEvents on macOS ---------------------

eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // the private kqueue's own idents
    priv eval KQ_USER:  usize = 1 // FSEvents records are waiting
    priv eval KQ_TIMER: usize = 2 // a held rename half is due

    // what a vnode registration asks for
    priv eval KQ_NOTES: u32 = kq_event::NOTE_DELETE | kq_event::NOTE_WRITE | kq_event::NOTE_EXTEND | kq_event::NOTE_ATTRIB | kq_event::NOTE_LINK | kq_event::NOTE_RENAME | kq_event::NOTE_REVOKE

    // One tracked entry: a file or directory with a descriptor registered on
    // the private kqueue, or a name alone (a link, a device, a file this
    // process cannot open).
    prot struct KNode {
        pub var watch:  u32  = NONE
        pub var parent: u32  = NONE
        pub var child:  u32  = NONE
        pub var next:   u32  = NONE // next sibling; on the free list, the next free node
        pub var fd:     i32  = -1
        pub var dev:    u64  = 0
        pub var ino:    u64  = 0
        pub var ty:     u8   = 0 // FileType + 1
        pub var live:   bool = false
        pub var held:   bool = false // out of its directory, its rename's other end not seen yet
        pub var hq:     bool = false // held from where events were held back: its Removed is not owed
        pub var pend:   bool = false // a directory registered and not listed yet
        pub var owed:   bool = false // an origin: its Created waits for `open` to reach 0
        pub var dying:  bool = false // in a subtree kq_drop is freeing
        pub var origin: u32  = NONE // pending: the node whose Created waits for this one
        pub var open:   u32  = 0 // an origin: the nodes still pending for it
        pub var name:   [u8]
    }

    // kq_cover's origin for a directory that is its own
    priv eval SELF: u32 = 0xFFFFFFFE

    prot class Engine {
        pub var kq:     i32               = -1
        pub var src:    poll::Source
        pub var rec:    poll::Op
        pub var flight: bool              = false
        pub var nodes:  [KNode]
        pub var free:   u32               = NONE
        pub var count:  usize             = 0
        pub var limit:  usize             = 0 // nodes at most
        pub var timed:  u64               = 0 // the deadline the timer is armed for
        pub var evs:    [kq_libc::Kevent]
        pub var old:    [Ent]
        pub var cur:    [Ent]
        pub var diff:   [Diff]
        pub var stack:  [u32]
        pub var fill:   [u32] // directories kq_fill has yet to list
        pub var walk:   Walk // new directories whose listing waits for a take's share
        pub var ready:  [u32] // origins kq_drop left with nothing to wait for
        pub var text:   [u8]
        pub var fse:    Fse

        pub fn Engine(self) { }

        @copy fn Engine(self, const other: Self) = delete
        @move fn Engine(self, other: Self) = delete
    }

    priv inline fn kx(n: u32) -> usize {
        return n as usize
    }

    // st_dev as 64 bits: macOS's dev_t is 32
    priv inline fn kq_dev(const st: posix_types::Stat) -> u64 {
        eval if defined!(__APPLE__) {
            const d: u32 = st.st_dev as u32
            return d
        } else {
            return st.st_dev
        }
    }

    // poll's kevent helpers, for the watcher's own kqueue
    priv type KqFilter = poll::KqFilter
    priv type KqFlags  = poll::KqFlags

    // One change to the private kqueue: 0, or the errno.
    priv inline fn kq_change(kq:     i32,
                             ident:  usize,
                             filter: KqFilter,
                             flags:  KqFlags,
                             fflags: u32,
                             udata:  usize) unsafe -> i32 {
        return poll::kq_change(kq as isize, ident, filter, flags, fflags, udata)
    }

    // FreeBSD: the inotify engine where the kernel has it (15 and later),
    // kqueue below; each os_ call follows the choice open made.
    priv fn os_open(@inout w: Watcher, @inout p: Poller) unsafe panic(SpawnError!) {
        eval if defined!(__FreeBSD__) {
            w.ino = ie_open(&w, &p)
            if w.ino {
                return
            }
        }

        const kq = kq_libc::kqueue()
        if kq == -1 {
            cold::spawn_errno()
        }

        posix_libc::fcntl(kq, posix_fcntl::F_SETFD, posix_fcntl::FD_CLOEXEC)
        var code = kq_change(
            kq,
            KQ_USER,
            kq_event::EVFILT_USER,
            kq_event::EV_ADD | kq_event::EV_CLEAR,
            0,
            0,
        )

        if code != 0 {
            posix_libc::close(kq)
            cold::fail_spawn(code)
        }

        w.e.kq    = kq
        w.e.timed = 0
        w.e.walk.clear()
        w.e.ready.clear()
        w.e.evs.clear()
        for var i: usize = 0; i < 64; ++i {
            w.e.evs.push(poll::kev(0, 0, 0, 0, 0))
        }

        // the descriptors a watcher may hold: what the caller gives, else all
        // but 64 of the soft limit, which sys never raises
        w.e.limit = w.limits.max_nodes
        if w.e.limit == 0 {
            var rl: posix_types::Rlimit
            if posix_libc::getrlimit(posix_misc::RLIMIT_NOFILE, unsafe &rl) == 0
                && rl.rlim_cur > 128
                && rl.rlim_cur < 0x7FFFFFFF {
                w.e.limit = (rl.rlim_cur - 64) as usize
            }
        }

        try {
            p.attach(&w.e.src, RawHandle { value: kq as isize }, w.key)
        } catch e {
            posix_libc::close(kq)
            w.e.kq = -1
            panic e
        }

        eval if defined!(__APPLE__) {
            fse_open(&w)
        }

        kq_resubmit(&w, &p)
    }

    priv fn kq_resubmit(@inout w: Watcher, @inout p: Poller) unsafe {
        if w.e.flight {
            return
        }

        try {
            p.submit_ready(&w.e.src, &w.e.rec)
            w.e.flight = true
            w.flight += 1
        } catch e {
            for var wi: usize = 0; wi < w.ws.size(); ++wi {
                stop_watch(
                    &w,
                    &w.late,
                    wi,
                    IoError { kind: ErrorKind::Other, code: 0 },
                )
            }
        }
    }

    priv fn os_close(@inout w: Watcher, @inout p: Poller) unsafe {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                ie_close(&w, &p)
                return
            }
        }

        eval if defined!(__APPLE__) {
            fse_close_all(&w)
        }

        if w.e.flight {
            p.cancel(&w.e.src, &w.e.rec)
        } else {
            // the poller refused a resubmit: nothing will complete, the
            // watcher ends here
            kq_finish(&w, &p)
        }
    }

    priv fn kq_finish(@inout w: Watcher, @inout p: Poller) unsafe {
        try {
            p.detach(&w.e.src)
        } catch e { }

        for var i: usize = 0; i < w.e.nodes.size(); ++i {
            if w.e.nodes[i].live && w.e.nodes[i].fd != -1 {
                posix_libc::close(w.e.nodes[i].fd)
            }
        }

        posix_libc::close(w.e.kq)
        w.e.kq = -1
        w.e.nodes.clear()
        w.e.free  = NONE
        w.e.count = 0
        w.pairs.clear()
        w.ws.clear()
        w.state = CLOSED
    }

    priv fn os_take(@inout w:   Watcher,
                    @inout p:   Poller,
                    c:          Completion,
                    @inout out: Batch) unsafe -> bool {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                return ie_take(&w, &p, c, &out)
            }
        }

        const d  = decode(c)
        const ck = d.key
        const ct = d.token

        if ck != w.key || ct != unsafe (&w.e.rec as unsafe *poll::Op) as usize {
            crash!("sys::watch: take of a completion that is not the watcher's")
        }

        w.e.flight = false
        w.flight -= 1
        if w.state == CLOSING {
            kq_finish(&w, &p)
            return false
        }

        kq_walk(&w, &out)
        kq_drain(&w, &out)
        kq_expire(&w, &out)
        kq_ready(&w, &out)
        if w.late.count() != 0 {
            out.take_from(&w.late)
        }

        kq_rearm(&w)
        // the walk's rest is the next take's: the kqueue stays readable
        if w.e.walk.waiting() {
            kq_change(
                w.e.kq,
                KQ_USER,
                kq_event::EVFILT_USER,
                0,
                kq_event::NOTE_TRIGGER,
                0,
            )
        }

        kq_resubmit(&w, &p)
        return true
    }

    // Reads the events the private kqueue holds, until the batch's text
    // passes its cap; what is left keeps the kqueue readable, so the next
    // take comes at once.
    priv fn kq_drain(@inout w: Watcher, @inout out: Batch) unsafe {
        var zero: posix_types::Timespec
        zero.tv_sec  = 0
        zero.tv_nsec = 0
        loop {
            if out.text_size() >= 4 * w.limits.buffer_bytes {
                return
            }

            const n = poll::kq_call(
                w.e.kq,
                &null,
                0,
                unsafe &w.e.evs[0],
                64,
                unsafe &zero,
            )

            if n <= 0 {
                return
            }

            for var i: usize = 0; i < (n as usize); ++i {
                const filter = w.e.evs[i].filter
                const ident  = w.e.evs[i].ident as usize
                match filter {
                    case kq_event::EVFILT_VNODE {
                        kq_vnode(
                            &w,
                            &out,
                            (w.e.evs[i].udata as usize) as u32,
                            ident as i32,
                            w.e.evs[i].fflags,
                        )
                    } case kq_event::EVFILT_USER where ident == KQ_USER {
                        eval if defined!(__APPLE__) {
                            fse_drain(&w, &out)
                        }
                    } case kq_event::EVFILT_TIMER {
                        w.e.timed = 0
                    }
                    default { }
                }
            }

            if (n as usize) < 64 {
                return
            }
        }
    }

    // One vnode event of node `x`, whose descriptor is `fd`.
    priv fn kq_vnode(@inout w: Watcher, @inout out: Batch, x: u32, fd: i32, notes: u32) unsafe {
        if kx(x) >= w.e.nodes.size() || !w.e.nodes[kx(x)].live || w.e.nodes[kx(x)].fd != fd {
            // a node freed after its event was queued
            return
        }

        const wi = kx(w.e.nodes[kx(x)].watch)
        if !w.ws[wi].live || kq_detached(w, wi, x) {
            return
        }

        const what  = w.ws[wi].what
        const scope = w.ws[wi].scope
        const names = kq_event::NOTE_WRITE | kq_event::NOTE_EXTEND | kq_event::NOTE_LINK
        if w.ws[wi].root == x {
            if (notes & (kq_event::NOTE_DELETE | kq_event::NOTE_RENAME | kq_event::NOTE_REVOKE)) != 0 {
                stop_watch(
                    &w,
                    &out,
                    wi,
                    IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT },
                )

                return
            }

            if (notes & names) != 0 {
                kq_relist(&w, &out, x)
            }

            if (notes & kq_event::NOTE_ATTRIB) != 0 && what.metadata && scope != Scope::Entry {
                kq_emit(&w, &out, K_METADATA, wi, x, null)
            }

            return
        }

        if w.ws[wi].entry == x {
            if (notes & (kq_event::NOTE_WRITE | kq_event::NOTE_EXTEND)) != 0 && what.content {
                kq_emit(&w, &out, K_MODIFIED, wi, x, null)
            } else if (notes & (kq_event::NOTE_ATTRIB | kq_event::NOTE_LINK)) != 0
                && what.metadata {
                kq_emit(&w, &out, K_METADATA, wi, x, null)
            }

            return
        }

        if w.e.nodes[kx(x)].ty == (FileType::Dir as u8) + 1 {
            // a directory not listed yet: its listing will see this change
            if (notes & names) != 0 && scope == Scope::Tree && !w.e.nodes[kx(x)].pend {
                kq_relist(&w, &out, x)
            }

            if (notes & kq_event::NOTE_ATTRIB) != 0 && what.metadata {
                kq_emit(&w, &out, K_METADATA, wi, x, null)
            }

            return
        }

        if (notes & (kq_event::NOTE_WRITE | kq_event::NOTE_EXTEND)) != 0 && what.content {
            kq_emit(&w, &out, K_MODIFIED, wi, x, null)
        } else if (notes & (kq_event::NOTE_ATTRIB | kq_event::NOTE_LINK)) != 0 && what.metadata {
            kq_emit(&w, &out, K_METADATA, wi, x, null)
        }
    }

    // Whether node `x` is out of its watch's tree: it or a directory above
    // it moved away and waits for its rename's other end. Its path is not
    // known until then, and its rename's event says what changed.
    priv fn kq_detached(const w: Watcher, wi: usize, x: u32) -> bool {
        var y = x
        loop {
            if w.e.nodes[kx(y)].held {
                return true
            }

            const up = w.e.nodes[kx(y)].parent
            if up == NONE {
                return y != w.ws[wi].root && y != w.ws[wi].entry
            }

            y = up
        }
    }

    // --- nodes ---

    priv fn kq_new(@inout w: Watcher, wi: usize, parent: u32, name: [const u8;]) -> u32 {
        var n = w.e.free
        if n == NONE {
            n = w.e.nodes.size() as u32
            w.e.nodes.push(KNode())
        } else {
            w.e.free = w.e.nodes[kx(n)].next
        }

        const i = kx(n)
        w.e.nodes[i].watch  = wi as u32
        w.e.nodes[i].parent = NONE
        w.e.nodes[i].child  = NONE
        w.e.nodes[i].next   = NONE
        w.e.nodes[i].fd     = -1
        w.e.nodes[i].dev    = 0
        w.e.nodes[i].ino    = 0
        w.e.nodes[i].ty     = 0
        w.e.nodes[i].live   = true
        w.e.nodes[i].held   = false
        w.e.nodes[i].hq     = false
        w.e.nodes[i].pend   = false
        w.e.nodes[i].owed   = false
        w.e.nodes[i].dying  = false
        w.e.nodes[i].origin = NONE
        w.e.nodes[i].open   = 0
        w.e.nodes[i].name.clear()
        for var k: usize = 0; k < name.size(); ++k {
            w.e.nodes[i].name.push(name[k])
        }

        if parent != NONE {
            kq_link(&w, n, parent)
        }

        w.e.count += 1
        return n
    }

    priv fn kq_link(@inout w: Watcher, n: u32, parent: u32) {
        w.e.nodes[kx(n)].parent     = parent
        w.e.nodes[kx(n)].next       = w.e.nodes[kx(parent)].child
        w.e.nodes[kx(parent)].child = n
    }

    priv fn kq_unlink(@inout w: Watcher, n: u32) {
        const parent = w.e.nodes[kx(n)].parent
        if parent == NONE {
            return
        }

        if w.e.nodes[kx(parent)].child == n {
            w.e.nodes[kx(parent)].child = w.e.nodes[kx(n)].next
        } else {
            var at = w.e.nodes[kx(parent)].child
            while at != NONE && w.e.nodes[kx(at)].next != n {
                at = w.e.nodes[kx(at)].next
            }

            if at != NONE {
                w.e.nodes[kx(at)].next = w.e.nodes[kx(n)].next
            }
        }

        w.e.nodes[kx(n)].parent = NONE
        w.e.nodes[kx(n)].next   = NONE
    }

    // Frees `n` and everything under it: closing a descriptor drops its
    // registration and any event of it the kqueue still holds.
    priv fn kq_drop(@inout w: Watcher, n: u32) unsafe {
        if n == NONE || !w.e.nodes[kx(n)].live {
            return
        }

        kq_unlink(&w, n)
        const base = w.e.stack.size()
        w.e.stack.push(n)
        var k = base
        while k < w.e.stack.size() {
            w.e.nodes[kx(w.e.stack[k])].dying = true
            var c = w.e.nodes[kx(w.e.stack[k])].child
            while c != NONE {
                w.e.stack.push(c)
                c = w.e.nodes[kx(c)].next
            }

            k += 1
        }

        while w.e.stack.size() > base {
            const x = kx(w.e.stack[w.e.stack.size() - 1])
            w.e.stack.pop()
            // a pending node that goes is one less for an origin that stays
            const o = w.e.nodes[x].origin
            if w.e.nodes[x].pend && o != NONE && !w.e.nodes[kx(o)].dying {
                w.e.nodes[kx(o)].open -= 1
                if w.e.nodes[kx(o)].open == 0 {
                    w.e.ready.push(o)
                }
            }

            w.e.nodes[x].pend   = false
            w.e.nodes[x].owed   = false
            w.e.nodes[x].dying  = false
            w.e.nodes[x].origin = NONE
            w.e.nodes[x].open   = 0
            if w.e.nodes[x].fd != -1 {
                posix_libc::close(w.e.nodes[x].fd)
            }

            w.e.nodes[x].fd    = -1
            w.e.nodes[x].live  = false
            w.e.nodes[x].child = NONE
            w.e.nodes[x].name.clear()
            w.e.nodes[x].next = w.e.free
            w.e.free          = x as u32
            w.e.count -= 1
        }
    }

    priv fn os_drop(@inout w: Watcher, wi: usize) {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                ie_drop(&w, wi)
                return
            }
        }

        unsafe {
            eval if defined!(__APPLE__) {
                fse_close(&w, wi)
            }

            const r  = w.ws[wi].root
            const en = w.ws[wi].entry
            w.ws[wi].root  = NONE
            w.ws[wi].entry = NONE
            kq_drop(&w, en)
            kq_drop(&w, r)
            // held halves of this watch go with it
            for var s: usize = 0; s < PAIR_SLOTS; ++s {
                if w.pairs.used(s)
                    && w.pairs.b(s) == 0
                    && kx(w.pairs.a(s)) < w.e.nodes.size()
                    && w.e.nodes[kx(w.pairs.a(s))].watch == wi as u32 {
                    kq_drop(&w, w.pairs.a(s))
                    w.pairs.release(s)
                }
            }
        }
    }

    priv fn os_remove(@inout w: Watcher, @inout p: Poller, wi: usize) unsafe {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                ie_remove(&w, &p, wi)
                return
            }
        }

        w.ws[wi].live = false
        os_drop(&w, wi)
    }

    // Whether nothing of the backend's refers to watch `wi` any more: its
    // nodes, its stream, a held FSEvents half naming it.
    priv fn os_released(const w: Watcher, wi: usize) -> bool {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                return ie_released(w, wi)
            }
        }

        if w.ws[wi].root != NONE || w.ws[wi].entry != NONE {
            return false
        }

        eval if defined!(__APPLE__) {
            if wi < w.e.fse.streams.size() && w.e.fse.streams[wi] != 0 {
                return false
            }

            for var s: usize = 0; s < PAIR_SLOTS; ++s {
                if w.pairs.used(s) && w.pairs.b(s) != 0 && w.pairs.a(s) == wi as u32 {
                    return false
                }
            }
        }

        return true
    }

    // Opens the entry `name` in the directory open at `dirfd` for vnode
    // events: never a link, never something whose open could block or act
    // (a FIFO, a device). -1 when it gets no descriptor.
    priv fn kq_open_at(dirfd: i32, name: [const u8;], ty: u8) unsafe -> i32 {
        if ty != (FileType::File as u8) + 1 && ty != (FileType::Dir as u8) + 1 {
            return -1
        }

        var cp = CPath(OsStr::from_bytes(name))
        if cp.invalid() {
            return -1
        }

        eval if defined!(__APPLE__) {
            var flags = darwin_fcntl::O_EVTONLY | posix_fcntl::O_NOFOLLOW | posix_fcntl::O_CLOEXEC
        } else {
            var flags = posix_fcntl::O_RDONLY | posix_fcntl::O_NONBLOCK | posix_fcntl::O_NOFOLLOW | posix_fcntl::O_CLOEXEC
        }

        if ty == (FileType::Dir as u8) + 1 {
            flags = flags | posix_fcntl::O_DIRECTORY
        }

        loop {
            const fd = posix_libc::openat(dirfd, unsafe cp.c_ptr(), flags, 0)
            if fd != -1 || !cold::interrupted(cold::libc_code()) {
                return fd
            }
        }
    }

    // The type of `st` as FileType + 1.
    priv fn kq_type(const st: posix_types::Stat) -> u8 {
        return match st.st_mode & posix_misc::S_IFMT {
            case posix_misc::S_IFREG => (FileType::File as u8) + 1
            case posix_misc::S_IFDIR => (FileType::Dir as u8) + 1
            case posix_misc::S_IFLNK => (FileType::Symlink as u8) + 1
            default => (FileType::Other as u8) + 1
        }
    }

    // Lists the directory node `x` into `w.e.cur` (name, device, inode,
    // type); false when it cannot be read. For an `Entry` watch's anchor,
    // the entry's name alone.
    priv fn kq_list(@inout w: Watcher, x: u32) unsafe -> bool {
        w.e.cur.clear()
        const dfd  = w.e.nodes[kx(x)].fd
        const wi   = kx(w.e.nodes[kx(x)].watch)
        const only = w.ws[wi].scope == Scope::Entry
        var   dot  = CPath(OsStr::of("."))
        const fd = posix_libc::openat(
            dfd,
            unsafe dot.c_ptr(),
            posix_fcntl::O_RDONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC,
            0,
        )

        if fd == -1 {
            return false
        }

        try {
            var r = fs::DirReader::from_fd(fd)
            for ent in r {
                const name = ent.name.bytes()
                if only && !same_bytes(name, w.ws[wi].name) {
                    continue
                }

                var st: posix_types::Stat
                var cp                    = CPath(ent.name)
                if posix_libc::fstatat(
                    dfd,
                    unsafe cp.c_ptr(),
                    unsafe &st,
                    posix_fcntl::AT_SYMLINK_NOFOLLOW,
                ) != 0 {
                    // gone since the listing: the next change says so
                    continue
                }

                var e = Ent()
                for var k: usize = 0; k < name.size(); ++k {
                    e.name.push(name[k])
                }

                e.dev = kq_dev(st)
                e.ino = st.st_ino
                e.ty  = kq_type(st)
                w.e.cur.push(e)
            }
        } catch e {
            return false
        }

        return true
    }

    // Covers the entry `e` under directory node `x`: a node, its descriptor
    // registered before anything is reported, and for a directory of a
    // `Tree` everything in it. The node, or NONE when a limit stopped the watch.
    // `o`: NONE covers a new directory's whole subtree now (`fill`) or
    // through kq_fill's list; else the directory waits for a take's share
    // of the walk, and origin `o`'s Created (SELF: its own) waits for it.
    priv fn kq_cover(@inout w:   Watcher,
                     @inout out: Batch,
                     x:          u32,
                     name:       [const u8;],
                     dev:        u64,
                     ino:        u64,
                     ty:         u8,
                     fill:       bool,
                     o:          u32) unsafe -> u32 {
        const wi = kx(w.e.nodes[kx(x)].watch)
        if w.e.limit != 0 && w.e.count >= w.e.limit {
            stop_watch(&w, &out, wi, limit_error(0))
            return NONE
        }

        const n = kq_new(&w, wi, x, name)
        w.e.nodes[kx(n)].dev = dev
        w.e.nodes[kx(n)].ino = ino
        w.e.nodes[kx(n)].ty  = ty
        const fd = kq_open_at(w.e.nodes[kx(x)].fd, name, ty)
        // out of descriptors, the process's or the system's: the watch can
        // no longer cover its scope
        if fd == -1
            && (cold::libc_code() == posix_errno::EMFILE
                || cold::libc_code() == posix_errno::ENFILE) {
            stop_watch(&w, &out, wi, limit_error(cold::libc_code()))
            return NONE
        }

        if fd != -1 {
            w.e.nodes[kx(n)].fd = fd
            const code = kq_change(
                w.e.kq,
                fd as usize,
                kq_event::EVFILT_VNODE,
                kq_event::EV_ADD | kq_event::EV_CLEAR,
                KQ_NOTES,
                n as usize,
            )

            if code != 0 {
                stop_watch(&w, &out, wi, io_error(code))
                return NONE
            }
        }

        if ty == (FileType::Dir as u8) + 1 && w.ws[wi].scope == Scope::Tree {
            if fd == -1 {
                // a directory this process may not read stays uncovered
                kq_rescan(&w, &out, wi, x)
            } else if o != NONE {
                kq_pend(&w, n, if o == SELF => n else => o)
            } else if fill {
                kq_fill(&w, &out, n)
            } else {
                w.e.fill.push(n)
            }
        }

        return n
    }

    // Covers what the directory node `x` holds now; for a `Tree`, all the
    // way down. Each listing comes after the directory's registration.
    priv fn kq_fill(@inout w: Watcher, @inout out: Batch, top: u32) unsafe {
        const wi   = kx(w.e.nodes[kx(top)].watch)
        const base = w.e.fill.size()
        w.e.fill.push(top)
        // a work list, not recursion: a deep tree costs no stack
        while w.e.fill.size() > base && w.ws[wi].live {
            const x = w.e.fill[w.e.fill.size() - 1]
            w.e.fill.pop()
            if !w.e.nodes[kx(x)].live {
                continue
            }

            if !kq_list(&w, x) {
                kq_rescan(
                    &w,
                    &out,
                    wi,
                    if w.e.nodes[kx(x)].parent == NONE => x else => w.e.nodes[kx(x)].parent,
                )

                continue
            }

            var mine: [Ent] = w.e.cur
            w.e.cur = []
            for var i: usize = 0; i < mine.size() && w.ws[wi].live; ++i {
                kq_cover(
                    &w,
                    &out,
                    x,
                    mine[i].name,
                    mine[i].dev,
                    mine[i].ino,
                    mine[i].ty,
                    false,
                    NONE,
                )
            }

            w.e.cur = mine
        }

        w.e.fill.truncate(base)
    }

    priv fn kq_rescan(@inout w: Watcher, @inout out: Batch, wi: usize, x: u32) {
        // under an origin that waits, its Created reports it
        if kq_quiet(w, x) {
            return
        }

        const a = out.mark()
        put_path(&w, &out, x, b"")
        out.push(K_RESCAN, w.ws[wi].id, null, a, a)
    }

    // The directory node `x` changed: its listing now against its nodes.
    priv fn kq_relist(@inout w: Watcher, @inout out: Batch, x: u32) unsafe {
        const wi = kx(w.e.nodes[kx(x)].watch)
        if !kq_list(&w, x) {
            kq_rescan(&w, &out, wi, x)
            return
        }

        w.e.old.clear()
        var c = w.e.nodes[kx(x)].child
        while c != NONE {
            var e = Ent()
            for var k: usize = 0; k < w.e.nodes[kx(c)].name.size(); ++k {
                e.name.push(w.e.nodes[kx(c)].name[k])
            }

            e.dev  = w.e.nodes[kx(c)].dev
            e.ino  = w.e.nodes[kx(c)].ino
            e.ty   = w.e.nodes[kx(c)].ty
            e.node = c
            w.e.old.push(e)
            c = w.e.nodes[kx(c)].next
        }

        if w.ws[wi].scope == Scope::Entry && w.ws[wi].entry != NONE && w.e.old.size() == 0 {
            // the entry is kept out of the anchor's list
            const en = w.ws[wi].entry
            var   e  = Ent()
            for var k: usize = 0; k < w.ws[wi].name.size(); ++k {
                e.name.push(w.ws[wi].name[k])
            }

            e.dev  = w.e.nodes[kx(en)].dev
            e.ino  = w.e.nodes[kx(en)].ino
            e.node = en
            w.e.old.push(e)
        }

        compare(w.e.old, w.e.cur, &w.e.diff)
        var old:  [Ent]  = w.e.old
        var cur:  [Ent]  = w.e.cur
        var diff: [Diff] = w.e.diff
        w.e.old  = []
        w.e.cur  = []
        w.e.diff = []
        for var i: usize = 0; i < diff.size() && w.ws[wi].live; ++i {
            kq_apply(&w, &out, wi, x, diff[i], old, cur)
        }

        w.e.old  = old
        w.e.cur  = cur
        w.e.diff = diff
    }

    priv fn kq_type_of(ty: u8) -> FileType? {
        if ty == 0 {
            return null
        }

        return (ty - 1) as FileType
    }

    priv fn kq_apply(@inout w:   Watcher,
                     @inout out: Batch,
                     wi:         usize,
                     x:          u32,
                     d:          Diff,
                     const old:  [Ent],
                     const cur:  [Ent]) unsafe {
        const entry = w.ws[wi].scope == Scope::Entry
        if !entry && d.kind != D_REMOVED && d.kind != D_DROPPED {
            // a half held about the name this one now carries goes first;
            // one with this entry's own inode is its partner, and stays
            kq_path_of(&w, x, cur[d.cur].name)
            var path: [u8] = w.e.text
            w.e.text = []
            for var s: usize = 0; s < PAIR_SLOTS; ++s {
                if w.pairs.used(s)
                    && os_half_owner(w, s) == wi as u32
                    && same_bytes(w.pairs.name(s), path)
                    && !(w.pairs.b(s) == 0 && w.pairs.key(s) == cur[d.cur].ino) {
                    kq_flush(&w, &out, s)
                }
            }

            w.e.text = path
        }

        match d.kind {
            case D_RENAMED {
                const n = old[d.old].node
                if entry {
                    // the entry is the one name: it left under another, or came
                    kq_entry_change(&w, &out, wi, x, cur[d.cur])
                    return
                }

                // under an origin that waits, or one itself: its Created
                // comes later, at the new name
                const quiet = kq_quiet(w, n)
                const a     = out.mark()
                put_path(&w, &out, n, b"")
                const b = out.mark()
                kq_unlink(&w, n)
                w.e.nodes[kx(n)].name.clear()
                for var k: usize = 0; k < cur[d.cur].name.size(); ++k {
                    w.e.nodes[kx(n)].name.push(cur[d.cur].name[k])
                }

                kq_link(&w, n, x)
                put_path(&w, &out, n, b"")
                if quiet {
                    out.truncate_text(a)
                } else {
                    out.push(
                        K_RENAMED,
                        w.ws[wi].id,
                        kq_type_of(w.e.nodes[kx(n)].ty),
                        a,
                        b,
                    )
                }

                return
            } case D_DROPPED {
                kq_drop(&w, old[d.old].node)
                return
            } case D_REMOVED {
                const n = old[d.old].node
                if entry {
                    kq_entry_gone(&w, &out, wi)
                    return
                }

                // it may have moved to another directory of the watch: held,
                // keyed by its inode, for PAIR_WINDOW
                var s = w.pairs.free() ?? PAIR_SLOTS
                if s == PAIR_SLOTS {
                    s = w.pairs.oldest() ?? 0
                    kq_flush(&w, &out, s)
                }

                const a = out.mark()
                put_path(&w, &out, n, b"")
                var   path: [u8]
                const t:    [const u8;] = out.text_view(a)
                for var k: usize = 0; k < t.size(); ++k {
                    path.push(t[k])
                }

                out.truncate_text(a)
                const quiet = kq_quiet(w, n)
                kq_unlink(&w, n)
                w.e.nodes[kx(n)].held = true
                w.e.nodes[kx(n)].hq   = quiet
                w.pairs.hold(
                    s,
                    w.e.nodes[kx(n)].ino,
                    n,
                    0,
                    path,
                    time::monotonic_ns() + PAIR_WINDOW,
                )

                return
            }
            default { }
        }

        if entry {
            kq_entry_change(&w, &out, wi, x, cur[d.cur])
            return
        }

        if d.kind == D_CHANGED {
            kq_drop(&w, old[d.old].node)
        }

        // a held half with this inode: the other end of a rename across directories
        const e     = d.cur
        const s?    = w.pairs.find(cur[e].ino)
        const quiet = kq_quiet(w, x)
        if s != null
            && w.pairs.b(s) == 0
            && w.e.nodes[kx(w.pairs.a(s))].dev == cur[e].dev
            && w.e.nodes[kx(w.pairs.a(s))].watch == wi as u32
            && (quiet || w.e.nodes[kx(w.pairs.a(s))].hq || kq_waits(&w, w.pairs.a(s))) {
            // one end where events are held back, or a subtree still being
            // covered: the halves are not matched, and the entry is covered
            // anew below (Removed, then Created when covered)
            kq_flush(&w, &out, s)
        } else if s != null
            && w.pairs.b(s) == 0
            && w.e.nodes[kx(w.pairs.a(s))].dev == cur[e].dev
            && w.e.nodes[kx(w.pairs.a(s))].watch == wi as u32 {
            const n = w.pairs.a(s)
            const a = out.mark()
            out.put(w.pairs.name(s))
            const b = out.mark()
            w.pairs.release(s)
            w.e.nodes[kx(n)].held = false
            w.e.nodes[kx(n)].name.clear()
            for var k: usize = 0; k < cur[e].name.size(); ++k {
                w.e.nodes[kx(n)].name.push(cur[e].name[k])
            }

            kq_link(&w, n, x)
            put_path(&w, &out, n, b"")
            out.push(K_RENAMED, w.ws[wi].id, kq_type_of(cur[e].ty), a, b)
            return
        }

        // a new directory is listed by the walk, a share per take, and its
        // Created waits for its whole subtree; under an origin that waits,
        // it is one more node for that origin
        var o = SELF
        if quiet {
            o = kq_origin_above(w, x)
        }

        const n = kq_cover(
            &w,
            &out,
            x,
            cur[e].name,
            cur[e].dev,
            cur[e].ino,
            cur[e].ty,
            false,
            o,
        )

        if n != NONE && w.ws[wi].live && !w.e.nodes[kx(n)].pend {
            kq_emit(&w, &out, K_CREATED, wi, n, kq_type_of(cur[e].ty))
        }
    }

    // --- the walk: new directories covered a share per take ---

    // Directory `n` waits to be listed; origin `o`'s Created waits for it.
    priv fn kq_pend(@inout w: Watcher, n: u32, o: u32) {
        w.e.nodes[kx(n)].pend   = true
        w.e.nodes[kx(n)].origin = o
        w.e.nodes[kx(o)].open += 1
        if o == n {
            w.e.nodes[kx(n)].owed = true
        }

        w.e.walk.push(n)
    }

    // Whether an event at `n` is held back: `n` or a directory above it
    // waits to be listed, or is an origin whose subtree is not covered yet.
    priv fn kq_quiet(const w: Watcher, n: u32) -> bool {
        var x = n
        while x != NONE {
            if w.e.nodes[kx(x)].pend || w.e.nodes[kx(x)].open != 0 {
                return true
            }

            x = w.e.nodes[kx(x)].parent
        }

        return false
    }

    // The origin a directory appearing under the quiet `x` waits with.
    priv fn kq_origin_above(const w: Watcher, x: u32) -> u32 {
        var y = x
        while y != NONE {
            if w.e.nodes[kx(y)].pend {
                return w.e.nodes[kx(y)].origin
            }

            if w.e.nodes[kx(y)].open != 0 {
                return y
            }

            y = w.e.nodes[kx(y)].parent
        }

        return SELF
    }

    // Whether anything in the subtree of `n` waits for the walk.
    priv fn kq_waits(@inout w: Watcher, n: u32) -> bool {
        const base = w.e.stack.size()
        w.e.stack.push(n)
        var k     = base
        var found = false
        while k < w.e.stack.size() && !found {
            const y = w.e.stack[k]
            found = w.e.nodes[kx(y)].pend || w.e.nodes[kx(y)].open != 0
            var c = w.e.nodes[kx(y)].child
            while c != NONE {
                w.e.stack.push(c)
                c = w.e.nodes[kx(c)].next
            }

            k += 1
        }

        w.e.stack.truncate(base)
        return found
    }

    // Lists pending directories until the queue or the share is spent
    // (the budget Linux's walk has). Each listing comes after its
    // directory's registration, so nothing made after it is missed.
    priv fn kq_walk(@inout w: Watcher, @inout out: Batch) unsafe {
        kq_ready(&w, &out)
        w.e.walk.start()
        loop {
            const x = w.e.walk.next(WALK_DIRS, WALK_ENTRIES)
            if x == NONE {
                break
            }

            if !w.e.nodes[kx(x)].live || !w.e.nodes[kx(x)].pend {
                continue
            }

            const wi          = kx(w.e.nodes[kx(x)].watch)
            var   mine: [Ent] = []
            var   read        = kq_list(&w, x)
            if read {
                mine    = w.e.cur
                w.e.cur = []
            }

            w.e.walk.listed(mine.size())
            const o = w.e.nodes[kx(x)].origin
            for var i: usize = 0; i < mine.size() && w.ws[wi].live && w.e.nodes[kx(x)].live; ++i {
                kq_cover(
                    &w,
                    &out,
                    x,
                    mine[i].name,
                    mine[i].dev,
                    mine[i].ino,
                    mine[i].ty,
                    false,
                    o,
                )
            }

            if read {
                w.e.cur = mine
            }

            // covered; one that could not be read stays uncovered, and its
            // origin's Created, after which the program walks it, is the report
            if w.e.nodes[kx(x)].live && w.e.nodes[kx(x)].pend {
                w.e.nodes[kx(x)].pend   = false
                w.e.nodes[kx(x)].origin = NONE
                kq_settle(&w, &out, o)
            }
        }

        w.e.walk.end()
    }

    // One node origin `o` waited for is covered.
    priv fn kq_settle(@inout w: Watcher, @inout out: Batch, o: u32) unsafe {
        w.e.nodes[kx(o)].open -= 1
        if w.e.nodes[kx(o)].open == 0 {
            kq_deliver(&w, &out, o)
        }
    }

    // Every node under origin `o` is covered: its Created.
    priv fn kq_deliver(@inout w: Watcher, @inout out: Batch, o: u32) unsafe {
        if !w.e.nodes[kx(o)].live || !w.e.nodes[kx(o)].owed || w.e.nodes[kx(o)].open != 0 {
            return
        }

        w.e.nodes[kx(o)].owed = false
        const wi = kx(w.e.nodes[kx(o)].watch)
        if w.ws[wi].live && !kq_detached(w, wi, o) {
            kq_emit(&w, &out, K_CREATED, wi, o, FileType::Dir)
        }
    }

    // The origins kq_drop left with nothing to wait for report now.
    priv fn kq_ready(@inout w: Watcher, @inout out: Batch) unsafe {
        while w.e.ready.size() != 0 {
            const o = w.e.ready[w.e.ready.size() - 1]
            w.e.ready.pop()
            kq_deliver(&w, &out, o)
        }
    }

    // flush_held's hooks: a half belongs to its watch, and names a path
    // below the watch's root
    priv fn os_half_owner(const w: Watcher, s: usize) -> u32 {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                return ie_half_owner(w, s)
            }
        }

        if w.pairs.b(s) != 0 {
            return w.pairs.a(s)
        }

        return w.e.nodes[kx(w.pairs.a(s))].watch
    }

    priv fn os_flush_half(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                ie_flush_half(&w, &out, s)
                return
            }
        }

        kq_flush(&w, &out, s)
    }

    // The path of name `name` in directory node `x`, below the watch's root,
    // into `w.e.text`.
    priv fn kq_path_of(@inout w: Watcher, x: u32, name: [const u8;]) {
        var b = Batch()
        put_path(&w, &b, x, b"")
        w.e.text.clear()
        const t = b.text_view(0)
        for var k: usize = 0; k < t.size(); ++k {
            w.e.text.push(t[k])
        }

        if w.e.text.size() != 0 {
            w.e.text.push(0x2F)
        }

        for var k: usize = 0; k < name.size(); ++k {
            w.e.text.push(name[k])
        }
    }

    // A held half whose partner did not come: Removed, and its node goes.
    priv fn kq_flush(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        if w.pairs.b(s) != 0 {
            eval if defined!(__APPLE__) {
                fse_flush(&w, &out, s)
            }

            w.pairs.release(s)
            return
        }

        const n  = w.pairs.a(s)
        const wi = kx(w.e.nodes[kx(n)].watch)
        if w.ws[wi].live && !w.e.nodes[kx(n)].hq {
            const a = out.mark()
            out.put(w.pairs.name(s))
            out.push(
                K_REMOVED,
                w.ws[wi].id,
                kq_type_of(w.e.nodes[kx(n)].ty),
                a,
                a,
            )
        }

        w.pairs.release(s)
        kq_drop(&w, n)
    }

    priv fn kq_expire(@inout w: Watcher, @inout out: Batch) unsafe {
        const now = time::monotonic_ns()
        loop {
            const s? = w.pairs.expired(now)
            if s == null {
                return
            }

            kq_flush(&w, &out, s)
        }
    }

    // The timer at the first held half's deadline.
    priv fn kq_rearm(@inout w: Watcher) unsafe {
        const d? = w.pairs.earliest()
        if d == null || d == w.e.timed {
            return
        }

        const now     = time::monotonic_ns()
        var   ms: i64 = 1
        if d > now {
            ms = ((d - now + 999999) / 1000000) as i64
        }

        // a one-shot timer of `ms` milliseconds, the unit all three default to
        var k = poll::kev(
            KQ_TIMER,
            kq_event::EVFILT_TIMER,
            kq_event::EV_ADD | kq_event::EV_ONESHOT,
            0,
            0,
        )

        eval if defined!(__APPLE__) {
            k.data = ms as isize
        } else {
            k.data = ms
        }

        poll::kq_call(w.e.kq, unsafe &k, 1, &null, 0, &null)
        w.e.timed = d
    }

    // The entry of an `Entry` watch is `e` now (it came, or another file took the name).
    priv fn kq_entry_change(@inout w:   Watcher,
                            @inout out: Batch,
                            wi:         usize,
                            x:          u32,
                            const e:    Ent) unsafe {
        if w.ws[wi].entry != NONE {
            kq_drop(&w, w.ws[wi].entry)
            w.ws[wi].entry = NONE
        }

        const n = kq_new(&w, wi, NONE, e.name)
        w.e.nodes[kx(n)].dev = e.dev
        w.e.nodes[kx(n)].ino = e.ino
        w.e.nodes[kx(n)].ty  = e.ty
        w.ws[wi].entry       = n
        const what = w.ws[wi].what
        if what.content || what.metadata {
            const fd = kq_open_at(w.e.nodes[kx(x)].fd, e.name, e.ty)
            if fd != -1 {
                w.e.nodes[kx(n)].fd = fd
                kq_change(
                    w.e.kq,
                    fd as usize,
                    kq_event::EVFILT_VNODE,
                    kq_event::EV_ADD | kq_event::EV_CLEAR,
                    KQ_NOTES,
                    n as usize,
                )
            }
        }

        const a = out.mark()
        out.push(K_CREATED, w.ws[wi].id, kq_type_of(e.ty), a, a)
    }

    priv fn kq_entry_gone(@inout w: Watcher, @inout out: Batch, wi: usize) unsafe {
        if w.ws[wi].entry != NONE {
            kq_drop(&w, w.ws[wi].entry)
            w.ws[wi].entry = NONE
        }

        const a = out.mark()
        out.push(K_REMOVED, w.ws[wi].id, null, a, a)
    }

    // --- events ---

    priv fn kq_emit(@inout w:   Watcher,
                    @inout out: Batch,
                    kind:       u8,
                    wi:         usize,
                    n:          u32,
                    ty:         FileType?) {
        // under an origin that waits, its Created reports it (I3)
        if !w.ws[wi].live || kq_quiet(w, n) {
            return
        }

        const a = out.mark()
        if w.ws[wi].scope != Scope::Entry {
            put_path(&w, &out, n, b"")
        }

        out.push(kind, w.ws[wi].id, ty, a, a)
    }

    // --- add ---

    priv fn os_add(@inout w: Watcher, @inout p: Poller, wi: usize, path: OsStr) unsafe panic(FsError!) {
        eval if defined!(__FreeBSD__) {
            if w.ino {
                ie_add(&w, &p, wi, path)
                return
            }
        }

        const scope  = w.ws[wi].scope
        var   anchor = OsString()
        if scope == Scope::Entry {
            anchor = entry_anchor(&w, wi, path)
        } else {
            anchor = fs::canonicalize(path)
        }

        const ab = anchor.bytes()
        for var k: usize = 0; k < ab.size(); ++k {
            w.ws[wi].path.push(ab[k])
        }

        eval if defined!(__APPLE__) {
            if scope != Scope::Entry {
                fse_add(&w, wi)
                return
            }
        }

        // the anchor, held open and registered
        var cp = CPath(anchor.as_os_str())
        eval if defined!(__APPLE__) {
            const dflags = darwin_fcntl::O_EVTONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC
        } else {
            const dflags = posix_fcntl::O_RDONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC
        }

        var fd: i32 = -1
        loop {
            fd = posix_libc::openat(
                posix_fcntl::AT_FDCWD,
                unsafe cp.c_ptr(),
                dflags,
                0,
            )

            if fd != -1 {
                break
            }

            cold::fs_errno_intr()
        }

        if w.e.limit != 0 && w.e.count >= w.e.limit {
            posix_libc::close(fd)
            panic limit_error(0)
        }

        const r = kq_new(&w, wi, NONE, b"")
        w.e.nodes[kx(r)].fd = fd
        w.e.nodes[kx(r)].ty = (FileType::Dir as u8) + 1
        var st: posix_types::Stat
        posix_libc::fstat(fd, unsafe &st)
        w.e.nodes[kx(r)].dev = kq_dev(st)
        w.e.nodes[kx(r)].ino = st.st_ino
        w.ws[wi].root        = r
        const code = kq_change(
            w.e.kq,
            fd as usize,
            kq_event::EVFILT_VNODE,
            kq_event::EV_ADD | kq_event::EV_CLEAR,
            KQ_NOTES,
            r as usize,
        )

        if code != 0 {
            kq_drop(&w, r)
            w.ws[wi].root = NONE
            cold::fail_fs(code)
        }

        if scope == Scope::Entry {
            if kq_list(&w, r) && w.e.cur.size() != 0 {
                var e = Ent()
                for var k: usize = 0; k < w.e.cur[0].name.size(); ++k {
                    e.name.push(w.e.cur[0].name[k])
                }

                e.dev = w.e.cur[0].dev
                e.ino = w.e.cur[0].ino
                e.ty  = w.e.cur[0].ty
                var none = Batch()
                kq_entry_change(&w, &none, wi, r, e)
            }
        } else {
            // `Children` covers the anchor's entries, `Tree` everything below
            kq_fill(&w, &w.late, r)
        }

        if w.add_err != null {
            const e = w.add_err ?? limit_error(0)
            w.ws[wi].live = false
            os_drop(&w, wi)
            panic e
        }

        // what the add queued (a Rescan of a directory it could not read)
        // needs a take: the private kqueue's user event makes one
        if w.late.count() != 0 {
            kq_change(
                w.e.kq,
                KQ_USER,
                kq_event::EVFILT_USER,
                0,
                kq_event::NOTE_TRIGGER,
                0,
            )
        }
    }
}

// --- macOS: FSEvents for `Children` and `Tree` -------------------------------

eval if defined!(__APPLE__) {
    // One record the callback copies for the poller's thread: the watch's
    // index, the flags, the file id, the path's length, then the path.
    priv eval FSE_HEAD: usize = 20

    // What one stream's callback needs: where its watcher's ring is, and
    // which watch it serves.
    prot class FseInfo {
        pub var fse:   unsafe *Fse = &null
        pub var watch: u32         = 0

        pub fn FseInfo(self) { }
    }

    prot class Fse {
        pub var queue:   unsafe *void      = &null
        pub var kq:      i32               = -1
        pub var lock:    u32               = 0 // the ring's spin lock: the callback's thread and the poller's
        pub var ring:    [u8] // records; never past its capacity, so the callback never allocates
        pub var spare:   [u8]
        pub var lost:    [bool] // per watch: the full ring dropped its records
        pub var anylost: bool              = false
        pub var streams: [usize] // per watch: its stream, 0 none
        pub var infos:   [unsafe *FseInfo] // per watch: its callback's info
        pub var pdev:    [u64] // per watch: the anchor's parent, device and inode
        pub var pino:    [u64]
        pub var real:    [u8] // scratch: a record's path
        pub var kinds:   [u8]

        pub fn Fse(self) { }

        @copy fn Fse(self, const other: Self) = delete
        @move fn Fse(self, other: Self) = delete
    }

    priv fn fse_lock(@inout f: Fse) {
        while __builtin_atomic_exchange(&f.lock, 1, MemoryOrder::Acquire) != 0 { }
    }

    priv fn fse_unlock(@inout f: Fse) {
        __builtin_atomic_store(&f.lock, 0, MemoryOrder::Release)
    }

    priv fn fse_open(@inout w: Watcher) unsafe {
        w.e.fse.kq    = w.e.kq
        w.e.fse.queue = fse::watch_queue_create()
        w.e.fse.ring.clear()
        w.e.fse.spare.clear()
        w.e.fse.ring.reserve(4 * w.limits.buffer_bytes)
        w.e.fse.spare.reserve(4 * w.limits.buffer_bytes)
        w.e.fse.lost.clear()
        w.e.fse.anylost = false
        w.e.fse.streams.clear()
        w.e.fse.infos.clear()
    }

    // The stream's callback, on the watcher's dispatch queue: copies each
    // record into the ring and wakes the poller's thread when the ring was
    // empty. A full ring drops the record and marks its watch for a rescan.
    priv fn fse_callback(stream: unsafe *const void,
                         info:   unsafe *void,
                         count:  u64,
                         paths:  unsafe *void,
                         flags:  unsafe *const u32,
                         ids:    unsafe *const u64) {
        unsafe {
            const unsafe *fi             = info as unsafe *FseInfo
            const unsafe *f              = fi->fse
            var          buf: [u8; 1040]
            fse_lock(&*f)
            const was_empty = f->ring.size() == 0
            for var i: usize = 0; i < (count as usize); ++i {
                var id: u64 = 0
                const len = fse::fsevents_record(
                    paths,
                    i,
                    &buf[0] as unsafe *u8 as unsafe *c_char,
                    1024,
                    unsafe &id,
                )

                if len < 0 {
                    continue
                }

                const need = FSE_HEAD + len as usize
                if f->ring.size() + need > f->ring.capacity() {
                    // one flag: one Rescan, and no allocation on this thread
                    f->lost[fi->watch as usize] = true
                    f->anylost                  = true
                    continue
                }

                fse_put32(&f->ring, fi->watch)
                fse_put32(&f->ring, *(flags + i))
                fse_put32(&f->ring, (id & 0xFFFFFFFF) as u32)
                fse_put32(&f->ring, (id >> 32) as u32)
                fse_put32(&f->ring, len as u32)
                for var k: usize = 0; k < (len as usize); ++k {
                    f->ring.push(buf[k])
                }
            }

            const wake = was_empty && (f->ring.size() != 0 || f->anylost)
            fse_unlock(&*f)
            if wake {
                kq_change(
                    f->kq,
                    KQ_USER,
                    kq_event::EVFILT_USER,
                    0,
                    kq_event::NOTE_TRIGGER,
                    0,
                )
            }
        }
    }

    priv fn fse_put32(@inout b: [u8], v: u32) {
        b.push((v & 0xFF) as u8)
        b.push(((v >> 8) & 0xFF) as u8)
        b.push(((v >> 16) & 0xFF) as u8)
        b.push(((v >> 24) & 0xFF) as u8)
    }

    priv fn fse_get32(const b: [u8], at: usize) -> u32 {
        return (b[at] as u32) | ((b[at + 1] as u32) << 8) | ((b[at + 2] as u32) << 16) | ((b[at + 3] as u32) << 24)
    }

    // One stream per watch, on the anchor's resolved path, 10 ms latency.
    priv fn fse_add(@inout w: Watcher, wi: usize) unsafe panic(FsError!) {
        while w.e.fse.streams.size() <= wi {
            w.e.fse.streams.push(0)
            w.e.fse.infos.push(&null)
            w.e.fse.pdev.push(0)
            w.e.fse.pino.push(0)
            // grown under the lock: a running callback reads it
            fse_lock(&w.e.fse)
            w.e.fse.lost.push(false)
            fse_unlock(&w.e.fse)
        }

        var st: posix_types::Stat
        var cp                    = CPath(OsStr::from_bytes(w.ws[wi].path))
        if posix_libc::fstatat(
            posix_fcntl::AT_FDCWD,
            unsafe cp.c_ptr(),
            unsafe &st,
            0,
        ) != 0 {
            cold::fs_errno()
        }

        if (st.st_mode & posix_misc::S_IFMT) != posix_misc::S_IFDIR {
            panic IoError { kind: ErrorKind::NotADirectory, code: posix_errno::ENOTDIR }
        }

        // the anchor's identity, and a descriptor that follows it (O_EVTONLY
        // does not keep its volume from unmounting), for RootChanged
        const r = kq_new(&w, wi, NONE, b"")
        w.e.nodes[kx(r)].dev = kq_dev(st)
        w.e.nodes[kx(r)].ino = st.st_ino
        w.e.nodes[kx(r)].ty  = (FileType::Dir as u8) + 1
        w.e.nodes[kx(r)].fd = posix_libc::openat(
            posix_fcntl::AT_FDCWD,
            unsafe cp.c_ptr(),
            darwin_fcntl::O_EVTONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC,
            0,
        )

        w.ws[wi].root = r
        const p:  [const u8;] = w.ws[wi].path
        const cut             = split_last(p, 0x2F)
        if cut > 1 {
            var pc = CPath(OsStr::from_bytes(p[0..(cut - 1)]))
            var ps: posix_types::Stat
            if posix_libc::fstatat(
                posix_fcntl::AT_FDCWD,
                unsafe pc.c_ptr(),
                unsafe &ps,
                0,
            ) == 0 {
                w.e.fse.pdev[wi] = kq_dev(ps)
                w.e.fse.pino[wi] = ps.st_ino
            }
        }

        if !fse_start(&w, wi) {
            kq_drop(&w, r)
            w.ws[wi].root = NONE
            panic Unsupported { code: 0 }
        }
    }

    // A stream on watch `wi`'s anchor path; false when none can be made.
    priv fn fse_start(@inout w: Watcher, wi: usize) unsafe -> bool {
        var          cp    = CPath(OsStr::from_bytes(w.ws[wi].path))
        var          *made = @create FseInfo()
        const unsafe *fi   = unsafe (made as unsafe *FseInfo)
        fi->fse   = unsafe &w.e.fse
        fi->watch = wi as u32
        const flags = fse_flags::FSE_CREATE_USE_CF_TYPES | fse_flags::FSE_CREATE_USE_EXTENDED_DATA | fse_flags::FSE_CREATE_FILE_EVENTS | fse_flags::FSE_CREATE_NO_DEFER | fse_flags::FSE_CREATE_WATCH_ROOT
        const unsafe *s = fse::fsevents_open(
            fse_callback,
            fi as unsafe *void,
            unsafe cp.c_ptr(),
            0.01,
            flags,
            w.e.fse.queue,
        )

        if s == &null {
            @destroy made
            return false
        }

        w.e.fse.streams[wi] = s as usize
        w.e.fse.infos[wi]   = fi
        return true
    }

    // RootChanged: the anchor, or a directory above it, moved or went.
    // The anchor itself removed, renamed, or moved to another parent ends
    // the watch (W-6); a directory above it renamed moves the stream to the
    // anchor's new path, and what happened meanwhile is a Rescan.
    priv fn fse_follow(@inout w: Watcher, @inout out: Batch, wi: usize) unsafe {
        const rn                     = w.ws[wi].root
        const fd                     = w.e.nodes[kx(rn)].fd
        var   buf: [u8; 1040]
        var   st:  posix_types::Stat
        const gone = IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT }
        if fd == -1
            || kq_libc::fcntl_getpath(
                fd,
                &buf[0] as unsafe *u8 as unsafe *c_char,
            ) != 0
            || posix_libc::fstat(fd, unsafe &st) != 0
            || st.st_nlink == 0 {
            stop_watch(&w, &out, wi, gone)
            return
        }

        var n: usize = 0
        while n < 1024 && buf[n] != 0 {
            n += 1
        }

        const now: [const u8;] = buf[0..n]
        if same_bytes(now, w.ws[wi].path) {
            return
        }

        const cut                     = split_last(now, 0x2F)
        const old:  [const u8;]       = w.ws[wi].path
        const oname                   = old[split_last(old, 0x2F)..old.size()]
        var   ps:   posix_types::Stat
        var pc = CPath(
            OsStr::from_bytes(now[0..(if cut > 1 => cut - 1 else => 1)]),
        )

        if !same_bytes(now[cut..n], oname)
            || posix_libc::fstatat(
                posix_fcntl::AT_FDCWD,
                unsafe pc.c_ptr(),
                unsafe &ps,
                0,
            ) != 0
            || kq_dev(ps) != w.e.fse.pdev[wi]
            || ps.st_ino != w.e.fse.pino[wi] {
            stop_watch(&w, &out, wi, gone)
            return
        }

        fse_close(&w, wi)
        w.ws[wi].path.clear()
        for var k: usize = 0; k < n; ++k {
            w.ws[wi].path.push(buf[k])
        }

        if !fse_start(&w, wi) {
            stop_watch(
                &w,
                &out,
                wi,
                IoError { kind: ErrorKind::Unsupported, code: 0 },
            )

            return
        }

        const a = out.mark()
        out.push(K_RESCAN, w.ws[wi].id, null, a, a)
    }

    // Ends the stream of watch `wi`; no callback for it runs after.
    priv fn fse_close(@inout w: Watcher, wi: usize) unsafe {
        if wi >= w.e.fse.streams.size() || w.e.fse.streams[wi] == 0 {
            return
        }

        fse::fsevents_close(w.e.fse.streams[wi] as unsafe *void)
        fse::watch_queue_drain(w.e.fse.queue)
        // records of the stream not taken yet would go to a watch that
        // gets this slot later
        fse_lock(&w.e.fse)
        var at:   usize = 0
        var keep: usize = 0
        while at + FSE_HEAD <= w.e.fse.ring.size() {
            const len = FSE_HEAD + fse_get32(w.e.fse.ring, at + 16) as usize
            if fse_get32(w.e.fse.ring, at) as usize != wi {
                for var k: usize = 0; k < len; ++k {
                    w.e.fse.ring[keep + k] = w.e.fse.ring[at + k]
                }

                keep += len
            }

            at += len
        }

        w.e.fse.ring.truncate(keep)
        // nor may its lost records: a watch in this slot later would get a
        // Rescan for nothing
        if wi < w.e.fse.lost.size() {
            w.e.fse.lost[wi] = false
        }

        fse_unlock(&w.e.fse)
        @destroy unsafe (w.e.fse.infos[wi] as *FseInfo)
        w.e.fse.streams[wi] = 0
        w.e.fse.infos[wi]   = &null
    }

    priv fn fse_close_all(@inout w: Watcher) unsafe {
        for var wi: usize = 0; wi < w.e.fse.streams.size(); ++wi {
            fse_close(&w, wi)
        }

        if w.e.fse.queue != &null {
            fse::watch_queue_release(w.e.fse.queue)
            w.e.fse.queue = &null
        }
    }

    // The poller's side: takes the ring's records and turns them into events.
    priv fn fse_drain(@inout w: Watcher, @inout out: Batch) unsafe {
        fse_lock(&w.e.fse)
        var recs: [u8] = w.e.fse.ring
        w.e.fse.ring  = w.e.fse.spare
        w.e.fse.spare = []
        var lost = false
        if w.e.fse.anylost {
            for var wi: usize = 0; wi < w.e.fse.lost.size(); ++wi {
                if w.e.fse.lost[wi] {
                    w.e.fse.lost[wi] = false
                    if w.ws[wi].live {
                        const a = out.mark()
                        out.push(K_RESCAN, w.ws[wi].id, null, a, a)
                    }
                }
            }

            w.e.fse.anylost = false
        }

        fse_unlock(&w.e.fse)

        var at: usize = 0
        while at + FSE_HEAD <= recs.size() {
            const wi    = fse_get32(recs, at) as usize
            const flags = fse_get32(recs, at + 4)
            const id = (fse_get32(recs, at + 8) as u64) | ((fse_get32(
                recs,
                at + 12,
            ) as u64) << 32)
            const len               = fse_get32(recs, at + 16) as usize
            const view: [const u8;] = recs
            fse_record(
                &w,
                &out,
                wi,
                flags,
                id,
                view[(at + FSE_HEAD)..(at + FSE_HEAD + len)],
            )

            at += FSE_HEAD + len
        }

        recs.clear()
        w.e.fse.spare = recs
    }

    // One FSEvents record of watch `wi` about the absolute `path`.
    priv fn fse_record(@inout w:   Watcher,
                       @inout out: Batch,
                       wi:         usize,
                       flags:      u32,
                       id:         u64,
                       path:       [const u8;]) unsafe {
        if wi >= w.ws.size() || !w.ws[wi].live {
            return
        }

        // FSEvents gives resolved paths: the anchor's own is stripped; a path
        // on the data volume comes with its firmlink's prefix
        const root: [const u8;] = w.ws[wi].path
        var   at?               = fse_under(path, root)
        if at == null {
            const data = b"/System/Volumes/Data"
            if path.size() > data.size() && same_bytes(path[0..data.size()], data) {
                at = fse_under(path[data.size()..path.size()], root)
                if at != null {
                    at = at + data.size()
                }
            }
        }

        if at == null {
            // a loss the OS reports about a path above the anchor is a loss in it
            if (flags & (fse_flags::FSE_MUST_SCAN_SUB_DIRS | fse_flags::FSE_USER_DROPPED | fse_flags::FSE_KERNEL_DROPPED)) != 0 {
                const a = out.mark()
                out.push(K_RESCAN, w.ws[wi].id, null, a, a)
            } else if (flags & fse_flags::FSE_ROOT_CHANGED) != 0 {
                fse_follow(&w, &out, wi)
            }

            return
        }

        var rel = path[(at ?? 0)..path.size()]
        if rel.size() != 0 {
            if rel[0] != 0x2F {
                return
            }

            rel = rel[1..rel.size()]
        }

        // `Children`: nothing deeper than the anchor's own entries
        if w.ws[wi].scope == Scope::Children {
            for var k: usize = 0; k < rel.size(); ++k {
                if rel[k] == 0x2F {
                    return
                }
            }
        }

        var r = FsRec()
        r.created  = (flags & fse_flags::FSE_ITEM_CREATED) != 0
        r.removed  = (flags & fse_flags::FSE_ITEM_REMOVED) != 0
        r.renamed  = (flags & fse_flags::FSE_ITEM_RENAMED) != 0
        r.modified = (flags & fse_flags::FSE_ITEM_MODIFIED) != 0
        r.meta = (flags & (fse_flags::FSE_ITEM_INODE_META_MOD | fse_flags::FSE_ITEM_FINDER_INFO_MOD | fse_flags::FSE_ITEM_CHANGE_OWNER | fse_flags::FSE_ITEM_XATTR_MOD)) != 0
        r.rescan = (flags & (fse_flags::FSE_MUST_SCAN_SUB_DIRS | fse_flags::FSE_USER_DROPPED | fse_flags::FSE_KERNEL_DROPPED)) != 0
        r.mount = (flags & (fse_flags::FSE_MOUNT | fse_flags::FSE_UNMOUNT)) != 0
        r.root  = (flags & fse_flags::FSE_ROOT_CHANGED) != 0
        if r.root {
            fse_follow(&w, &out, wi)
            return
        }

        // one lstat settles what the record's unordered flags mean
        var st: posix_types::Stat
        var cp                    = CPath(OsStr::from_bytes(path))
        const exists = posix_libc::fstatat(
            posix_fcntl::AT_FDCWD,
            unsafe cp.c_ptr(),
            unsafe &st,
            posix_fcntl::AT_SYMLINK_NOFOLLOW,
        ) == 0
        var ty: FileType? = null
        if exists {
            ty = kq_type_of(kq_type(st))
        } else if (flags & fse_flags::FSE_ITEM_IS_DIR) != 0 {
            ty = FileType::Dir
        } else if (flags & fse_flags::FSE_ITEM_IS_SYMLINK) != 0 {
            ty = FileType::Symlink
        } else if (flags & fse_flags::FSE_ITEM_IS_FILE) != 0 {
            ty = FileType::File
        }

        settle(r, exists, &w.e.fse.kinds)
        const what = w.ws[wi].what
        const id32 = w.ws[wi].id
        // a half held about this path goes first, unless this record is its partner
        for var s: usize = 0; s < PAIR_SLOTS; ++s {
            if w.pairs.used(s)
                && w.pairs.b(s) != 0
                && w.pairs.a(s) == wi as u32
                && same_bytes(w.pairs.name(s), rel)
                && w.pairs.key(s) != id {
                kq_flush(&w, &out, s)
            }
        }

        for var k: usize = 0; k < w.e.fse.kinds.size() && w.ws[wi].live; ++k {
            const kind = w.e.fse.kinds[k]
            const a    = out.mark()
            match kind {
                case S_STOPPED {
                    stop_watch(
                        &w,
                        &out,
                        wi,
                        IoError { kind: ErrorKind::NotFound, code: posix_errno::ENOENT },
                    )

                    return
                } case S_RESCAN {
                    out.put(rel)
                    out.push(K_RESCAN, id32, null, a, a)
                } case S_CREATED {
                    out.put(rel)
                    out.push(K_CREATED, id32, ty, a, a)
                } case S_REMOVED {
                    out.put(rel)
                    out.push(K_REMOVED, id32, ty, a, a)
                } case S_RENAME_FROM where id == 0 {
                    // no file id to pair by: the half goes out alone
                    out.put(rel)
                    out.push(K_REMOVED, id32, ty, a, a)
                } case S_RENAME_FROM {
                    var s = w.pairs.free() ?? PAIR_SLOTS
                    if s == PAIR_SLOTS {
                        s = w.pairs.oldest() ?? 0
                        kq_flush(&w, &out, s)
                    }

                    w.pairs.hold(
                        s,
                        id,
                        wi as u32,
                        1 + (if ty == FileType::Dir => 1 else => 0) as u32,
                        rel,
                        time::monotonic_ns() + PAIR_WINDOW,
                    )
                } case S_RENAME_TO {
                    var s: usize? = null
                    if id != 0 {
                        s = w.pairs.find(id)
                    }

                    if s != null && w.pairs.b(s) != 0 && w.pairs.a(s) == wi as u32 {
                        out.put(w.pairs.name(s))
                        const b = out.mark()
                        out.put(rel)
                        out.push(K_RENAMED, id32, ty, a, b)
                        w.pairs.release(s)
                    } else {
                        out.put(rel)
                        out.push(K_CREATED, id32, ty, a, a)
                    }
                } case S_MODIFIED where what.content {
                    out.put(rel)
                    out.push(K_MODIFIED, id32, null, a, a)
                } case S_METADATA where what.metadata {
                    out.put(rel)
                    out.push(K_METADATA, id32, null, a, a)
                }
                default { }
            }
        }
    }

    // Where the part of `path` below `root` starts (at its separator, or the
    // end), or null when `path` is not `root` or below it.
    priv fn fse_under(path: [const u8;], root: [const u8;]) -> usize? {
        if path.size() < root.size() || !same_bytes(path[0..root.size()], root) {
            return null
        }

        if path.size() > root.size() && path[root.size()] != 0x2F {
            return null
        }

        return root.size()
    }

    // An FSEvents rename half whose partner did not come: Removed.
    priv fn fse_flush(@inout w: Watcher, @inout out: Batch, s: usize) {
        const wi = w.pairs.a(s) as usize
        if wi < w.ws.size() && w.ws[wi].live {
            const a = out.mark()
            out.put(w.pairs.name(s))
            var ty: FileType? = null
            if w.pairs.b(s) == 2 {
                ty = FileType::Dir
            }

            out.push(K_REMOVED, w.ws[wi].id, ty, a, a)
        }
    }
} else if defined!(__FreeBSD__) || defined!(__NetBSD__) {
    prot class Fse {
        pub fn Fse(self) { }
    }
}

// --- UEFI and legacy BIOS: a stand-in fed by sys::fs ---------------------------

eval if backend!(uefi, legacy16, legacy) {
    // A program that imports sys::watch hears every open, close and change
    // sys::fs makes, from its start: the hook is set before any global of a
    // program or library opens a file. The tier runs one program, and its
    // changes are the only ones there are to see; another image, a driver
    // or a swapped medium changes the volume unseen.
    @init_priority(102)
    priv static sw_hooked: bool = sw_install()

    priv fn sw_install() -> bool {
        handle::watch_hook = sw_hook
        return true
    }

    // The lock over everything below, the open watchers' journals and
    // mirrors included: sys::fs calls the hook on any thread.
    priv static sw_word: u32 = 0

    // Every handle sys::fs opened on a file or directory, with the absolute
    // "/"-separated path it names, while that name is its file's: a write,
    // set_len or set_times through any handle names its file.
    priv static sw_h: [isize]
    priv static sw_p: [[u8]]

    // The watchers open now.
    priv static sw_open: [unsafe *Watcher]

    // One watch as the hook sees it: the watcher's records are the poller
    // thread's, this copy the lock's.
    prot struct SwWatch {
        pub var id:      u32   = 0
        pub var scope:   Scope = Scope::Tree
        pub var content: bool  = true
        pub var meta:    bool  = false
        pub var live:    bool  = true // false once it ended in the hook (its Stopped is journaled)
        pub var path:    [u8] // the anchor
        pub var name:    [u8] // `Entry`: the entry's name
    }

    prot class Engine {
        pub var src:    poll::Source
        pub var rop:    poll::Op
        pub var rd:     isize        = 0 // the stand-in pipe's read end; `rd | 2` writes it
        pub var one:    [u8; 1]
        pub var flight: bool         = false // the 1-byte read is in flight
        pub var j:      Batch // the journal: events made by sys::fs's calls, for the next take
        pub var lost:   bool         = false // the journal was full: every watch gets Rescan("")
        pub var ms:     [SwWatch]

        pub fn Engine(self) { }

        @copy fn Engine(self, const other: Self) = delete
        @move fn Engine(self, other: Self) = delete
    }

    eval if defined!(KAIRO_SYS_TEST) {
        /// Test builds only: the handles whose paths are tracked.
        pub fn test_tracked() -> usize {
            sync::lock(&sw_word)
            const n = sw_h.size()
            sync::unlock(&sw_word)
            return n
        }

        /// Test builds only: whether a watcher is open to hear sys::fs.
        pub fn test_noting() -> bool {
            sync::lock(&sw_word)
            const n = sw_open.size()
            sync::unlock(&sw_word)
            return n != 0
        }
    }

    priv fn os_open(@inout w: Watcher, @inout p: Poller) unsafe panic(SpawnError!) {
        const rd = standin_pipe::pipe_new()
        if rd == 0 {
            panic OutOfMemory { code: 0 }
        }

        w.e.rd   = rd
        w.e.lost = false
        w.e.j.clear()
        w.e.ms.clear()
        try {
            p.attach(&w.e.src, RawHandle { value: rd }, w.key)
        } catch e {
            sw_close_pipe(&w)
            panic e
        }

        if !sw_read(&w, &p) {
            try {
                p.detach(&w.e.src)
            } catch e { }

            sw_close_pipe(&w)
            panic OutOfMemory { code: 0 }
        }

        const unsafe *me = unsafe &w
        sync::lock(&sw_word)
        sw_open.push(me)
        sync::unlock(&sw_word)
    }

    priv fn sw_close_pipe(@inout w: Watcher) {
        standin_pipe::pipe_close(w.e.rd)
        standin_pipe::pipe_close(w.e.rd | 2)
        w.e.rd = 0
    }

    // Starts the 1-byte read the first event into an empty journal completes.
    priv fn sw_read(@inout w: Watcher, @inout p: Poller) unsafe -> bool {
        var view: [u8;] = w.e.one[0..1]
        try {
            p.submit_read(&w.e.src, &w.e.rop, &view, null)
        } catch e {
            return false
        }

        w.e.flight = true
        w.flight += 1
        return true
    }

    priv fn os_add(@inout w: Watcher, @inout p: Poller, wi: usize, path: OsStr) unsafe panic(FsError!) {
        // sys::fs calls the hook: the lock is not held here
        var anchor = OsString()
        if w.ws[wi].scope == Scope::Entry {
            anchor = entry_anchor(&w, wi, path)
        } else {
            anchor = fs::canonicalize(path)
            if fs::metadata(anchor.as_os_str(), true).file_type != FileType::Dir {
                panic IoError { kind: ErrorKind::NotADirectory, code: 0 }
            }
        }

        const ab = anchor.bytes()
        var m = SwWatch {
            id:      w.ws[wi].id,
            scope:   w.ws[wi].scope,
            content: w.ws[wi].what.content,
            meta:    w.ws[wi].what.metadata,
        }

        for var k: usize = 0; k < ab.size(); ++k {
            w.ws[wi].path.push(ab[k])
            m.path.push(ab[k])
        }

        for c in w.ws[wi].name {
            m.name.push(c)
        }

        sync::lock(&sw_word)
        w.e.ms.push(m)
        sync::unlock(&sw_word)
    }

    // The mirror of watch id `id`, or the mirrors' count.
    priv fn sw_mirror(const w: Watcher, id: u32) -> usize {
        for var k: usize = 0; k < w.e.ms.size(); ++k {
            if w.e.ms[k].id == id {
                return k
            }
        }

        return w.e.ms.size()
    }

    // A watch that ended: the hook stops seeing it. What its journal holds
    // stays, and comes before its Stopped (W3).
    priv fn os_drop(@inout w: Watcher, wi: usize) {
        sync::lock(&sw_word)
        const k = sw_mirror(w, w.ws[wi].id)
        if k < w.e.ms.size() {
            w.e.ms.swap_remove(k)
        }

        sync::unlock(&sw_word)
    }

    // `remove`: no event of the watch is delivered after it returns, so
    // what its journal holds goes too, as `late`'s does.
    priv fn os_remove(@inout w: Watcher, @inout p: Poller, wi: usize) unsafe {
        w.ws[wi].live = false
        os_drop(&w, wi)
        sync::lock(&sw_word)
        w.e.j.purge(w.ws[wi].id)
        sync::unlock(&sw_word)
    }

    priv fn os_released(const w: Watcher, wi: usize) -> bool {
        return true
    }

    // flush_held's hooks: a rename here is one call, never two halves
    priv fn os_half_owner(const w: Watcher, s: usize) -> u32 {
        return NONE
    }

    priv fn os_flush_half(@inout w: Watcher, @inout out: Batch, s: usize) unsafe {
        w.pairs.release(s)
    }

    priv fn os_close(@inout w: Watcher, @inout p: Poller) unsafe {
        sw_forget(&w)
        // the read gives the last take; started again if it is not in
        // flight, and where it cannot be, the watcher ends here
        if !w.e.flight && !sw_read(&w, &p) {
            sw_finish(&w, &p)
            return
        }

        p.cancel(&w.e.src, &w.e.rop)
    }

    // The watcher no longer hears sys::fs.
    priv fn sw_forget(@inout w: Watcher) {
        const unsafe *me = unsafe &w
        sync::lock(&sw_word)
        for var i: usize = 0; i < sw_open.size(); ++i {
            if sw_open[i] == me {
                sw_open.swap_remove(i)
                break
            }
        }

        w.e.j.clear()
        w.e.ms.clear()
        w.e.lost = false
        sync::unlock(&sw_word)
    }

    priv fn sw_finish(@inout w: Watcher, @inout p: Poller) unsafe {
        try {
            p.detach(&w.e.src)
        } catch e { }

        sw_close_pipe(&w)
        w.pairs.clear()
        w.ws.clear()
        w.state = CLOSED
    }

    priv fn os_take(@inout w:   Watcher,
                    @inout p:   Poller,
                    c:          Completion,
                    @inout out: Batch) unsafe -> bool {
        const d = decode(c)
        if d.key != w.key || d.token != (&w.e.rop as unsafe *poll::Op) as usize {
            crash!("sys::watch: take of a completion that is not the watcher's")
        }

        w.e.flight = false
        w.flight -= 1
        if w.state == CLOSING {
            sw_finish(&w, &p)
            return false
        }

        sync::lock(&sw_word)
        out.take_from(&w.e.j)
        w.e.j.clear()
        if w.e.lost {
            w.e.lost = false
            for var k: usize = 0; k < w.e.ms.size(); ++k {
                if w.e.ms[k].live {
                    const a = out.mark()
                    out.push(K_RESCAN, w.e.ms[k].id, null, a, a)
                }
            }
        }

        // the watches that ended in the hook: Stopped is in the batch
        var k: usize = 0
        while k < w.e.ms.size() {
            if w.e.ms[k].live {
                k += 1
                continue
            }

            const id = w.e.ms[k].id
            w.e.ms.swap_remove(k)
            for var wi: usize = 0; wi < w.ws.size(); ++wi {
                if w.ws[wi].id == id {
                    w.ws[wi].live = false
                }
            }
        }

        sync::unlock(&sw_word)
        if !sw_read(&w, &p) {
            for var wi: usize = 0; wi < w.ws.size(); ++wi {
                stop_watch(
                    &w,
                    &out,
                    wi,
                    IoError { kind: ErrorKind::Other, code: 0 },
                )
            }
        }

        return true
    }

    // --- the hook ---

    // Where `p` is `base` or under it, ASCII case aside (FAT compares names
    // so): the index in `p` of the rest past the separator, `p.size()` for
    // `base` itself; else null. The root "/" holds every path.
    priv fn sw_under(base: [const u8;], p: [const u8;]) -> usize? {
        var n = base.size()
        if n == 1 && base[0] == 0x2F {
            n = 0
        }

        if p.size() < n {
            return null
        }

        for var i: usize = 0; i < n; ++i {
            var x = base[i]
            var y = p[i]
            if x >= 0x41 && x <= 0x5A {
                x += 0x20
            }

            if y >= 0x41 && y <= 0x5A {
                y += 0x20
            }

            if x != y {
                return null
            }
        }

        if p.size() == n {
            return n
        }

        if p[n] != 0x2F {
            return null
        }

        return n + 1
    }

    // The tracked handle `h`'s index, or the map's size.
    priv fn sw_find(h: isize) -> usize {
        for var i: usize = 0; i < sw_h.size(); ++i {
            if sw_h[i] == h {
                return i
            }
        }

        return sw_h.size()
    }

    // `a` under directory handle `da` (-100: the current directory) as an
    // absolute path; null under a directory handle whose path is unknown.
    priv fn sw_full(da: isize, a: [const u8;]) -> OsString? {
        if da == -100 || (a.size() > 0 && (a[0] == 0x2F || a[0] == 0x5C)) {
            return fs::absolute(OsStr::from_bytes(a))
        }

        const i = sw_find(da)
        if i < sw_p.size() {
            return fs::absolute_in(sw_p[i], OsStr::from_bytes(a))
        }

        // a directory handle sys::fs did not open: guessing its path could
        // name the wrong entry, so what is done under it is not reported
        return null
    }

    // The handles at or under `p` name nothing now: the file is gone or
    // another took its name, and a write through them reports nothing, as
    // the OSes give no event for a file with no name.
    priv fn sw_detach(p: [const u8;]) {
        var i: usize = 0
        while i < sw_p.size() {
            if sw_under(p, sw_p[i]) != null {
                sw_h.swap_remove(i)
                sw_p.swap_remove(i)
            } else {
                i += 1
            }
        }
    }

    // A rename moved `from` to `to`: what `to` named is detached first,
    // then every handle at or under `from` names its file under `to`.
    priv fn sw_retrack(from: [const u8;], to: [const u8;]) {
        // a rename that only changes case keeps its own handles
        if sw_under(to, from) == null {
            sw_detach(to)
        }

        for var i: usize = 0; i < sw_p.size(); ++i {
            const at? = sw_under(from, sw_p[i])
            if at == null {
                continue
            }

            var q: [u8]
            for c in to {
                q.push(c)
            }

            const rest = at ?? 0
            if rest < sw_p[i].size() {
                q.push(0x2F)
                for var k: usize = rest; k < sw_p[i].size(); ++k {
                    q.push(sw_p[i][k])
                }
            }

            sw_p[i] = q
        }
    }

    // handle's `watch_hook`: what sys::fs did, on any thread.
    priv fn sw_hook(kind: u8,
                    h:    isize,
                    da:   isize,
                    a:    [const u8;],
                    db:   isize,
                    b:    [const u8;],
                    dir:  bool) {
        sync::lock(&sw_word)
        if kind == handle::N_CLOSED {
            sw_forget_handle(h)
        } else if kind >= handle::N_OPENED {
            // a handle value the OS reuses names only its new file
            sw_forget_handle(h)
            var full? = sw_full(da, a)
            if full != null {
                var q: [u8]
                for c in full.bytes() {
                    q.push(c)
                }

                sw_h.push(h)
                sw_p.push(q)
                match kind {
                    case handle::N_MADE {
                        sw_note(K_CREATED, full.bytes(), b"", false)
                    } case handle::N_EMPTIED {
                        sw_note(K_MODIFIED, full.bytes(), b"", false)
                    }
                    default { }
                }
            }
        } else if h != -1 {
            // through an open handle: its file, when it still has a name
            const i = sw_find(h)
            if i < sw_h.size() {
                sw_note(kind, sw_p[i], b"", false)
            }
        } else if kind == K_RENAMED {
            var from? = sw_full(da, a)
            var to?   = sw_full(db, b)
            if from != null && to != null {
                sw_retrack(from.bytes(), to.bytes())
                sw_note(kind, from.bytes(), to.bytes(), dir)
            }
        } else {
            var full? = sw_full(da, a)
            if full != null {
                if kind == K_REMOVED {
                    sw_detach(full.bytes())
                }

                sw_note(kind, full.bytes(), b"", dir)
            }
        }

        sync::unlock(&sw_word)
    }

    // Handle `h` is no longer tracked.
    priv fn sw_forget_handle(h: isize) {
        const i = sw_find(h)
        if i < sw_h.size() {
            sw_h.swap_remove(i)
            sw_p.swap_remove(i)
        }
    }

    // A change at `a` (renamed to `b`) into the journal of every open
    // watcher whose scope it is in. The lock is held.
    priv fn sw_note(kind: u8, a: [const u8;], b: [const u8;], dir: bool) {
        for var i: usize = 0; i < sw_open.size(); ++i {
            unsafe {
                const unsafe *w  = sw_open[i]
                const        was = w->e.j.count() == 0 && !w->e.lost
                for var k: usize = 0; k < w->e.ms.size(); ++k {
                    if w->e.ms[k].live {
                        sw_match(&*w, k, kind, a, b, dir)
                    }
                }

                // the first event into an empty journal wakes the poller
                if was && (w->e.j.count() != 0 || w->e.lost) {
                    standin_pipe::pipe_write(w->e.rd | 2, b"!")
                }
            }
        }
    }

    // Where in `p` the path below watch `k`'s anchor starts, `p.size()` for
    // an `Entry` watch's entry; null when `p` is not in the watch's scope.
    priv fn sw_rel(const w: Watcher, k: usize, p: [const u8;]) -> usize? {
        const at? = sw_under(w.e.ms[k].path, p)
        if at == null {
            return null
        }

        const n = at ?? 0
        if n >= p.size() {
            return null
        }

        const rest = p[n..p.size()]
        match w.e.ms[k].scope {
            case Scope::Entry {
                return if sw_under(w.e.ms[k].name, rest) == rest.size() => p.size() else => null
            } case Scope::Children {
                for c in rest {
                    if c == 0x2F {
                        return null
                    }
                }
            }
            default { }
        }

        return n
    }

    // One change for watch `k`: its event, or its end when the anchor or a
    // directory above it was removed or renamed away. The end is journaled
    // after what came before it; take marks the watch dead.
    priv fn sw_match(@inout w: Watcher,
                     k:        usize,
                     kind:     u8,
                     a:        [const u8;],
                     b:        [const u8;],
                     dir:      bool) {
        if (kind == K_REMOVED || kind == K_RENAMED) && sw_under(a, w.e.ms[k].path) != null {
            w.e.ms[k].live = false
            w.e.j.push_stopped(
                w.e.ms[k].id,
                IoError { kind: ErrorKind::NotFound, code: 0 },
            )

            return
        }

        const ty: FileType = if dir => FileType::Dir else => FileType::File
        const ra?          = sw_rel(w, k, a)
        if kind == K_RENAMED {
            const rb? = sw_rel(w, k, b)
            if ra != null && rb != null {
                sw_push(
                    &w,
                    k,
                    K_RENAMED,
                    ty,
                    a[(ra ?? 0)..a.size()],
                    b[(rb ?? 0)..b.size()],
                )
            } else if ra != null {
                sw_push(&w, k, K_REMOVED, ty, a[(ra ?? 0)..a.size()], b"")
            } else if rb != null {
                sw_push(&w, k, K_CREATED, ty, b[(rb ?? 0)..b.size()], b"")
            }

            return
        }

        if ra == null
            || (kind == K_MODIFIED && !w.e.ms[k].content)
            || (kind == K_METADATA && !w.e.ms[k].meta) {
            return
        }

        var named: FileType? = null
        if kind == K_CREATED || kind == K_REMOVED {
            named = ty
        }

        const at = ra ?? 0
        sw_push(&w, k, kind, named, a[at..a.size()], b"")
    }

    // One event into the journal, which holds `buffer_bytes` at most: past
    // that, events are lost and the next take gives Rescan("") instead.
    priv fn sw_push(@inout w: Watcher,
                    k:        usize,
                    kind:     u8,
                    ty:       FileType?,
                    a:        [const u8;],
                    b:        [const u8;]) {
        if w.e.lost
            || w.e.j.count() * 16 + w.e.j.text_size() + a.size() + b.size() > w.limits.buffer_bytes {
            w.e.lost = true
            return
        }

        const x = w.e.j.mark()
        w.e.j.put(a)
        const y = w.e.j.mark()
        if kind == K_RENAMED {
            w.e.j.put(b)
        }

        w.e.j.push(kind, w.e.ms[k].id, ty, x, y)
    }
}
