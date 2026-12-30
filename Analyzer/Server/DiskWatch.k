/// --- The Kairo Project ----------------------- Server/DiskWatch.k --- ///
///
///   The files the entries' runs read, and which of them have changed on
///   disk since.
///
///   The server looks by itself, a stat per file every few seconds, so an
///   editor that reports no file changes loses nothing but the few seconds.
///   A path an editor does report is looked at the same way, at once: a file
///   no run read has no row and costs a map lookup, and one written again
///   with the bytes it had has not changed.
///
///   What changed is held back until the disk is quiet (a checkout writes
///   hundreds of files: one run) and, after a few runs in a row, for a rest
///   in proportion to what the last one took: a file that is rewritten all
///   day costs a fraction of a core.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///


import Driver::InputSet::{
    FileChange,
    FileStamp,
}
import Support::FileIO::AtomicFile::{
    file_stat,
    now_ns,
}
import Tuning::*

/// A watched file.
pub struct DiskRow {
    pub var stamp: FileStamp
    pub var since: u64       = 0     ///< until the first look: when the run that read it began
    pub var read:  u64       = 0     ///< when the last run that read it began
    pub var taken: bool      = false ///< `stamp` is of the disk
    /// A run looked for it and read nothing (an import that names no file), or
    /// the server itself reads it (the project file): the disk's text counts
    /// even while a buffer of it is open. Until a run that began after the file
    /// was there has read it.
    pub var sought: bool = false
}

pub class DiskWatch {
    pub var rows:  {string: DiskRow}
    pub var found: {string}                  ///< changed, and no run started for it yet
    pub var stale: bool              = false ///< rows may name files nothing reads now (keep)

    priv var cursor:    usize = 0     ///< the next row of the sweep under way
    priv var next_ms:   i64   = 0     ///< when the next sweep starts
    priv var from_ms:   i64   = 0     ///< when the first of `found` was
    priv var moving:    bool  = false ///< a file was found since the sweep under way began
    priv var settled:   bool  = false ///< the last whole sweep found nothing new
    priv var runs:      u32   = 0     ///< started for the disk with no rest between
    priv var busy_from: i64   = 0     ///< when the last one started; 0: it ended
    priv var rest_end:  i64   = 0     ///< once `runs` is WATCH_BURST: none before this

    pub fn DiskWatch(self) = default

    /// A run that began at `since` (now_ns) read `path`. Of a file that is not
    /// on disk, or came there and waits for its run (`found`), that was a
    /// buffer: what looked for the file has not seen it yet.
    pub fn read(self, const path: string, since: u64) {
        var *row? = self.rows.get_mut(path)
        if row != null {
            row->read = since
            if (row->stamp.hash != "missing") && (!(path in self.found)) {
                row->sought = false
            }

            return
        }

        var r = DiskRow()
        r.since         = since
        r.read          = since
        self.rows[path] = r
    }

    /// A run that began at `since` looked for `path`: its appearing is a change.
    /// Called after the run's read(), since a file it did read is none it missed.
    pub fn seek(self, const path: string, since: u64, now: i64) {
        var mt:   u64 = 0
        var sz:   u64 = 0
        var there     = file_stat(path, &mt, &sz)
        var *row?     = self.rows.get_mut(path)
        if row != null {
            var gone = row->taken && (row->stamp.hash == "missing")
            if (row->read == since) || (there && (mt <= since) && (!gone)) {
                return
            }

            // Looked at now: put back with the bytes it had, a file whose
            // removal no look saw would not have changed.
            row->sought = true
            if since < row->since {
                row->since = since
            }

            self.look(path, now, true)
            return
        }

        var r = DiskRow()
        r.since         = since
        r.taken         = !there
        r.sought        = true
        self.rows[path] = r
    }

    /// The disk's text of `path` was read again after `since`, but not by what
    /// looked for it.
    pub fn reread(self, const path: string, since: u64) {
        var *row? = self.rows.get_mut(path)
        if (row != null) && (!row->sought) {
            row->taken = false
            row->since = since
            self.found.swap_remove(path)
        }
    }

    /// Looks at `path` now: true when it is watched and has changed. A write
    /// between the start of the run that read it and the first look may be one
    /// the run did not see, so it counts. `open`: a buffer of it is, whose text
    /// overrides the disk's.
    pub fn look(self, const path: string, now: i64, open: bool) -> bool {
        var *row? = self.rows.get_mut(path)
        if (row == null) || (open && (!row->sought)) {
            return false
        }

        var changed = false
        if row->taken {
            if row->stamp.change(path, false) == FileChange::Same {
                return false
            }

            // Of a file that is there and cannot be read nothing has changed.
            var s = FileStamp::take(path, "", now_ns())
            changed    = s.hash != row->stamp.hash
            row->stamp = s
        } else {
            var mt: u64 = 0
            var sz: u64 = 0
            changed    = (!file_stat(path, &mt, &sz)) || (mt > row->since)
            row->stamp = FileStamp::take(path, "", now_ns())
            row->taken = true
        }

        if !changed {
            return false
        }

        if self.found.is_empty() {
            self.from_ms = now
        }

        self.found.insert(path.copy())
        self.moving  = true
        self.settled = false
        if self.may_run(now) {
            self.next_ms = now + WATCH_SETTLE_MS
        }

        return true
    }

    /// Is part of a sweep due? The caller asks when nothing else is.
    pub fn due(const self, now: i64) -> bool {
        return (self.cursor > 0) || (now >= self.next_ms)
    }

    /// Looks at the next files, for about WATCH_TURN_US.
    pub fn sweep(self, now: i64, const open: {string}) {
        if self.cursor == 0 {
            self.moving = false
        }

        var t0 = now_ns()
        while self.cursor < self.rows.size() {
            var path = self.rows.entries()[self.cursor].key.copy()
            self.cursor += 1
            self.look(path, now, path in open)

            if (now_ns() - t0) >= (WATCH_TURN_US * 1000) {
                return
            }
        }

        self.cursor  = 0
        self.settled = !self.moving
        self.next_ms = now + (if (self.found.is_empty() || (!self.may_run(now))) => WATCH_SWEEP_MS
                              else => WATCH_SETTLE_MS)
    }

    /// Looks at every file now. A sweep under way goes on from where it is: what
    /// this finds makes it one that found something (look).
    pub fn sweep_all(self, now: i64, const open: {string}) {
        for var i: usize = 0; i < self.rows.size(); ++i {
            var path = self.rows.entries()[i].key.copy()
            self.look(path, now, path in open)
        }
    }

    /// Forgets every file that is not in `wanted`.
    pub fn keep(self, wanted: *const {string}) {
        self.rows.retain(
            fn (k: *const string, v: *DiskRow) -> bool {
                return *k in *wanted
            },
        )

        self.cursor = 0
        self.stale  = false
    }

    /// Nothing runs: the last run for the disk, if one was under way, ended.
    pub fn idle(self, now: i64) {
        if self.busy_from == 0 {
            return
        }

        var rest = (now - self.busy_from) * WATCH_REST_FACTOR
        self.rest_end  = now + (if (rest < WATCH_REST_MIN_MS) => WATCH_REST_MIN_MS else => rest)
        self.busy_from = 0
    }

    /// Whether runs for what was found start now: the disk is quiet, or has
    /// not been for WATCH_SETTLE_MAX_MS.
    pub fn ready(const self, now: i64) -> bool {
        return (!self.found.is_empty())
            && self.may_run(now)
            && (self.settled || ((now - self.from_ms) >= WATCH_SETTLE_MAX_MS))
    }

    /// What was found, whose runs the caller starts.
    pub fn take(self, now: i64) -> [string] {
        var out: [string]
        for const p in self.found {
            out.push(p.copy())
        }

        // Quiet for a whole rest before this change: the count starts again.
        // While a run goes `rest_end` is of the one before it.
        var rested = (self.busy_from == 0) && (self.from_ms >= self.rest_end)
        self.runs      = if (rested) => 1 else => (self.runs + 1)
        self.busy_from = now
        self.found.clear()
        return out
    }

    /// Whether a run for the disk may start, as far as the last ones go. After
    /// a burst never while one goes: a project file's change stops that one.
    pub fn may_run(const self, now: i64) -> bool {
        return (self.runs < WATCH_BURST) || ((self.busy_from == 0) && (now >= self.rest_end))
    }
}
