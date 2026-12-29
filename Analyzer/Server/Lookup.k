/// --- The Kairo Project ---------------------- Analyzer/Server/Lookup.k --- ///
///
///   Reading a snapshot: file nodes, the decoded ref and token tables, ranges, every use of a declaration.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///


ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "optional"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "chrono"

import API::FS::LinkFS
import DocumentStore::{
    DocumentStore,
    LineMap,
    fnv1a,
    path_to_uri,
    uri_to_path,
}
import Index::Legend::*
import Index::Snapshot::*
import Json::{
    JsonDoc,
    JsonWriter,
    json_none,
}
import JsonRpc::Transport
import Protocol::*
import Server::ClangdBridge::*
import Server::CodeActions::*
import Server::Completion::*
import Server::Diagnostics::*
import Server::Features::*
import Server::Formatting::*
import Server::Lifecycle::*
import Server::Navigation::*
import Server::Output::*
import Server::Scheduling::*
import Server::Server::*
import Server::SignatureHelp::*
import Server::Structure::*
import Server::TextUtil::*
import Server::Tokens::*
import Server::Workers::*
import Support::FileIO::Path::Path
import TextScan::{
    InterfacePlan,
    Span,
    call_at,
    interface_for,
    spans,
}
import Tuning::*
import Workspace::CompileCommandsLoader::Project
import std::io

/// The row a position picks among the rows covering it, offered in position
/// order. A row covers the characters it spans and the one just after it. The
/// first covering narrow row wins; a wide row (a subscript's `[...]`) is
/// answered only where no narrow row covers, or where the narrow one only
/// ends at the position and the wide row spans it (the `[` right after the
/// name it indexes), so the index's own symbols keep their hover.
class RefPick {
    var row:         u32  = json_none()
    var touch_only:  bool = false
    var wide:        u32  = json_none()
    var wide_strict: u32  = json_none()

    fn RefPick(self) = default

    fn offer(self, row: u32, wide: bool, strict: bool, touch: bool) {
        if !(strict || touch) {
            return
        }

        if !wide {
            if self.row == json_none() {
                self.row        = row
                self.touch_only = !strict
            }

            return
        }

        if strict && (self.wide_strict == json_none()) {
            self.wide_strict = row
        }

        if self.wide == json_none() {
            self.wide = row
        }
    }

    fn result(const self) -> u32 {
        if self.row != json_none() {
            if self.touch_only && (self.wide_strict != json_none()) {
                return self.wide_strict
            }

            return self.row
        }

        if self.wide_strict != json_none() {
            return self.wide_strict
        }

        return self.wide
    }
}

/// one buffer's lines against the text its (older) index was computed
/// from (Document::idx_text): LanguageServer.md section 9.
///
/// The lines both texts start with (`pre`) are the same lines in
/// both; so are the lines both end with (`suf`), moved by the
/// difference in length. A line in neither is in the changed middle
/// and has no counterpart. Each mapped line is byte for byte the
/// same in the two texts, so a column on it needs no conversion.
/// Inactive: no shift is needed (the index is of this text) or none
/// is known; every line then maps to itself.
pub class LineShift {
    pub var active:     bool   = false
    pub var path:       string = "" ///< the buffer
    pub var entry:      usize  = usize::MAX ///< the entry whose index the old text is
    pub var changed_at: u64    = 0 ///< the buffer's last change: an index at least this new is of its current text
    pub var pre:        i64    = 0
    pub var suf:        i64    = 0
    pub var old_n:      i64    = 0
    pub var new_n:      i64    = 0

    fn LineShift(self) = default

    /// Buffer line `line` as a line of the indexed text; -1: none.
    fn to_old(const self, line: i64) -> i64 {
        if !self.active {
            return line
        }

        if (line >= 0) && (line < self.pre) {
            return line
        }

        if (line >= (self.new_n - self.suf)) && (line < self.new_n) {
            return line - self.new_n + self.old_n
        }

        return -1
    }

    /// Indexed-text lines `a` to `b` are all on one side of the changed
    /// middle, so the span between them is the same text in the buffer.
    fn kept(const self, a: i64, b: i64) -> bool {
        if !self.active {
            return true
        }

        return ((a >= 0) && (b < self.pre)) || ((a >= (self.old_n - self.suf)) && (b < self.old_n))
    }

    /// Indexed-text line `line` as a line of the buffer; -1: none.
    fn to_new(const self, line: i64) -> i64 {
        if !self.active {
            return line
        }

        if (line >= 0) && (line < self.pre) {
            return line
        }

        if (line >= (self.old_n - self.suf)) && (line < self.old_n) {
            return line - self.old_n + self.new_n
        }

        return -1
    }

    /// to_new, and a line of the changed middle at its own place in it when
    /// the middle has as many lines in both texts: for a row that belongs to
    /// the line and not to a column of it. -1: none
    fn to_place(const self, line: i64) -> i64 {
        if (self.old_n == self.new_n) && (line < self.old_n) {
            return line
        }

        return self.to_new(line)
    }

    pub fn copy(const self) -> LineShift {
        var o = LineShift()
        o.active     = self.active
        o.path       = self.path.copy()
        o.entry      = self.entry
        o.changed_at = self.changed_at
        o.pre        = self.pre
        o.suf        = self.suf
        o.old_n      = self.old_n
        o.new_n      = self.new_n
        return o
    }
}

extend Server {
    /// Whether run output `doc`, which indexed files, replaces entry `ei`'s
    /// last good index. A run over a graph with syntax errors indexes only
    /// what they leave sound: a file is `unchecked` (no rows) or `partial`
    /// (no rows inside the bodies its errors are in) (LanguageServer.md
    /// section 9). With no index yet, that is all there is. Over an index
    /// that has COMPLETE rows for such a file, it would erase answers the
    /// old one still gives on the lines the edits did not touch (mapped
    /// through LineShift): the old index stays, as it does for a run that
    /// indexed nothing at all, until the file parses again.
    fn index_installs(self, ei: usize, doc: *const JsonDoc) -> bool {
        if !self.entries[ei].has_idx {
            return true
        }

        var *old = &self.entries[ei].idx
        return self.keeps_old_(ei, doc, old, "unchecked")
            && self.keeps_old_(ei, doc, old, "partial")
    }

    /// No path of `doc`'s list `key` has complete rows in entry `ei`'s
    /// index `old` (rows there, and `old` not naming it either).
    priv fn keeps_old_(self,
                       ei:        usize,
                       doc:       *const JsonDoc,
                       old:       *const JsonDoc,
                       const key: string) -> bool {
        var u = doc->first(doc->get(doc->root, key))
        while u != json_none() {
            var path = doc->str(u)
            if (self.file_node(ei, path) != json_none())
                && (!self.in_list_(old, "unchecked", path))
                && (!self.in_list_(old, "partial", path)) {
                return false
            }

            u = doc->next(u)
        }

        return true
    }

    /// Some entry's index has a file without all its rows (`unchecked` or
    /// `partial`, section 9): what is asked of every use is not known.
    fn any_incomplete_index(self) -> bool {
        for var ei: usize = 0; ei < self.entries.size(); ++ei {
            if !self.entries[ei].has_idx {
                continue
            }

            var *s = &self.entries[ei].idx
            if (s->count(s->get(s->root, SK_UNCHECKED)) > 0)
                || (s->count(s->get(s->root, SK_PARTIAL)) > 0) {
                return true
            }
        }

        // The same, where the index was not replaced at all and the rows
        // of a buffer that does not parse are of its last text that did:
        // by a live worker, which keeps that text (LiveIndex.k).
        for var di: usize = 0; di < self.docs.docs.size(); ++di {
            if self.docs.docs[di].side_current() {
                return true
            }

            // Or by a run that indexed the file in part and was not
            // installed over complete rows (index_installs).
            if self.docs.docs[di].syn.current(self.docs.docs[di].changed_at)
                && (!self.docs.docs[di].syn.parsed) {
                return true
            }
        }

        return false
    }

    /// Why a rename of the name under ref row `row` of file node `f` in entry
    /// `ei`'s snapshot `s` would miss uses without saying so; empty when it
    /// would not. It would when the declaration is not known to be out of
    /// reach of every other file, and either an entry whose index has rows for
    /// the open buffers only holds the declaring file, or an entry that could
    /// reach that file has no index. An ad-hoc entry is a file that can import
    /// it like any other, so it counts. A file that changed since the index was
    /// made, on disk up to this moment (DiskWatch.k) or in its buffer, has its
    /// uses at positions that are not known.
    fn rename_refusal(self, ei: usize, s: *const JsonDoc, f: u32, row: u32) -> string {
        self.disk_sweep_(now_ms(), true)
        if !self.disk.found.is_empty() {
            return "cannot rename: files changed on disk and are not analysed yet, so nothing was changed; try again once they are"
        }

        var path = s->str(
            self.nth(
                s,
                s->get(f, SK_FILES),
                s->as_int(self.nth(s, row, REF_DEF_FILE)),
            ),
        )

        var why: string = ""
        for var i: usize = 0; i < self.entries.size(); ++i {
            // over WIDE_INDEX_LIMIT, or just back under it
            if self.entries[i].has_idx
                && (!self.entries[i].idx.get_bool(
                    self.entries[i].idx.root,
                    SK_WIDE,
                ))
                && self.entries[i].holds(path) {
                why = "cannot rename: the project is too large for kals to know every use, so nothing was changed"
            }
        }

        // Opening the named file starts its entry's run (did_open touches
        // the entry that is the file), whether or not one has failed before.
        for var i: usize = 0; why.is_empty() && (i < self.entries.size()); ++i {
            if (!self.entries[i].has_idx)
                && (!self.entries[i].entry.is_empty())
                && self.could_hold(i, path) {
                why = f"cannot rename: {self.entries[i].entry} has not been checked yet and may use the name, so nothing was changed; open it and try again"
            }
        }

        // A slow entry answers from the index it has while a run for a change
        // goes, and only the requested file's own changes are looked at before.
        // An index of the last change still has the rows from before it for the
        // files that wait (live_pending). A use there names the line the
        // declaration was on, so the edits would leave it out without saying so
        for var i: usize = 0; why.is_empty() && (i < self.entries.size()); ++i {
            var holds = self.entries[i].holds(path)
            // Of an entry that does not hold the declaring file only the last
            // run's file list counts. Its index may stay older for good: a wide
            // graph with no buffer open has no rows to install.
            var known = if (holds) => self.entries[i].idx_rev else => self.entries[i].snap_rev
            if self.entries[i].has_idx
                && ((known < self.entries[i].change_rev) || (self.entries[i].live_pending > 0))
                && (holds || self.could_hold(i, path)) {
                why = "cannot rename yet: files that changed are still being checked, so nothing was changed"
            }
        }

        if why.is_empty() {
            return why
        }

        var k = s->as_int(self.nth(s, row, REF_KIND))
        if k == (tt_type_param() as i64) {
            return ""
        }

        var node = self.file_node(ei, path)
        if node == json_none() {
            return why // the declaring file's own uses are not all indexed
        }

        var *o   = &self.entries[ei].idx
        var line = s->as_int(self.nth(s, row, REF_DEF_LINE))
        var ch   = s->as_int(self.nth(s, row, REF_DEF_CHAR))

        // The outline has every declaration that is not a local, and no
        // parameter. A parameter can be named at a call, so it reaches as
        // far as the innermost declaration around it does.
        var sym_line: i64 = -1
        var sym_ch:   i64 = -1
        var y             = o->first(o->get(node, SK_SYMBOLS))
        while y != json_none() {
            var sel = o->get(o->get(y, K_SELECTION_RANGE), K_START)
            var sl  = o->get_int(sel, K_LINE)
            var sc  = o->get_int(sel, K_CHARACTER)
            if k == (tt_parameter() as i64) {
                var lo = o->get(o->get(y, K_RANGE), K_START)
                var hi = o->get(o->get(y, K_RANGE), K_END)
                var fl = o->get_int(lo, K_LINE)
                var tl = o->get_int(hi, K_LINE)
                if ((fl < line) || ((fl == line) && (o->get_int(lo, K_CHARACTER) <= ch)))
                    && ((line < tl) || ((line == tl) && (ch <= o->get_int(hi, K_CHARACTER)))) {
                    sym_line = sl // the last one around it is the innermost
                    sym_ch   = sc
                }
            } else if (sl == line) && (sc == ch) {
                sym_line = sl
                sym_ch   = sc
            }

            y = o->next(y)
        }

        if (k == (tt_variable() as i64)) && (sym_line < 0) {
            return "" // a local
        }

        if self.private_decl_(ei, path, sym_line, sym_ch) {
            return ""
        }

        return why
    }

    /// The declaration table of `path` has a declaration named at (`line`,
    /// `ch`) that no other file can name.
    priv fn private_decl_(self, ei: usize, const path: string, line: i64, ch: i64) -> bool {
        var ti = self.entries[ei].tb.find(path)
        if ti == usize::MAX {
            return false
        }

        var *t = &self.entries[ei].tb.t[ti]
        for var r: usize = 0; r < t->line.size(); ++r {
            if (t->line[r] == line) && (t->ch[r] == ch) && (t->off[r] >= 0) {
                return (t->vis[r] == VIS_PRIV) && ((t->flags[r] & (DF_VIRTUAL | DF_NOBODY)) == 0)
            }
        }

        return false
    }

    priv fn in_list_(self, s: *const JsonDoc, const key: string, const path: string) -> bool {
        var u = s->first(s->get(s->root, key))
        while u != json_none() {
            if s->str(u) == path {
                return true
            }

            u = s->next(u)
        }

        return false
    }

    /// Node of `path`'s object in entry `ei`'s snapshot, or JSON_NONE.
    fn file_node(self, ei: usize, const path: string) -> u32 {
        if (ei >= self.entries.size()) || (!self.entries[ei].has_idx) {
            return json_none()
        }

        var *s = &self.entries[ei].idx
        var f  = s->first(s->get(s->root, SK_FILES))
        while f != json_none() {
            if s->get_str(f, SK_PATH) == path {
                return f
            }

            f = s->next(f)
        }

        return json_none()
    }

    /// The `n-th` element of array node `arr`.
    fn nth(const self, s: *const JsonDoc, arr: u32, n: i64) -> u32 {
        var c      = s->first(arr)
        var k: i64 = 0
        while (c != json_none()) && (k < n) {
            c = s->next(c)
            k += 1
        }

        return c
    }

    /// Decodes entry `ei`'s `idx` into the cf_/cr_/ct_ tables. Once per
    /// installed index: what every request after it reads.
    fn index_cache(self, ei: usize) {
        var *e = &self.entries[ei]
        e->cf_node.clear()
        e->cf_lo.clear()
        e->cf_hi.clear()
        e->cr_row.clear()
        e->cr_line.clear()
        e->cr_ch.clear()
        e->cr_len.clear()
        e->cr_wide.clear()
        e->ct_lo.clear()
        e->ct_hi.clear()
        e->ct_data.clear()
        var *s = &e->idx
        var f  = s->first(s->get(s->root, SK_FILES))
        while f != json_none() {
            e->cf_node.push(f)
            e->cf_lo.push(e->cr_row.size())
            var r = s->first(s->get(f, SK_REFS))
            while r != json_none() {
                var a = s->first(r)
                var b = s->next(a)
                var c = s->next(b)
                e->cr_row.push(r)
                e->cr_line.push(s->as_int(a))
                e->cr_ch.push(s->as_int(b))
                e->cr_len.push(s->as_int(c))
                e->cr_wide.push(s->as_int(self.nth(s, r, REF_WIDE)))
                r = s->next(r)
            }

            e->cf_hi.push(e->cr_row.size())
            e->ct_lo.push(e->ct_data.size())
            // `panics` is in every snapshot; it is sent only to a client
            // that asked (initializationOptions.highlightPanics).
            var t         = s->first(s->get(f, SK_TOKENS))
            var at: usize = 0
            while t != json_none() {
                var v = s->as_int(t)
                if (!self.highlight_panics) && ((at % SEMTOK_STRIDE) == SEMTOK_MODS) {
                    v = v & (~(tm_panics() as i64))
                }

                e->ct_data.push(v)
                t = s->next(t)
                at += 1
            }

            e->ct_hi.push(e->ct_data.size())
            f = s->next(f)
        }
    }

    /// Slot of file node `f` in entry `ei`'s cache, or usize::MAX.
    fn cache_slot(const self, ei: usize, f: u32) -> usize {
        for var k: usize = 0; k < self.entries[ei].cf_node.size(); ++k {
            if self.entries[ei].cf_node[k] == f {
                return k
            }
        }

        return usize::MAX
    }

    /// The ref row of file node `f` covering (line, ch), or JSON_NONE. The
    /// rows are sorted by position: a binary search for the line, then the
    /// few rows on it. A wide row (a subscript's `[...]`) answers only where
    /// no other row covers, so the index's own symbols keep their hover.
    fn ref_at(const self, ei: usize, f: u32, line: i64, ch: i64) -> u32 {
        var k = self.cache_slot(ei, f)
        if k != usize::MAX {
            var e: *const Entry = &self.entries[ei]
            var lo              = e->cf_lo[k]
            var hi              = e->cf_hi[k]
            while lo < hi {
                var mid = (lo + hi) / 2
                if e->cr_line[mid] < line {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }

            var q  = lo
            var pk = RefPick()
            while (q < e->cf_hi[k]) && (e->cr_line[q] == line) && (e->cr_ch[q] <= ch) {
                pk.offer(
                    e->cr_row[q],
                    e->cr_wide[q] != 0,
                    ch < (e->cr_ch[q] + e->cr_len[q]),
                    ch == (e->cr_ch[q] + e->cr_len[q]),
                )

                q += 1
            }

            return pk.result()
        }

        var s: *const JsonDoc = const &self.entries[ei].idx
        var r                 = s->first(s->get(f, SK_REFS))
        var pk                = RefPick()
        while r != json_none() {
            var a = s->first(r)
            var b = s->next(a)
            var c = s->next(b)
            if (s->as_int(a) == line) && (s->as_int(b) <= ch) {
                var end = s->as_int(b) + s->as_int(c)
                pk.offer(
                    r,
                    s->as_int(self.nth(s, r, REF_WIDE)) != 0,
                    ch < end,
                    ch == end,
                )
            }

            r = s->next(r)
        }

        return pk.result()
    }

    /// The literal row of file node `f` that covers (line, ch) most
    /// narrowly (a literal inside an f-string's hole is narrower than the
    /// string), or JSON_NONE. A position just past a literal's end counts
    /// only where none covers it.
    fn lit_at(const self, ei: usize, f: u32, line: i64, ch: i64) -> u32 {
        var s:        *const JsonDoc = const &self.entries[ei].idx
        var best                     = json_none()
        var best_len: i64            = 0
        var edge                     = json_none()
        var l                        = s->first(s->get(f, SK_LITS))
        while l != json_none() {
            var a = s->first(l)
            var b = s->next(a)
            var c = s->next(b)
            if s->as_int(a) == line {
                var at  = s->as_int(b)
                var len = s->as_int(c)
                if (ch >= at) && (ch < (at + len)) {
                    if (best == json_none()) || (len < best_len) {
                        best     = l
                        best_len = len
                    }
                } else if ch == (at + len) {
                    edge = l
                }
            }

            l = s->next(l)
        }

        if best != json_none() {
            return best
        }

        return edge
    }

    /// Is entry `ei`'s index of the text buffer `di` has? Its revision says
    /// so, or the text it was given: a buffer one entry's worker held back gets
    /// a new revision with the same text (Workers.k, install), and the index of
    /// an entry that read that text already is not older for it.
    fn indexed_as_is(self, ei: usize, di: usize) -> bool {
        if self.entries[ei].idx_rev >= self.docs.docs[di].changed_at {
            return true
        }

        for var q: usize = 0; q < self.entries[ei].idx_paths.size(); ++q {
            if self.entries[ei].idx_paths[q] == self.docs.docs[di].path {
                self.docs.docs[di].sync()
                return self.entries[ei].idx_texts[q] == self.docs.docs[di].text
            }
        }

        return false
    }

    /// The shift for a request on buffer `di` answered from entry `ei`'s
    /// index, which is older than the buffer. Inactive when the text that
    /// index read for the buffer is not known (the buffer was not overlaid
    /// for that run)
    fn line_shift(self, ei: usize, di: usize) -> LineShift {
        var sh = LineShift()
        self.docs.docs[di].sync()
        var *doc   = &self.docs.docs[di]
        var *old   = &doc->idx_text
        var *lines = &doc->idx_lines
        var given  = LineMap()
        if doc->idx_entry.is_empty()
            || (doc->idx_entry != self.entries[ei].entry)
            || (doc->idx_rev != self.entries[ei].idx_rev) {
            // Another entry's run recorded its own text since: the one this
            // entry's run was given
            var q: usize = 0
            while (q < self.entries[ei].idx_paths.size())
                && (self.entries[ei].idx_paths[q] != doc->path) {
                q += 1
            }

            if q == self.entries[ei].idx_paths.size() {
                return sh
            }

            old = &self.entries[ei].idx_texts[q]
            given.build(self.entries[ei].idx_texts[q])
            lines = &given
        }

        var on         = lines->line_count()
        var nn         = doc->lines.line_count()
        var pre: usize = 0
        while (pre < on) && (pre < nn) && self.same_line_(old, lines, di, pre, pre) {
            pre += 1
        }

        // Never past the prefix: `a` then `a` with one more `a` inserted
        // would otherwise count its lines twice.
        var suf: usize = 0
        while ((pre + suf) < on)
            && ((pre + suf) < nn)
            && self.same_line_(old, lines, di, on - 1 - suf, nn - 1 - suf) {
            suf += 1
        }

        sh.active     = true
        sh.path       = doc->path.copy()
        sh.entry      = ei
        sh.changed_at = doc->changed_at
        sh.pre        = pre as i64
        sh.suf        = suf as i64
        sh.old_n      = on as i64
        sh.new_n      = nn as i64
        return sh
    }

    /// line_shift for a position in `path` that came with no request on that
    /// buffer (a hierarchy item): inactive when nothing older than the
    /// buffer answers for it.
    fn item_shift(self, const path: string) -> LineShift {
        var di = self.docs.index_of_path(path)
        var ei = self.entry_of(path)
        if (di == usize::MAX) || (ei == usize::MAX) || self.indexed_as_is(ei, di) {
            return LineShift()
        }

        return self.line_shift(ei, di)
    }

    /// Line `a` of `old` (its lines are `lines`) and line `b` of buffer
    /// `di`'s text are the same bytes (line terminators aside)
    priv fn same_line_(self,
                       old:   *const string,
                       lines: *const LineMap,
                       di:    usize,
                       a:     usize,
                       b:     usize) -> bool {
        var *doc = &self.docs.docs[di]
        var a0   = lines->starts[a]
        var ae   = lines->line_end(*old, a)
        var bs   = doc->lines.starts[b]
        var be   = doc->lines.line_end(doc->text, b)
        if (ae - a0) != (be - bs) {
            return false
        }

        for var k: usize = 0; k < (ae - a0); ++k {
            if old->data()[a0 + k] != doc->text.data()[bs + k] {
                return false
            }
        }

        return true
    }

    /// Line `line` of `path` as entry `e`'s index has it, placed on the
    /// buffer's lines: -1 when it cannot be (the changed middle, or another
    /// entry's index of an older text of the buffer).
    fn shift_out(const self, sh: *const LineShift, e: usize, const path: string, line: i64) -> i64 {
        if (!sh->active) || (path != sh->path) {
            return line
        }

        if e == sh->entry {
            return sh->to_new(line)
        }

        if self.entries[e].idx_rev >= sh->changed_at {
            return line
        }

        return -1
    }

    /// Line `line` of `path` as `sh`'s entry's index has it, as entry `e`'s
    /// index has it: -1 when `e`'s index has no counterpart of the line.
    fn shift_across(const self,
                    sh:         *const LineShift,
                    e:          usize,
                    const path: string,
                    line:       i64) -> i64 {
        if (!sh->active) || (path != sh->path) || (e == sh->entry) {
            return line
        }

        if self.entries[e].idx_rev >= sh->changed_at {
            return sh->to_new(line)
        }

        return -1
    }

    /// The one-line Range of `len` characters at (`line`, `ch`).
    fn write_range(self, w: *JsonWriter, line: i64, ch: i64, len: i64) {
        write_lsp_range(w, line, ch, line, ch + len)
    }

    /// Every use of the declaration ref row `row` names, across every
    /// snapshot, as (uri, line, ch, len) written through `emit_kind`:
    /// 0 = Location objects, 1 = DocumentHighlight (same file only),
    /// 2 = TextEdit grouped by uri (rename). `s`'s positions are `sh`'s
    /// index's, and every use is placed on the buffers' lines through it;
    /// one with no place there is left out.
    fn uses(self,
            s:              *const JsonDoc,
            f:              u32,
            row:            u32,
            w:              *JsonWriter,
            mode:           u32,
            const only:     string,
            const new_name: string,
            with_decl:      bool,
            sh:             *const LineShift) {
        var def_file = s->as_int(self.nth(s, row, REF_DEF_FILE))
        if def_file < 0 {
            return
        }

        var def_path = s->str(self.nth(s, s->get(f, SK_FILES), def_file))
        var def_line = s->as_int(self.nth(s, row, REF_DEF_LINE))
        var def_ch   = s->as_int(self.nth(s, row, REF_DEF_CHAR))

        // A file can be indexed under more than one entry; report each
        // location once.
        var seen: [string]

        for var ei: usize = 0; ei < self.entries.size(); ++ei {
            if !self.entries[ei].has_idx {
                continue
            }

            var dl = self.shift_across(sh, ei, def_path, def_line)
            if dl < 0 {
                continue // this index has another text of the declaration's line
            }

            var *o = &self.entries[ei].idx
            var of = o->first(o->get(o->root, SK_FILES))
            while of != json_none() {
                var path = o->get_str(of, SK_PATH)
                if (!only.is_empty()) && (path != only) {
                    of = o->next(of)
                    continue
                }

                var uri    = self.uri_of(path)
                var opened = false
                var r      = o->first(o->get(of, SK_REFS))
                while r != json_none() {
                    var fi = o->as_int(self.nth(o, r, REF_DEF_FILE))
                    var same = (fi >= 0)
                        && (o->as_int(self.nth(o, r, REF_DEF_LINE)) == dl)
                        && (o->as_int(self.nth(o, r, REF_DEF_CHAR)) == def_ch)
                        && (o->str(self.nth(o, o->get(of, SK_FILES), fi)) == def_path)
                    if same
                        && (o->as_int(self.nth(o, r, REF_WIDE)) != 2)
                        && (with_decl || (o->as_int(self.nth(o, r, REF_IS_DECL)) == 0)) {
                        var line = self.shift_out(
                            sh,
                            ei,
                            path,
                            o->as_int(self.nth(o, r, REF_LINE)),
                        )

                        var ch  = o->as_int(self.nth(o, r, REF_CHAR))
                        var len = o->as_int(self.nth(o, r, REF_LEN))
                        var key = f"{path}:{line}:{ch}"
                        var dup = line < 0 // no place on the buffer's lines
                        for var k: usize = 0; k < seen.size(); ++k {
                            if seen[k] == key {
                                dup = true
                            }
                        }

                        if !dup {
                            seen.push(key.copy())
                            if mode == 0 {
                                w->begin_object()
                                w->field(K_URI, uri)
                                w->key(K_RANGE)
                                self.write_range(w, line, ch, len)
                                w->end_object()
                            } else if mode == 1 {
                                w->begin_object()
                                w->key(K_RANGE)
                                self.write_range(w, line, ch, len)
                                w->field_int(K_KIND, DHK_TEXT)
                                w->end_object()
                            } else {
                                if !opened {
                                    w->key(uri)
                                    w->begin_array()
                                    opened = true
                                }

                                w->begin_object()
                                w->key(K_RANGE)
                                self.write_range(w, line, ch, len)
                                w->field(K_NEW_TEXT, new_name)
                                w->end_object()
                            }
                        }
                    }

                    r = o->next(r)
                }

                if opened {
                    w->end_array()
                }

                of = o->next(of)
            }
        }
    }

    // --- the syntax-only pass ---------------------------------------------
}
