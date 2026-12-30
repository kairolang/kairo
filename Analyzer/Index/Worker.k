/// --- The Kairo Project ---------------------- Analyzer/Index/Worker.k --- ///
///
///   `kals --worker`: one analysis of one entry point, as a process.
///
///   The server never runs the compiler in its own address space. A language
///   server spends its life on half-typed code, which is where a compiler's
///   remaining crashes live, and a crash here must cost one stale answer, not
///   the editor's connection. So analysis is a child process: it type-checks
///   the entry with the editor's unsaved buffers laid over the disk, writes
///   ONE JSON document, and exits. If it dies, the server keeps the previous
///   answer.
///
///   Command line:
///
///     kals --worker <out.json> [--cwd <dir>] [--root <dir>] [--overlay <real> <tmp>]...
///          -- <kairo arguments, entry file included>
///
///   Output (one object):
///
///     { "ok": true,
///       "files":       [ <Indexer.k's object per indexed file> ],
///       "wide":        false when the graph was too large to index every
///                      file under --root (only the overlaid buffers are in
///                      "files" then),
///       "diagnostics": [ { "path", "diag": <LSP Diagnostic>,
///                          "fixes": [ { "title", "edits": [ { "path", "range", "newText" } ] } ] } ],
///       "deps":        [ every file the compile read ] }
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
ffi "c++" import "string"
ffi "c++" import "vector"
ffi "c++" import "chrono"
ffi "c" import "stdlib.h"
ffi "c++" import "cstring"
ffi "c++" import "thread"

import API::FS::LinkFS
import Diagnostic::Consumer::DiagConsumer
import Diagnostic::Diagnostic::{
    DiagLabel,
    Diagnostic,
    FixKind,
}
import Diagnostic::Severity::DiagSeverity
import DocumentStore::{
    LineMap,
    path_to_uri,
}
import Driver::CompilerGraph
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerNative
import Driver::TUStage::TUStage
import Index::Hovers
import Index::Indexer::IndexWalker
import Index::Snapshot::*
import Index::Tables
import Index::Tokens::lexical_tokens
import Index::WorkerKeys::*
import Index::Writer
import Json::{
    JsonDoc,
    JsonWriter,
}
import JsonRpc::Transport
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Protocol::*
import Resolution::ModulePath::{
    ModulePath,
    header_path_of,
}
import Sema::SemaContext::SemaContext
import Support::Ascii::copy_strings
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Tooling::ParseAPI::{
    ParseOptions,
    parse_file,
}
import Tooling::SemaObserver::SemaObserver
import Tuning::WIDE_INDEX_LIMIT
import WorkerArgs::*

fn worker_us() -> i64 {
    var t = cxx::std::chrono::steady_clock::now()
    var d = cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
        t.time_since_epoch(),
    )

    return d.count() as i64
}

/// A declaration table the live worker keeps, and the step that walked it.
pub struct KeptTable {
    var block: string = ""
    var seq:   u64    = 0
}

/// runs the indexer over each wanted TU as Sema finishes checking it.
pub class IndexObserver derives SemaObserver {
    /// Files to index: an absolute path prefix, and paths named outright (the
    /// editor's open buffers). Everything else in the graph, the standard
    /// library above all, is only ever a jump TARGET and needs no index.
    pub var root:  string   = ""
    pub var named: [string]

    /// The files' objects, comma-joined: Sema may check TUs on several
    /// threads, so each walk renders to its own writer and appends under the
    /// lock.
    pub var out:   string = ""
    pub var count: usize  = 0

    /// The same, for files indexed only because they are under `root`. Kept
    /// apart so the run can drop them once it knows how large the graph is.
    pub var rest:       string = ""
    pub var rest_count: usize  = 0

    /// `--progress <file>`: every TU Sema finishes checking is counted
    /// into it (the server reads it for its progress report).
    pub var progress: string = ""
    pub var checked:  usize  = 0

    /// Phase timers (section 11, scenario 3): microseconds in the walker and
    /// in rendering its rows, summed over TUs (threads add up).
    pub var walk_us:  i64 = 0
    pub var write_us: i64 = 0
    /// The part of `walk_us` spent on files that get a table alone, and the
    /// time in the layout lines.
    pub var table_us:  i64 = 0
    pub var layout_us: i64 = 0

    /// Files Sema left unchecked for a syntax error (theirs or an
    /// import's): no rows, so the server knows the index does not cover them.
    pub var unchecked: [string]
    /// Files checked without the function bodies their syntax errors are in.
    pub var partial: [string]

    /// The live index worker (LiveWorker.k): each walked file's object is
    /// KEPT, by path, and replaced when the file is walked again, instead
    /// of joined into `out` / `rest`. The process outlives a check, and a
    /// re-check walks only the files it re-checked.
    pub var keep: bool             = false
    pub var kept: {string: string}

    /// The declaration tables (Tables.k), one per Kairo file of the graph,
    /// the library's too: comma-joined for a run; for the live worker kept
    /// by path, each with the step that walked it (`seq`, which the worker
    /// sets before a step), so a snapshot carries the ones its reader has
    /// not got (LiveWorker.k).
    pub var tables:      string              = ""
    pub var table_count: usize               = 0
    pub var seq:         u64                 = 0
    pub var t_kept:      {string: KeptTable}

    /// What the walks share, over the steps of a live worker too (Snapshot.k,
    /// ScopeFacts).
    pub var facts: ScopeFacts

    /// A check or a re-check starts: its tables are step `seq`'s, and the
    /// timers count it alone.
    pub fn begin_step(self, seq: u64) {
        self.seq       = seq
        self.walk_us   = 0
        self.write_us  = 0
        self.table_us  = 0
        self.layout_us = 0
    }

    /* OVERRIDE */
    pub fn on_freed(self) {
        self.facts.clear() // kept by address (ScopeFacts)
    }

    priv var mu_: kairo::std::Mutex

    /// Walked at on_checked, written at on_lowered (or by flush).
    priv var held_: [*IndexWalker]

    pub fn IndexObserver(self) = default

    priv fn count_(self) {
        if self.progress.is_empty() {
            return
        }

        var lock = kairo::std::LockGuard(self.mu_)
        self.checked += 1
        LinkFS::write(self.progress, f"{self.checked}\n")
    }

    priv fn is_named_(self, const path: string) -> bool {
        for var i: usize = 0; i < self.named.size(); ++i {
            if self.named[i] == path {
                return true
            }
        }

        return false
    }

    /* OVERRIDE */
    pub fn on_checked(self, sc: *SemaContext) {
        self.count_()
        if (is_null_addr(sc)) || (is_null_addr(sc->ctx)) || (sc->tu == &null) {
            return
        }

        var fid   = sc->ctx->fid
        var path  = sc->ctx->sm->get_filename(fid)
        var named = self.is_named_(path)
        if (!named) && (self.root.is_empty() || (!path.starts_with(self.root))) {
            // Outside what is indexed (the library): no rows, but its
            // declarations are what the indexed files name and complete.
            // Rows kept from when it was open are of its last text.
            if self.keep {
                var lock = kairo::std::LockGuard(self.mu_)
                self.kept.swap_remove(path)
            }

            if (!sc->ctx->syntax_skipped) && (!unwrap!(sc->tu)->is_foreign) {
                var tw0 = worker_us()
                var *tw = @create IndexWalker(sc)
                tw->run_table(fid)
                var table: string = tw->table.copy()
                @destroy tw
                var lock = kairo::std::LockGuard(self.mu_)
                var dt   = worker_us() - tw0
                self.walk_us += dt
                self.table_us += dt
                self.keep_table_(path, table)
            }

            return
        }

        // Left unchecked for a syntax error in it or in an import
        // (--check-past-syntax-errors): its tree has no resolution to walk,
        // and rows from it would be guesses. The snapshot names it.
        if sc->ctx->syntax_skipped {
            var lock = kairo::std::LockGuard(self.mu_)
            self.unchecked.push(path.copy())
            return
        }

        // Checked with the bodies its syntax errors were in dropped: rows
        // for everything else, none inside those bodies.
        if unwrap!(sc->tu)->recovered_bodies.size() > 0 {
            var lock = kairo::std::LockGuard(self.mu_)
            self.partial.push(path.copy())
        }

        var t0      = worker_us()
        var *walker = @create IndexWalker(sc)
        walker->facts = &self.facts
        walker->run(fid)
        walker->named_ = named
        walker->path_  = path.copy()
        var t1 = worker_us()

        // Held until on_lowered: a type's size is the compiler's layout
        // query, and an ADT has no layout before EnumLayoutLowering builds
        // it (Hovers.k, fill_layouts_).
        var lock = kairo::std::LockGuard(self.mu_)
        self.walk_us += t1 - t0
        self.held_.push(walker)
    }

    /* OVERRIDE */
    pub fn on_lowered(self, sc: *SemaContext) {
        var walker: *IndexWalker? = null
        {
            var lock = kairo::std::LockGuard(self.mu_)
            for var i: usize = 0; i < self.held_.size(); ++i {
                if self.held_[i]->sc == sc {
                    walker        = self.held_[i]
                    self.held_[i] = self.held_[self.held_.size() - 1]
                    self.held_.pop()
                    break
                }
            }
        }

        if walker == null {
            return
        }

        var held: *IndexWalker = walker
        var t0                 = worker_us()
        held->fill_layouts_()
        {
            var lock = kairo::std::LockGuard(self.mu_)
            self.layout_us += worker_us() - t0
        }

        self.finish_(held)
    }

    /// Whatever on_lowered never got back (a run that stopped between the
    /// two calls): written without the layout lines, after the compile.
    pub fn flush(self) {
        while !self.held_.is_empty() {
            var walker: *IndexWalker = self.held_[self.held_.size() - 1]
            self.held_.pop()
            walker->sc = &null
            self.finish_(walker)
        }
    }

    /// Under the lock: `path`'s table is `table` ("": it has none).
    priv fn keep_table_(self, const path: string, const table: string) {
        if table.is_empty() {
            return
        }

        if !self.keep {
            if self.table_count > 0 {
                self.tables += ","
            }

            self.tables += table
            self.table_count += 1
            return
        }

        self.t_kept[path] = KeptTable { block: table.copy(), seq: self.seq }
    }

    priv fn finish_(self, walker: *IndexWalker) {
        var t1 = worker_us()
        var w  = JsonWriter()
        walker->write(&w)
        var named         = walker->named_
        var wpath         = walker->path_.copy()
        var table: string = walker->table.copy()
        @destroy walker

        var t2 = worker_us()

        var lock = kairo::std::LockGuard(self.mu_)
        self.write_us += t2 - t1
        self.keep_table_(wpath, table)
        if self.keep {
            self.kept[wpath] = w.out.copy()
            return
        }

        if named {
            if self.count > 0 {
                self.out += ","
            }

            self.out += w.out
            self.count += 1
        } else {
            if self.rest_count > 0 {
                self.rest += ","
            }

            self.rest += w.out
            self.rest_count += 1
        }
    }
}

/// every diagnostic of the run, rendered as LSP JSON as it arrives.
///
/// ToolDiagConsumer keeps a line and a column; an editor needs the
/// range, the notes as related locations, and the fix-its as edits,
/// so this reads the Diagnostic itself.
pub class DiagCollector derives DiagConsumer {
    pub var out:   string = ""
    pub var count: usize  = 0

    /// The syntax-only pass: keep only what the parser reports (`S<n>`,
    /// not `SC<n>`) and fatals; anything else a one-file parse says (an
    /// import it did not resolve) is not about the text. `errors` counts
    /// the kept errors: none means the buffer parses.
    pub var syntax_only: bool  = false
    pub var errors:      usize = 0
    /// The syntax-only pass: invocations of a macro the file does not
    /// declare (R013E, not kept). Their expansion is another file's text,
    /// so `parsed` holds of this file ALONE: in the graph the expansion
    /// may not parse.
    pub var unknown_macros: usize = 0

    priv var sm_:    *SourceManager
    priv var files_: [FileText]

    pub fn DiagCollector(self, sm: *SourceManager) {
        self.sm_ = sm
    }

    priv fn file_(self, fid: u32) -> usize {
        for var i: usize = 0; i < self.files_.size(); ++i {
            if self.files_[i].fid == fid {
                return i
            }
        }

        var f = FileText()
        f.fid  = fid
        f.path = self.sm_->get_filename(fid)
        var size = self.sm_->get_file_size(fid)
        if size > 0 {
            // The raw bytes. get_text() decodes UTF-8 and keeps one byte per
            // code point, which both corrupts the text and shifts
            // every offset after the first non-ASCII character.
            var view = self.sm_->get_view(self.sm_->get_range(fid, 0, size))
            f.text = string::from_bytes_unchecked(
                unsafe ((view.data() as unsafe *const u8) as *const u8),
                view.size(),
            )
        }

        f.lines.build(f.text)
        self.files_.push(f)
        return self.files_.size() - 1
    }

    /// Writes an LSP range for `r` and returns its file's index.
    ///
    /// `widen`: a zero-width range becomes the character it points at, for
    /// a range that is DRAWN. Never for an edit: widened, an insertion
    /// replaced the character after it (`const ther` for `const other`).
    priv fn range_(self, w: *JsonWriter, r: SourceRange, widen: bool) -> usize {
        var a  = self.sm_->resolve(r.start)
        var fi = self.file_(a.fid as u32)
        var so = a.offset as usize
        var eo = so
        if r.end.is_valid() && (r.end.raw() >= r.start.raw()) {
            eo = so + ((r.end.raw() - r.start.raw()) as usize)
        }

        if eo > self.files_[fi].text.size() {
            eo = self.files_[fi].text.size()
        }

        if so > eo {
            so = eo
        }

        // A zero-width range draws nothing in most editors: widen it to the
        // character it points at, staying on the line.
        if widen && (eo == so) {
            var line = self.files_[fi].lines.line_of(so)
            if so < self.files_[fi].lines.line_end(self.files_[fi].text, line) {
                eo = so + 1
            }
        }

        var *lm = &self.files_[fi].lines
        var *tx = &self.files_[fi].text
        write_lsp_range(
            w,
            lm->line_of(so) as i64,
            lm->character(*tx, so, false) as i64,
            lm->line_of(eo) as i64,
            lm->character(*tx, eo, false) as i64,
        )

        return fi
    }

    /// The span a diagnostic underlines: its primary label when it has one,
    /// else the point it was reported at.
    priv fn span_(self, d: *Diagnostic) -> SourceRange {
        for var i: usize = 0; i < d->labels.size(); ++i {
            if (d->labels[i].style == DiagLabel::Style::Primary)
                && d->labels[i].range.start.is_valid() {
                return d->labels[i].range
            }
        }

        var r = SourceRange::invalid()
        r.start = d->loc
        r.end   = d->loc
        return r
    }

    priv fn fixes_(self, w: *JsonWriter, d: *Diagnostic) {
        for var i: usize = 0; i < d->fixits.size(); ++i {
            // A message-only fix-it is advice, not an edit: nothing to apply.
            if !d->fixits[i].range.start.is_valid() {
                continue
            }

            w->begin_object()
            var title = d->fixits[i].message.copy()
            if title.is_empty() {
                title = "apply fix"
            }

            w->field(K_TITLE, title)
            w->key(SK_EDITS)
            w->begin_array()
            w->begin_object()
            var rw = JsonWriter()
            var fi = self.range_(&rw, d->fixits[i].range, false)
            w->field(SK_PATH, self.files_[fi].path)
            w->field_raw(K_RANGE, rw.out)
            w->field(K_NEW_TEXT, d->fixits[i].replacement)
            w->end_object()
            w->end_array()
            w->end_object()
        }

        for var i: usize = 0; i < d->children.size(); ++i {
            if !is_null_addr(d->children[i]) {
                self.fixes_(w, d->children[i])
            }
        }
    }

    /* OVERRIDE */
    pub fn handle(self, diag: *Diagnostic) {
        if is_null_addr(diag) {
            return
        }

        var sev        = diag->code.severity()
        var lsp: usize = 0
        if (sev == DiagSeverity::Error) || (sev == DiagSeverity::Fatal) {
            lsp = DS_ERROR
        } else if sev == DiagSeverity::Warning {
            lsp = DS_WARNING
        } else if sev == DiagSeverity::Remark {
            lsp = DS_INFORMATION
        } else if sev == DiagSeverity::Note {
            lsp = DS_HINT
        } else {
            return
        }

        if self.syntax_only {
            var code = diag->code as string
            var syn = (code.size() > 1)
                && (code.data()[0] == ('S' as u8))
                && (code.data()[1] != ('C' as u8))
            if (!syn) && (sev != DiagSeverity::Fatal) {
                if code.starts_with("R013") {
                    self.unknown_macros += 1
                }

                return
            }

            if lsp == 1 {
                self.errors += 1
            }
        }

        var w = JsonWriter()
        w.begin_object()

        var path: string = ""
        var dw           = JsonWriter()
        dw.begin_object()
        if diag->has_loc && diag->loc.is_valid() {
            var rw = JsonWriter()
            var fi = self.range_(&rw, self.span_(diag), true)
            path = self.files_[fi].path.copy()
            dw.field_raw(K_RANGE, rw.out)
        } else {
            // No location (a bad flag, a missing root): the editor still has
            // to show it somewhere, and the top of the entry is that place.
            dw.key(K_RANGE)
            write_lsp_range(&dw, 0, 0, 0, 1)
        }

        dw.field_uint(K_SEVERITY, lsp)
        dw.field(K_CODE, diag->code as string)
        dw.field(K_SOURCE, "kairo")

        var msg     = diag->message.copy()
        var related = JsonWriter()
        related.begin_array()
        var nrel: usize = 0
        for var i: usize = 0; i < diag->children.size(); ++i {
            var *c = diag->children[i]
            if is_null_addr(c) {
                continue
            }

            if c->has_loc && c->loc.is_valid() {
                related.begin_object()
                var rw = JsonWriter()
                var fi = self.range_(&rw, self.span_(c), true)
                related.key(K_LOCATION)
                write_lsp_location_raw(
                    &related,
                    path_to_uri(self.files_[fi].path),
                    rw.out,
                )

                related.field(K_MESSAGE, c->message)
                related.end_object()
                nrel += 1
            } else {
                msg += "\nnote: "
                msg += c->message
            }
        }

        related.end_array()

        // A label's text is the short "this is what is wrong here" line the
        // terminal prints under the caret; an editor has no caret line, so
        // it joins the message.
        for var i: usize = 0; i < diag->labels.size(); ++i {
            if (diag->labels[i].style == DiagLabel::Style::Primary)
                && (!diag->labels[i].text.is_empty()) {
                msg += "\n"
                msg += diag->labels[i].text
                break
            }
        }

        dw.field(K_MESSAGE, msg)
        if nrel > 0 {
            dw.field_raw(K_RELATED_INFORMATION, related.out)
        }

        dw.end_object()

        w.field(SK_PATH, path)
        w.field_raw(SK_DIAG, dw.out)
        w.key(SK_FIXES)
        w.begin_array()
        self.fixes_(&w, diag)
        w.end_array()
        w.end_object()

        if self.count > 0 {
            self.out += ","
        }

        self.out += w.out
        self.count += 1
    }
}

/// What completion cannot ask the compiler between runs, and is the entry's
/// rather than a file's: the clang builtins a program can name (each with
/// its type string), the target's predefined macros and the command line's
/// `-D` names, which `defined!` reads (DeclTables.k reads these back).
pub fn write_target_names(w: *JsonWriter, ci: *CompilerInstance) {
    var unsafe *o          = ci->oracle()
    var        ix: [usize]
    if o != &null {
        ix = o->nameable()
    }

    w->key(SK_CLANG_BUILTINS)
    w->begin_array()
    for var k: usize = 0; k < ix.size(); ++k {
        w->str(o->name_at(ix[k]))
    }

    w->end_array()
    w->key(SK_CLANG_SIGS)
    w->begin_array()
    for var k: usize = 0; k < ix.size(); ++k {
        w->str(o->type_string(o->id_at(ix[k])))
    }

    w->end_array()
    w->key(SK_PREDEFINES)
    w->begin_array()
    if o != &null {
        for *n in o->predefined_names() {
            w->str(*n)
        }
    }

    w->end_array()
    w->key(SK_DEFINES)
    w->begin_array()
    for *d in ci->invocation()->pp.defines {
        // `-D NAME=VALUE`: the name.
        var name       = ""
        var n:   usize = 0
        while (n < d->size()) && (d->data()[n] != ('=' as u8)) {
            name.push(d->data()[n])
            n += 1
        }

        w->str(name)
    }

    w->end_array()
}

fn worker_fail(const out_path: string, const why: string) -> i32 {
    var w = JsonWriter()
    w.begin_object()
    w.field_bool(SK_OK, false)
    w.field(SK_ERROR, why)
    w.end_object()
    LinkFS::write(out_path, w.out)
    return 1
}

/// `kals --worker <out> --syntax-only <file> ...`: `file` parsed on its own,
/// with its buffer overlaid. An import is looked for by its place alone, the
/// file it names is not parsed and nothing is checked, so this costs one file's
/// lex, preprocess and parse; its answer is the parser's diagnostics, whether
/// the text parses, and the lexical tokens (keywords, literals, comments) for
/// an editor to draw while it does not.
///
///   { "ok": true, "parsed": bool, "diagnostics": [ as above ], "tokens": [ ... ] }
fn syntax_main(const out_path: string,
               const file:     string,
               real:           *const [string],
               tmps:           *const [string],
               @inout words:   [string]) -> i32 {
    // A test knob: a process pass that takes at least this long, so a test
    // can change the buffer while it runs (smoke.py, stale_syntax).
    var unsafe *delay = getenv(r"KALS_DEBUG_SYNTAX_DELAY_MS")
    if delay != &null {
        var ms = atoi(delay)
        if ms > 0 {
            cxx::std::this_thread::sleep_for(cxx::std::chrono::milliseconds(ms))
        }
    }

    var held: [string]
    held.reserve(real->size())
    var named: [string]
    for var k: usize = 0; k < real->size(); ++k {
        var text: string = ""
        if !LinkFS::read((*tmps)[k], &text) {
            continue
        }

        held.push(text.copy())
        named.push((*real)[k].copy())
    }

    var out = syntax_answer(file, const &named, const &held, &words)
    if !LinkFS::write(out_path, out) {
        return 1
    }

    return 0
}

/// One syntax pass, as the JSON `syntax_main` writes: `file` parsed with
/// each of `real` overlaid by the text beside it in `texts`. A fresh
/// CompilerInstance per pass, so a long-lived caller (the syntax server)
/// carries nothing from one buffer to the next.
fn syntax_answer(const file:   string,
                 real:         *const [string],
                 texts:        *const [string],
                 @inout words: [string]) -> string {
    var *ci = @create CompilerInstance(words.copy())
    finally {
        @destroy ci
    }

    var *collector = @create DiagCollector(ci->sm())
    finally {
        @destroy collector
    }

    collector->syntax_only = true
    if !ci->args_ok() {
        return fail_json("the syntax pass was refused its command line")
    }

    ci->initialize(Path::cwd())
    unwrap!(ci->imp())->ignore_pins() // the pass runs at every edit
    var saved = ci->diag()->take_consumers()
    ci->diag()->add_consumer(collector)
    // No limit on errors, set here because the syntax server builds its
    // own command line: a file parsed alone reports every import it cannot
    // resolve (not kept: not about the text), and under the default limit
    // of twenty the parser's errors after them are lost and the pass says
    // `parsed` of a broken file.
    ci->diag()->set_error_limit(0)

    // The bytes must outlive the pass: the source manager keeps a view.
    for var k: usize = 0; k < real->size(); ++k {
        var unsafe *bytes = unsafe (((*texts)[k].data() as unsafe *const u8) as kairo::std::ConstPtr<u8>)
        ci->sm()->load_overlay(Path((*real)[k]), bytes, (*texts)[k].size())
    }

    var fid = ci->sm()->load_file(Path(file))
    if fid == u32::MAX {
        ci->diag()->restore_consumers(saved.copy())
        return fail_json("cannot read " + file)
    }

    // kfmt's single-file path: preprocess this file alone, parse it, and
    // hand the parser's buffered diagnostics to the engine.
    if unwrap!(ci->pp())->preprocess_one(fid, ModulePath()) {
        var *ctx? = ci->global_scope()->get_context(fid)
        if ctx != &null {
            ci->parse_one(fid)
            ctx->diag_sink.drain_into(ci->diag(), ctx->sm)
        }
    }

    ci->diag()->restore_consumers(saved)

    var ft = FileText()
    ft.fid  = fid
    ft.path = file.copy()
    var size = ci->sm()->get_file_size(fid)
    if size > 0 {
        var view = ci->sm()->get_view(ci->sm()->get_range(fid, 0, size))
        ft.text = string::from_bytes_unchecked(
            unsafe ((view.data() as unsafe *const u8) as *const u8),
            view.size(),
        )
    }

    ft.lines.build(ft.text)

    var w = JsonWriter()
    w.begin_object()
    w.field_bool(SK_OK, true)
    w.field_bool(SK_PARSED, collector->errors == 0)
    w.field_bool(SK_UNSURE, collector->unknown_macros > 0)
    w.field_raw(SK_DIAGNOSTICS, "[" + collector->out + "]")
    lexical_tokens(ci->sm(), fid, const &ft, &w)
    w.end_object()
    return w.out.copy()
}

fn fail_json(const why: string) -> string {
    var w = JsonWriter()
    w.begin_object()
    w.field_bool(SK_OK, false)
    w.field(SK_ERROR, why)
    w.end_object()
    return w.out.copy()
}

/// `kals --worker --syntax-server -- [kairo args]`: the syntax pass of
/// section 11 item 2a without a process per keystroke. Requests and answers
/// are LSP-framed JSON (Content-Length) on stdin and stdout, the same
/// Transport the server speaks to the editor:
///
///   in:  { "id": n, "file": path, "text": buffer }
///   out: { "id": n, "ok", "parsed", "diagnostics", "tokens" } as syntax_main
///
/// Requests queued behind the one being parsed are coalesced per file: only
/// the newest buffer of a file is parsed, the older ones are answered
/// `{ "id": n, "superseded": true }` at once. Exits at EOF.
fn syntax_server_main(const base: [string]) -> i32 {
    var t = Transport()
    while !t.closed {
        if !t.wait(1000) {
            continue
        }

        // Everything already buffered, so a newer buffer of the same file
        // supersedes an older one before either is parsed.
        var ids:   [i64]
        var files: [string]
        var texts: [string]
        while t.wait(0) {
            var d = JsonDoc()
            if !d.parse(t.take()) {
                continue
            }

            var f = d.get_str(d.root, RQ_FILE)
            for var k: usize = 0; k < files.size(); ++k {
                if (files[k] == f) && (ids[k] >= 0) {
                    var sw = JsonWriter()
                    sw.begin_object()
                    sw.field_int(RP_ID, ids[k])
                    sw.field_bool(RP_SUPERSEDED, true)
                    sw.end_object()
                    t.send(sw.out)
                    ids[k] = -1
                }
            }

            ids.push(d.get_int(d.root, RQ_ID))
            files.push(f.copy())
            texts.push(d.get_str(d.root, RQ_TEXT))
        }

        for var k: usize = 0; k < files.size(); ++k {
            if ids[k] < 0 {
                continue
            }

            var words: [string]
            for var i: usize = 0; i < base.size(); ++i {
                words.push(base[i].copy())
            }

            words.push(files[k].copy())
            words.push(CF_TYPE_CHECK_ONLY.copy())
            words.push(CF_THREADS_ONE.copy())
            var real: [string]
            real.push(files[k].copy())
            var txt: [string]
            txt.push(texts[k].copy())
            var body = syntax_answer(files[k], const &real, const &txt, &words)
            var idn  = ids[k]
            // `{"id":N,` spliced before the answer's own members.
            var msg: string = "{\"" + RP_ID + "\":"
            msg += f"{idn}"
            msg += ","
            msg += body[1..].copy()
            t.send(msg)
        }
    }

    return 0
}

/// the worker's whole run. `args` is argv past `--worker`.
pub fn worker_main(const args: [string]) -> i32 {
    if args.size() < 1 {
        return 2
    }

    if args[0] == WA_SYNTAX_SERVER {
        var base: [string]
        var i:    usize    = 1
        if (i < args.size()) && (args[i] == WA_END) {
            i += 1
        }

        while i < args.size() {
            base.push(args[i].copy())
            i += 1
        }

        return syntax_server_main(base)
    }

    var out_path              = args[0].copy()
    var root:        string   = ""
    var syntax_file: string   = ""
    var progress:    string   = ""
    var as_module             = false
    var real:        [string]
    var tmps:        [string]
    // The one C++ container in the Analyzer: CompilerInstance's word
    // constructor takes a std::vector, and that signature is the compiler's.
    var words: [string]

    var i: usize = 1
    while i < args.size() {
        var a = args[i].copy()
        if a == WA_END {
            i += 1
            break
        }

        if (a == WA_CWD) && ((i + 1) < args.size()) {
            // Before anything reads a path: the command's relative -I
            // directories and its entry are relative to this.
            Path::set_cwd(args[i + 1])
            i += 2
            continue
        }

        if (a == WA_ROOT) && ((i + 1) < args.size()) {
            root = args[i + 1].copy()
            i += 2
            continue
        }

        if (a == WA_SYNTAX_ONLY) && ((i + 1) < args.size()) {
            syntax_file = args[i + 1].copy()
            i += 2
            continue
        }

        // The clangd bridge's header job (LanguageServer.md section 15): the
        // file is checked as the module the driver names it, so
        // --emit-headers writes its header, and the snapshot says where.
        if a == WA_AS_MODULE {
            as_module = true
            i += 1
            continue
        }

        if (a == WA_PROGRESS) && ((i + 1) < args.size()) {
            progress = args[i + 1].copy()
            i += 2
            continue
        }

        if (a == WA_OVERLAY) && ((i + 2) < args.size()) {
            real.push(args[i + 1].copy())
            tmps.push(args[i + 2].copy())
            i += 3
            continue
        }

        return worker_fail(out_path, "unknown worker argument: " + a)
    }

    while i < args.size() {
        words.push(args[i].copy())
        i += 1
    }

    // An editor never wants an object file out of a keystroke.
    words.push(CF_TYPE_CHECK_ONLY.copy())
    // After the entry's own arguments, so it wins over a limit they set.
    words.push(CF_NO_ERROR_LIMIT.copy())
    words.push(CF_EVAL_DEPTH.copy())

    // The index run checks what syntax errors leave sound
    // (LanguageServer.md section 9); the syntax pass stops at the parse.
    if syntax_file.is_empty() {
        words.push(CF_CHECK_PAST_SYNTAX_ERRORS.copy())
    }

    if !syntax_file.is_empty() {
        // One file has nothing to share out: a thread pool of every core
        // costs more to start and stop (and to schedule on a busy machine)
        // than the parse it would run.
        words.push(CF_THREADS_ONE.copy())
        return syntax_main(
            out_path,
            syntax_file,
            const &real,
            const &tmps,
            &words,
        )
    }

    // A test knob: a run that takes at least this long, so a test can order
    // a syntax pass before the run of an older text (smoke.py).
    var unsafe *delay = getenv(r"KALS_DEBUG_INDEX_DELAY_MS")
    if delay != &null {
        var ms = atoi(delay)
        if ms > 0 {
            cxx::std::this_thread::sleep_for(cxx::std::chrono::milliseconds(ms))
        }
    }

    var *ci = @create CompilerInstance(words.copy())
    finally {
        @destroy ci
    }

    var *collector = @create DiagCollector(ci->sm())
    var *observer  = @create IndexObserver()
    finally {
        @destroy observer
        @destroy collector
    }

    if !ci->args_ok() {
        return worker_fail(
            out_path,
            "the compile command was rejected: check its flags in kairo_compile.json",
        )
    }

    var inputs = copy_strings(ci->invocation()->input_files)
    if inputs.is_empty() {
        return worker_fail(out_path, "the compile command names no entry file")
    }

    observer->root     = root.copy()
    observer->named    = real.copy()
    observer->progress = progress.copy()

    ci->invocation()->frontend.sema_observer = unsafe (observer as unsafe *void)

    // The editor's buffers, over the disk. The bytes must outlive the
    // compile (the source manager keeps a VIEW), so they are held here, in a
    // vector that never grows after this loop. Staged before the instance is
    // initialized: its import index reads a module.k's pin from the buffer
    // staged for it.
    var held: [string]
    held.reserve(real.size())
    for var k: usize = 0; k < real.size(); ++k {
        var text: string = ""
        if !LinkFS::read(tmps[k], &text) {
            continue
        }

        held.push(text.copy())
        var unsafe *bytes = unsafe ((held[held.size() - 1].data() as unsafe *const u8) as kairo::std::ConstPtr<u8>)
        // Staged, not loaded: the file gets its id where the graph first
        // loads it, as a fresh `kairo` run numbers it. Loaded here it was
        // minted ahead of every file of the graph, and whatever is ordered
        // by file id came out in another order than the compiler's
        // (Tooling::LiveCheck does the same; IncrementalSema.md, "Buffers").
        ci->sm()->stage_overlay(
            Path(real[k]),
            bytes,
            held[held.size() - 1].size(),
        )
    }

    ci->initialize(Path::cwd())

    var saved = ci->diag()->take_consumers()
    ci->diag()->add_consumer(collector)

    var t_run = worker_us()
    var opts  = ParseOptions{}
    opts.stop_at       = TUStage::Sema
    opts.capture_diags = false
    opts.as_module     = as_module
    var unit = parse_file(ci, Path(inputs[0]), opts)
    observer->flush()
    var t_parsed = worker_us()

    ci->diag()->restore_consumers(saved)

    var w = JsonWriter()
    w.begin_object()
    w.field_bool(SK_OK, true)
    var files = observer->out.copy()
    // Without a root only the open buffers were walked, however few files
    // the graph has.
    var wide = (unit.fids.size() <= WIDE_INDEX_LIMIT) && (!observer->root.is_empty())
    if wide && (observer->rest_count > 0) {
        if observer->count > 0 {
            files += ","
        }

        files += observer->rest
    }

    w.field_raw(SK_FILES, "[" + files + "]")
    w.key(SK_UNCHECKED)
    w.begin_array()
    for var k: usize = 0; k < observer->unchecked.size(); ++k {
        w.str(observer->unchecked[k])
    }

    w.end_array()
    w.key(SK_PARTIAL)
    w.begin_array()
    for var k: usize = 0; k < observer->partial.size(); ++k {
        w.str(observer->partial[k])
    }

    w.end_array()
    w.field_bool(SK_WIDE, wide)
    if as_module {
        // Where EmitCXXHeader put the entry's header under --emit-headers,
        // by the emitter's own rule.
        var *imp = unwrap!(ci->imp())
        var stem = ""
        if imp->pins_itself(Path(inputs[0])) {
            stem = Path::stem_of(inputs[0])
        }

        w.field(
            SK_HEADER,
            header_path_of(imp->input_module_path(Path(inputs[0])), stem),
        )

        w.field_int(SK_ERRORS, collector->errors as i64)
    }

    // What kcc gives a C++ file that includes this module: the bridge
    // hands it to clangd, which otherwise parses the header's prelude
    // against the host's standard library and none of kcc's roots. In
    // every snapshot, not the header job's alone: the include directories
    // among them are where an `ffi import "..."` is completed from.
    w.key(SK_CXX_FLAGS)
    w.begin_array()
    for *a in ci->cxx_driver_words() {
        w.str(*a)
    }

    w.end_array()
    // And for a C source that reaches the module through a header.
    w.key(SK_C_FLAGS)
    w.begin_array()
    for *a in ci->c_driver_words() {
        w.str(*a)
    }

    w.end_array()
    write_target_names(&w, ci)

    w.field_raw(SK_TABLES, "[" + observer->tables + "]")
    w.field_bool(SK_TABLES_ALL, true)
    w.field_raw(SK_DIAGNOSTICS, "[" + collector->out + "]")
    w.key(SK_DEPS)
    w.begin_array()
    for var k: usize = 0; k < unit.fids.size(); ++k {
        w.str(ci->sm()->get_filename(unit.fids[k]))
    }

    // A module.k read for a library's name, and a file passed over for its
    // pin: inputs of the result that are not files of the graph.
    for *f in unwrap!(ci->imp())->pin_files() {
        var held = false
        for var k: usize = 0; k < unit.fids.size(); ++k {
            held = held || (ci->sm()->get_filename(unit.fids[k]) == *f)
        }

        if !held {
            w.str(*f)
        }
    }

    w.end_array()
    // Phase timers: the whole compile (Sema with the walker inside it), the
    // walker's and the row writer's share of it, and the snapshot assembly.
    w.key(SK_TIMING)
    w.begin_object()
    w.field_int(SK_RUN_US, t_parsed - t_run)
    w.field_int(SK_WALK_US, observer->walk_us)
    w.field_int(SK_WRITE_US, observer->write_us)
    w.field_int(SK_ASSEMBLE_US, worker_us() - t_parsed)
    w.field_uint(SK_UNIT_FIDS, unit.fids.size())
    w.end_object()
    w.end_object()

    if !LinkFS::write(out_path, w.out) {
        return 1
    }

    return 0
}
