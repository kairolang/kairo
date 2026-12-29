/// --- The Kairo Project --------------------- Analyzer/Server/Workers.k --- ///
///
///   Worker processes: argv, launch, reap, and installing an index run's snapshot.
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
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "chrono"
ffi "c" import "stdlib.h"

import API::FS::LinkFS
import API::RunProgram::RunProgram
import DocumentStore::{
    DocumentStore,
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
import Resolution::ModulePath::*
import Server::ClangdBridge::*
import Server::CodeActions::*
import Server::Completion::*
import Server::Diagnostics::*
import Server::Features::*
import Server::Formatting::*
import Server::Lifecycle::*
import Server::LiveIndex::*
import Server::Lookup::*
import Server::Navigation::*
import Server::Output::*
import Server::Scheduling::*
import Server::Server::*
import Server::SignatureHelp::*
import Server::Structure::*
import Server::SyntaxWorker::*
import Server::TextUtil::*
import Server::Tokens::*
import Support::Ascii::{
    utf8_ceil,
    utf8_next,
}
import Support::FileIO::AtomicFile::now_ns
import Support::FileIO::Path::Path
import TextScan::{
    InterfacePlan,
    Span,
    call_at,
    interface_for,
    spans,
}
import Tuning::*
import WorkerArgs::*
import Workspace::CompileCommandsLoader::Project
import std::io

/// Is the graph of snapshot `doc` within WIDE_INDEX_LIMIT? By the worker's own
/// count: SK_DEPS holds the pins' module.k files too, and SK_WIDE is false of
/// every run without `--root`, so by either one a run could ask for another
/// without end.
fn graph_is_narrow(doc: *const JsonDoc) -> bool {
    return doc->get_int(doc->get(doc->root, SK_TIMING), SK_UNIT_FIDS) <= (WIDE_INDEX_LIMIT as i64)
}

extend Server {
    /// Reads KALS_DEBUG_LAUNCH_FAIL (`index=1,syntax=2`): a test makes a
    /// launch fail on purpose, which no real setup does on demand.
    fn read_debug_knobs_(self) {
        var unsafe *env = getenv(r"KALS_DEBUG_LAUNCH_FAIL")
        if env == &null {
            return
        }

        var spec = string(unsafe ((env as unsafe *const u8) as *const u8))
        var name: string = ""
        var n:    u32    = 0
        var in_n         = false
        for var i: usize = 0; i <= spec.size(); ++i {
            if (i == spec.size()) || (spec.data()[i] == (',' as u8)) { // ','
                if !name.is_empty() {
                    self.dbg_fail_kind.push(name.copy())
                    self.dbg_fail_left.push(n)
                }

                name = ""
                n    = 0
                in_n = false
            } else if spec.data()[i] == ('=' as u8) { // '='
                in_n = true
            } else if in_n {
                if (spec.data()[i] >= ('0' as u8)) && (spec.data()[i] <= ('9' as u8)) {
                    n = (n * 10) + ((spec.data()[i] - 48) as u32)
                }
            } else {
                var e = utf8_next(spec, i)
                name += spec[i..e]
                i = e - 1
            }
        }
    }

    /// True when the knob says the next launch of `kind` is to fail.
    fn debug_refuse_(self, const kind: string) -> bool {
        for var i: usize = 0; i < self.dbg_fail_kind.size(); ++i {
            if (self.dbg_fail_kind[i] == kind) && (self.dbg_fail_left[i] > 0) {
                self.dbg_fail_left[i] -= 1
                self.trace(
                    "debug: launch of " + kind + " refused (KALS_DEBUG_LAUNCH_FAIL)",
                )

                return true
            }
        }

        return false
    }

    /// Buffer `i`'s text as a scratch file a worker reads as its overlay,
    /// written again only when the buffer changed since (sync it first).
    /// The file it replaces is removed once no worker runs.
    fn overlay_of_(self, i: usize) -> string {
        if (self.docs.docs[i].tmp_rev != self.docs.docs[i].revision)
            || self.docs.docs[i].tmp_path.is_empty() {
            if !self.docs.docs[i].tmp_path.is_empty() {
                self.garbage.push(self.docs.docs[i].tmp_path.copy())
            }

            self.docs.docs[i].tmp_path = self.scratch(kairo_dot_ext())
            self.docs.docs[i].tmp_rev  = self.docs.docs[i].revision
            LinkFS::write(self.docs.docs[i].tmp_path, self.docs.docs[i].text)
        }

        return self.docs.docs[i].tmp_path.copy()
    }

    fn scratch(self, const suffix: string) -> string {
        self.seq += 1
        return Path::join_str(self.tmp, f"k{self.seq}{suffix}")
    }

    /// Starts `argv` with its output in `log`. False when it could not start.
    fn launch(self, const argv: [string], const log: string, pi: *llvm::sys::ProcessInfo) -> bool {
        return RunProgram::start(argv, log, log, pi).is_empty()
    }

    /// In the backoff after a refused launch: a start function returns at
    /// once rather than build a command line that launch_job refuses.
    fn launch_held(const self) -> bool {
        return now_ms() < self.launch_after_ms
    }

    /// Starts job `j`'s worker, `argv`, for a start function. The caller
    /// makes its owner's "started" transition (the entry no longer due, the
    /// buffer's pass begun, the bridge row clean) only on Started: on Refused
    /// the work is still due and is tried again, LAUNCH_RETRY_MS later and
    /// doubling, so neither a passing failure drops it nor a binary that
    /// cannot start is spawned on every loop turn. `kind` names it in the
    /// log and to KALS_DEBUG_LAUNCH_FAIL.
    fn launch_job(self, const argv: [string], j: *Job, const kind: string) -> LaunchResult {
        if self.launch_held() {
            return LaunchResult::Refused // the backoff of an earlier refusal
        }

        var now = now_ms()

        if self.debug_refuse_(kind) || (!self.launch(argv, j->log, &j->pi)) {
            // Once per run of refusals: the retries say nothing new.
            if self.launch_refusals == 0 {
                self.log(
                    f"cannot start a worker ({self.exe}) for a {kind} job; trying again",
                )
            }

            var wait = LAUNCH_RETRY_MS
            for var q: u32 = 0; (q < self.launch_refusals) && (wait < LAUNCH_RETRY_MAX_MS); ++q {
                wait = wait * 2
            }

            if wait > LAUNCH_RETRY_MAX_MS {
                wait = LAUNCH_RETRY_MAX_MS
            }

            self.launch_refusals += 1
            self.launch_after_ms = now + wait
            self.trace(
                f"launch refused kind={kind} refusals={self.launch_refusals} retry_ms={wait}",
            )

            self.garbage.push(j->out.copy())
            self.garbage.push(j->log.copy())
            return LaunchResult::Refused
        }

        if self.launch_refusals > 0 {
            self.trace(
                f"launch recovered after {self.launch_refusals} refusal(s)",
            )
        }

        self.launch_refusals = 0
        self.launch_after_ms = 0
        return LaunchResult::Started
    }

    /// Runs `argv` to completion with its output in `out` and its messages in
    /// `err`; its exit code, or -1 when it could not start. For kfmt, whose
    /// output replaces a buffer and so holds nothing else.
    fn run_and_wait(self, const argv: [string], const out: string, const err: string) -> i32 {
        var pi: llvm::sys::ProcessInfo
        if !RunProgram::start(argv, out, err, &pi).is_empty() {
            return -1
        }

        return RunProgram::wait(&pi, -1).ReturnCode
    }

    /// Is entry `ei`'s next run started with `--root`? That indexes every file
    /// under the project, and the worker drops those rows again when the graph
    /// is wide (WIDE_INDEX_LIMIT): on the kals graph (418 files) walking them
    /// was 2.2 s of CPU in a 10 s run. A graph last seen wide is run without
    /// it; a run that finds it narrow again is rerun with it (finish_index).
    fn indexes_project_(const self, ei: usize) -> bool {
        return (!self.entries[ei].has_snap) || graph_is_narrow(const &self.entries[ei].snap)
    }

    /// The worker command for entry `ei`. `marked_path` / `marked_tmp`
    /// substitute one buffer's text (a completion request's marked copy).
    fn worker_argv(self,
                   ei:                usize,
                   const out:         string,
                   const marked_path: string,
                   const marked_tmp:  string) -> [string] {
        self.docs.sync_all()
        var argv: [string]
        argv.push(self.exe.copy())
        argv.push(WA_WORKER.copy())
        argv.push(out.copy())
        argv.push(WA_CWD.copy())
        argv.push(self.entries[ei].dir.copy())
        if self.indexes_project_(ei) {
            argv.push(WA_ROOT.copy())
            argv.push(self.project.dir.copy())
        }

        for var i: usize = 0; i < self.docs.docs.size(); ++i {
            var path = self.docs.docs[i].path.copy()
            // Before the first run the entry's files are unknown, so every
            // buffer is offered; one the graph never loads is ignored.
            if self.entries[ei].ran && (!self.entries[ei].holds(path)) {
                continue
            }

            if path == marked_path {
                continue
            }

            argv.push(WA_OVERLAY.copy())
            argv.push(path.copy())
            argv.push(self.overlay_of_(i))
        }

        if !marked_path.is_empty() {
            argv.push(WA_OVERLAY.copy())
            argv.push(marked_path.copy())
            argv.push(marked_tmp.copy())
        }

        argv.push(WA_END.copy())
        for var i: usize = 0; i < self.entries[ei].args.size(); ++i {
            argv.push(self.entries[ei].args[i].copy())
        }

        argv.push(self.entries[ei].entry.copy())
        return argv
    }

    /// Workers of `kind` in flight.
    fn running(const self, kind: JobKind) -> usize {
        var n: usize = 0
        for var i: usize = 0; i < self.jobs.size(); ++i {
            if self.jobs[i].kind == kind {
                n += 1
            }
        }

        return n
    }

    /// May entry `ei` start now? One worker is always allowed. A second runs
    /// beside it only when BOTH graphs are known to be small: a worker is a
    /// whole compile, and two of a large tree is tens of GB.
    fn can_start(const self, ei: usize) -> bool {
        // A live worker answering a request is a run of its graph.
        var n = self.running(JobKind::Index) + self.live_busy_others(ei)
        if n == 0 {
            return true
        }

        if n >= self.max_index {
            return false
        }

        if (!self.entries[ei].ran) || (self.entries[ei].files.size() > WIDE_INDEX_LIMIT) {
            return false
        }

        for var i: usize = 0; i < self.jobs.size(); ++i {
            if self.jobs[i].kind != JobKind::Index {
                continue
            }

            var o = self.entry_by_id(self.jobs[i].entry_id)
            if (o == usize::MAX)
                || (!self.entries[o].ran)
                || (self.entries[o].files.size() > WIDE_INDEX_LIMIT) {
                return false
            }
        }

        return true
    }

    fn start_index(self, ei: usize) {
        if self.launch_held() {
            return // still due
        }

        var j = Job()
        j.kind       = JobKind::Index
        j.entry_id   = self.entries[ei].id
        j.out        = self.scratch(".json")
        j.log        = self.scratch(".log")
        j.rev        = self.rev
        j.started_ms = now_ms()
        j.began_ns   = now_ns()

        var wargv = self.worker_argv(ei, j.out, "", "")
        j.rooted = self.indexes_project_(ei)

        // The texts this run reads, as worker_argv chose them (it synced
        // every buffer): the same test, so a buffer it did not overlay, read
        // from the disk if at all, is never recorded as indexed.
        for var b: usize = 0; b < self.docs.docs.size(); ++b {
            if self.entries[ei].ran && (!self.entries[ei].holds(self.docs.docs[b].path)) {
                continue
            }

            j.text_paths.push(self.docs.docs[b].path.copy())
            j.texts.push(self.docs.docs[b].text.copy())
        }

        // A first analysis, or one already known to be slow, is long enough
        // that an editor showing nothing looks frozen: show progress. The
        // worker counts the files it has checked into a small file the loop
        // reads (section 14).
        var argv: [string]
        for var q: usize = 0; q < 3; ++q {
            argv.push(wargv[q].copy())
        }

        var want = (!self.entries[ei].ran) || self.entries[ei].slow
        if want {
            j.prog_file = self.scratch(".prog")
            argv.push(WA_PROGRESS.copy())
            argv.push(j.prog_file.copy())
        }

        for var q: usize = 3; q < wargv.size(); ++q {
            argv.push(wargv[q].copy())
        }

        if self.launch_job(argv, &j, "index") != LaunchResult::Started {
            if !j.prog_file.is_empty() {
                self.garbage.push(j.prog_file.copy())
            }

            // Still due, and retried after the backoff (a request waiting
            // for the entry's first index waits for it). Past
            // LAUNCH_GIVE_UP refusals in a row the run is not coming: the
            // entry counts as run, with no snapshot, so what waits on it is
            // answered from nothing now, and it is tried again on its next
            // change.
            if self.launch_refusals >= LAUNCH_GIVE_UP {
                self.say(
                    MSG_WARNING,
                    f"cannot start a worker ({self.exe}): {self.entries[ei].entry} is not analysed until it changes",
                )

                self.entries[ei].dirty    = false
                self.entries[ei].ran      = true
                self.entries[ei].done_rev = j.rev
                self.retry_parked(false)
            }

            return
        }

        self.entries[ei].dirty = false
        self.trace(f"index start entry={self.entries[ei].entry} rev={j.rev}")

        // Only for a run that started: a begin is always followed by an end.
        if want && self.progress_ok {
            j.progress = self.progress_create()
            var m = self.entries[ei].files.size() as i64
            if m > 0 {
                self.progress(j.progress, "begin", f"0/{m}", 0)
            } else {
                self.progress(
                    j.progress,
                    "begin",
                    Path::filename_of(self.entries[ei].entry),
                    -1,
                )
            }
        } else if want {
            self.say(MSG_LOG, "indexing " + self.entries[ei].entry)
        }

        self.entries[ei].running = true
        self.jobs.push(j)
    }

    /// Looks at every worker; finishes the ones that have exited.
    fn reap(self) {
        var i: usize = 0
        while i < self.jobs.size() {
            var done = RunProgram::wait(&self.jobs[i].pi, 0)

            if done.Pid == 0 {
                i += 1
                continue // still running
            }

            var j = self.jobs[i].copy()
            // Order does not matter: swap the last one in and drop the tail.
            self.jobs[i] = self.jobs[self.jobs.size() - 1].copy()
            self.jobs.pop()
            if j.kind == JobKind::Index {
                self.finish_index(&j, done.ReturnCode)
                if !j.progress.is_empty() {
                    self.progress(j.progress, "end", "", -1)
                }

                if !j.prog_file.is_empty() {
                    self.garbage.push(j.prog_file.copy())
                }
            } else if j.kind == JobKind::Syntax {
                self.finish_syntax(&j, done.ReturnCode)
            } else if j.kind == JobKind::Header {
                self.finish_header_(&j, done.ReturnCode)
            } else {
                self.finish_complete(&j, done.ReturnCode)
            }

            self.garbage.push(j.out.copy())
            self.garbage.push(j.log.copy())
            if !j.marked.is_empty() {
                self.garbage.push(j.marked.copy())
            }
        }

        if self.jobs.is_empty() && (self.live_inflight() == 0) && (!self.garbage.is_empty()) {
            // Only now: a running worker reads its overlays when it starts,
            // and a file removed under it would turn into an empty buffer.
            var keep: [string]
            for var g: usize = 0; g < self.garbage.size(); ++g {
                var live = false
                for var d: usize = 0; d < self.docs.docs.size(); ++d {
                    if self.docs.docs[d].tmp_path == self.garbage[g] {
                        live = true
                    }
                }

                if live {
                    keep.push(self.garbage[g].copy())
                } else {
                    Path::remove_file(self.garbage[g])
                }
            }

            self.garbage = keep.copy()
        }
    }

    /// One notification per finished run, with the revision it saw and the
    /// revision now: a status display, or a test, can tell "caught up" (the
    /// two are equal) from "another run is due". `$/` marks it as one a
    /// client may ignore. Sent AFTER the run's diagnostics, so a client that
    /// waits for it has them.
    fn analysed_(self, ei: usize, j: *Job, rc: i32) {
        var aw = JsonWriter()
        aw.begin_object()
        aw.field("entry", self.entries[ei].entry)
        aw.field_uint("revision", j->rev as usize)
        aw.field_uint("current", self.entries[ei].change_rev as usize)
        aw.field_int("exitCode", rc as i64)
        // A live worker's answer says what it did; a process's has no more
        // to say than that it ran.
        if j->live {
            aw.field("mode", j->l_mode)
            aw.field("why", j->l_why)
            aw.field_uint("rechecked", j->l_rechecked)
            aw.field_uint("pending", j->l_pending)
            // Buffers that do not parse were tried aside, not kept: how
            // each went (LiveIndex.k).
            if !j->l_aside.is_empty() {
                aw.field("aside", j->l_aside)
            }
        }

        aw.end_object()
        self.notify(M_KALS_ANALYSED, aw.out)
    }

    fn finish_index(self, j: *Job, rc: i32) {
        // The project was reloaded, or the entry retired, under this run:
        // its result belongs to no entry now (disown_runs_ killed it).
        var ei = self.entry_by_id(j->entry_id)
        if ei == usize::MAX {
            self.trace(
                f"index dropped entry_id={j->entry_id} rev={j->rev}: its entry is gone",
            )

            return
        }

        // Killed by a later change (touch): no result, no crash report, and
        // `slow` keeps what the last whole run measured. touch left the
        // entry dirty, so the loop starts it again after the debounce.
        if j->stale {
            self.entries[ei].running = false
            self.entries[ei].dirty   = true
            self.trace(
                f"index dropped entry={self.entries[ei].entry} rev={j->rev}",
            )

            return
        }

        self.entries[ei].running  = false
        self.entries[ei].ran      = true
        self.entries[ei].done_rev = j->rev

        // Re-judged every run: an entry that got fast again (a release
        // build of the server, a smaller graph) goes back to exact answers.
        var took = now_ms() - j->started_ms
        self.entries[ei].slow = took > SLOW_RUN_MS
        self.trace(
            f"index done entry={self.entries[ei].entry} rc={rc} rev={j->rev}",
        )

        // What installing a snapshot costs (section 11, scenario 2): traced
        // per run as `install`.
        var t0             = now_us()
        var text:   string = ""
        var doc            = JsonDoc()
        var read_ok        = LinkFS::read(j->out, &text)
        var t1             = now_us()
        var ok = read_ok && doc.parse(text) && doc.get_bool(doc.root, SK_OK)
        var t2 = now_us()
        if !ok {
            // A crash (no output) or a refused command line. The last good
            // snapshot stays; say why once, where the user can find it.
            var why = doc.get_str(doc.root, SK_ERROR)
            if why.is_empty() {
                var tail: string = ""
                LinkFS::read(j->log, &tail)
                if tail.size() > 600 {
                    var from = utf8_ceil(tail, tail.size() - 600)
                    tail = tail[from..].copy()
                }

                why = f"the analysis of {self.entries[ei].entry} stopped (exit {rc}); showing the last good results\n" + tail
            }

            self.say(MSG_WARNING, why)
            // The entry file may be what is missing.
            self.disk.seek(self.entries[ei].entry, j->began_ns, now_ms())
            self.analysed_(ei, j, rc)
            self.retry_parked(false)
            return
        }

        // The first result for an entry, and any run slow enough to be felt,
        // is worth a line; a run per keystroke on a small project is not.
        if (!self.entries[ei].has_snap) || (took > SLOW_RUN_MS) {
            var nd = doc.count(doc.get(doc.root, SK_DIAGNOSTICS))
            var nf = doc.count(doc.get(doc.root, SK_DEPS))
            self.say(
                MSG_LOG,
                f"analysed {self.entries[ei].entry}: {nf} files, {nd} diagnostics, {took} ms",
            )
        }

        // Narrow again: the files under the root were not walked.
        if (!j->rooted) && graph_is_narrow(const &doc) {
            self.entries[ei].dirty = true
        }

        // The declaration tables it brought (all of them, or the files
        // walked since the last snapshot installed): kept whatever becomes
        // of the rows below, since a table is of a file that was checked.
        var tt0  = now_us()
        var ntab = self.entries[ei].tb.merge(const &doc)
        if doc.get(doc.root, SK_TABLES_SEQ) != json_none() {
            self.entries[ei].tb_have = doc.get_int(doc.root, SK_TABLES_SEQ) as u64
        }

        var tables_us = now_us() - tt0
        self.entries[ei].snap     = doc.copy()
        self.entries[ei].has_snap = true
        self.entries[ei].snap_rev = j->rev
        // A process checks every file. A live worker's count is live_answer's
        if !j->live {
            self.entries[ei].live_pending = 0
        }

        var t3 = now_us()
        var t4 = t3
        if (doc.count(doc.get(doc.root, SK_FILES)) > 0) && self.index_installs(ei, const &doc) {
            self.entries[ei].idx       = doc.copy()
            self.entries[ei].has_idx   = true
            self.entries[ei].idx_rev   = j->rev
            self.entries[ei].idx_paths = j->text_paths.copy()
            self.entries[ei].idx_texts = j->texts.copy()
            t4                         = now_us()
            self.index_cache(ei)

            // Only a buffer this index has rows for: one the graph never
            // loaded keeps whatever another entry recorded.
            for var q: usize = 0; q < j->texts.size(); ++q {
                var tdi = self.docs.index_of_path(j->text_paths[q])
                if (tdi != usize::MAX) && (self.file_node(ei, j->text_paths[q]) != json_none()) {
                    self.docs.docs[tdi].set_indexed(
                        j->texts[q],
                        j->rev,
                        self.entries[ei].entry,
                    )
                }
            }
        }

        var t5 = now_us()

        // The graph may have grown or shrunk with this edit.
        self.entries[ei].files.clear()
        var d = self.entries[ei].snap.first(
            self.entries[ei].snap.get(self.entries[ei].snap.root, SK_DEPS),
        )

        while d != json_none() {
            var dep = self.entries[ei].snap.str(d)
            self.disk.read(dep, j->began_ns)
            self.entries[ei].files.push(dep)
            d = self.entries[ei].snap.next(d)
        }

        self.disk.seek(self.entries[ei].entry, j->began_ns, now_ms())
        self.seek_imports_(ei, j->began_ns)
        self.disk.stale = true

        // A stand-alone entry for a file this run turned out to hold is
        // redundant now: the project entry answers for it.
        if !self.entries[ei].adhoc {
            for var k: usize = 0; k < self.entries.size(); ++k {
                if self.entries[k].adhoc
                    && (!self.entries[k].entry.is_empty())
                    && self.entries[ei].holds(self.entries[k].entry) {
                    self.retire_(k)
                }
            }
        }

        // A buffer this run read from the DISK: its graph did not hold the
        // file when the run started, so it was not overlaid (worker_argv),
        // and the rows and diagnostics for it are of the disk's text. When
        // the buffer differs (an ad-hoc file the entry has just adopted, or
        // one a new import reaches) it is as if changed now: older than this
        // index, and the entry runs again with it overlaid. So it is when the
        // file changed since the run began, whatever the buffer equals now: the
        // run may have read the text before. The next run is given the buffer.
        for var k: usize = 0; k < self.docs.docs.size(); ++k {
            var kp = self.docs.docs[k].path.copy()
            if !self.entries[ei].holds(kp) {
                continue
            }

            var read_it = false
            var as_read = false
            for var q: usize = 0; q < j->text_paths.size(); ++q {
                if j->text_paths[q] == kp {
                    read_it = true
                    self.docs.docs[k].sync()
                    as_read = self.docs.docs[k].text == j->texts[q]
                }
            }

            // A buffer that did not parse, which a live worker was told to
            // keep its older text of (Job::held_paths): not a run that
            // missed the buffer, and no reason for another. The index is of
            // that older text, which is what the buffer's own revision has
            // to say from here on (it was changed before this run was sent,
            // so by the numbers it would pass for indexed): as if changed
            // now. Its syntax pass is still of this text.
            var held = false
            for var q: usize = 0; q < j->held_paths.size(); ++q {
                if j->held_paths[q] == kp {
                    held = true
                }
            }

            if held {
                // No text of it was ever kept for this entry: the worker
                // read the disk's, which is then what the index is of.
                if (!read_it)
                    && (self.docs.docs[k].idx_entry != self.entries[ei].entry)
                    && self.entries[ei].has_idx
                    && (self.entries[ei].idx_rev == j->rev)
                    && (self.file_node(ei, kp) != json_none()) {
                    var disk: string = ""
                    if LinkFS::read(kp, &disk) {
                        self.docs.docs[k].set_indexed(
                            disk,
                            self.entries[ei].idx_rev,
                            self.entries[ei].entry,
                        )
                    }
                }

                self.docs.docs[k].sync()
                var same = (self.docs.docs[k].idx_entry == self.entries[ei].entry)
                    && (self.docs.docs[k].idx_rev == self.entries[ei].idx_rev)
                    && (self.docs.docs[k].idx_text == self.docs.docs[k].text)
                if (!same) && (self.docs.docs[k].changed_at <= j->rev) {
                    var was = self.docs.docs[k].changed_at
                    self.rev += 1
                    self.docs.docs[k].changed_at = self.rev
                    // The text is the same: what is known of it still holds.
                    // A copy that could not be made (live_answer) would else
                    // be asked for again after every answer.
                    if self.docs.docs[k].probe_ok_at == was {
                        self.docs.docs[k].probe_ok_at = self.rev
                    }

                    if self.docs.docs[k].syn.current(was) {
                        self.docs.docs[k].syn.at = self.rev
                        if self.docs.docs[k].syn.started < self.rev {
                            self.docs.docs[k].syn.started = self.rev
                        }
                    }
                }

                continue
            }

            if read_it {
                // Typed after the run was given its text, before the entry was
                // known to hold the file: the change marked nothing (mark_).
                // Another entry's answer gives a buffer it held back a new
                // revision with the same text, which is no reason to run.
                if (!as_read)
                    && (self.docs.docs[k].changed_at > j->rev)
                    && (self.entries[ei].change_rev < self.docs.docs[k].changed_at) {
                    self.entries[ei].dirty      = true
                    self.entries[ei].change_rev = self.docs.docs[k].changed_at
                }

                continue
            }

            self.disk.look(kp, now_ms(), false)
            var changed = self.disk.found.swap_remove(kp)
            self.docs.docs[k].sync()
            var disk: string = ""
            if (!changed) && LinkFS::read(kp, &disk) && (disk == self.docs.docs[k].text) {
                if self.entries[ei].idx_rev != j->rev {
                    continue
                }

                // The index is of the buffer's text, though older by its
                // revision: without this the file would answer as one changed
                // since, with no run due. A large graph has rows for the
                // buffers the run was given only, so there it runs again
                if self.file_node(ei, kp) != json_none() {
                    self.entries[ei].idx_paths.push(kp.copy())
                    self.entries[ei].idx_texts.push(disk.copy())
                    self.docs.docs[k].set_indexed(
                        disk,
                        j->rev,
                        self.entries[ei].entry,
                    )

                    continue
                }
            }

            self.rev += 1
            self.docs.docs[k].changed_at = self.rev
            self.entries[ei].dirty       = true
            self.entries[ei].change_rev  = self.rev
            // What else read the file or looked for it is due for it too.
            if changed {
                self.mark_(kp, true)
            }

            self.trace(
                "index read " + kp + " from the disk, not its buffer: run again",
            )
        }

        // A buffer the run was given and that was closed before the entry was
        // known to hold the file: closing it marked nothing either, and the
        // index is of a text that is gone. An entry marked since the run began
        // runs again anyway.
        for var q: usize = 0; q < j->text_paths.size(); ++q {
            var path = j->text_paths[q].copy()
            if (self.entries[ei].change_rev > j->rev)
                || (!self.entries[ei].holds(path))
                || (self.docs.index_of_path(path) != usize::MAX) {
                continue
            }

            var disk: string = ""
            if LinkFS::read(path, &disk) && (disk == j->texts[q]) {
                continue
            }

            self.rev += 1
            self.entries[ei].dirty      = true
            self.entries[ei].change_rev = self.rev
        }

        var t6 = now_us()
        self.publish(ei)
        var t7 = now_us()
        var tm = doc.get(doc.root, SK_TIMING)
        self.trace(
            f"install bytes={text.size()} read_us={t1 - t0} parse_us={t2 - t1} snap_copy_us={t3 - t2} idx_copy_us={t4 - t3} cache_us={t5 - t4} publish_us={t7 - t6} tables={ntab} tables_us={tables_us} total_us={t7 - t0} worker=" + doc.dump(
                tm,
            ),
        )

        self.analysed_(ei, j, rc)

        // A buffer this run turned out NOT to hold still needs an entry: try
        // the next candidate (or check it on its own).
        for var k: usize = 0; k < self.docs.docs.size(); ++k {
            self.ensure_entry(self.docs.docs[k].path)
        }

        self.retry_parked(false)

        // A refresh request is for results that changed with NO edit in the
        // buffer they belong to: an open file whose import was edited. Sent
        // after every run it does harm instead: the editor that just drew
        // the answer to its own request is told to throw it away (Zed then
        // shows no semantic tokens at all). So only when some OTHER buffer of
        // this entry is open, and never for the run a buffer's own edit
        // caused.
        var others: usize = 0
        for var k: usize = 0; k < self.docs.docs.size(); ++k {
            if self.entries[ei].holds(self.docs.docs[k].path) {
                others += 1
            }
        }

        if self.entries[ei].owe_refresh {
            others                       = 2
            self.entries[ei].owe_refresh = false
        }

        if (others > 1) && self.refreshed_rev != j->rev {
            self.refreshed_rev = j->rev
            if self.refresh_tokens {
                self.request(M_SEMANTIC_TOKENS_REFRESH)
            }

            if self.refresh_inlays {
                self.request(M_INLAY_HINT_REFRESH)
            }
        }

        // Lenses count uses in other files. An entry due again, or with files
        // still to be re-checked, is compared when its last run lands
        if self.refresh_lenses
            && self.entries[ei].fresh()
            && (self.entries[ei].live_pending == 0)
            && self.lenses_changed(ei) {
            self.request(M_CODE_LENS_REFRESH)
        }
    }
}
