/// --- The Kairo Project ------------------ Analyzer/Server/LiveIndex.k --- ///
///
///   The live index worker, server side (LanguageServer.md section 10;
///   Compiler/Spec/IncrementalSema.md phase 5). With
///   initializationOptions.liveCheck an entry's graph is kept checked in a
///   `kals --worker --index-server` process (Index/LiveWorker.k), and a
///   change is a request to it: the edited file and the files that import
///   it are re-checked, and the snapshot it writes is installed as a run's
///   is (finish_index).
///
///   At most LIVE_MAX_CHILDREN entries hold a worker; another takes the
///   worker of the entry used least recently that has nothing in flight or
///   due. That entry goes on answering from its last snapshot and gets a
///   worker again when it is next run.
///
///   A process per run (Workers.k start_index) stays the fallback and the
///   crash boundary: for an entry that finds no worker to take, for a file no
///   project lists until a run of it was slow, for the revision a worker died
///   or timed out on, and while a worker that keeps dying has its restarts
///   spent (RestartBudget).
///
///   A BUFFER THAT DOES NOT PARSE is not a run of any kind. Its text is sent
///   to the worker to be TRIED AND NOT KEPT (`aside`, Index/LiveWorker.k): a
///   copy of the worker re-checks that file alone, with the function bodies
///   its syntax errors are in dropped when that is all that is wrong with
///   it, and ends. The worker's graph keeps the last text of the buffer
///   that parsed, so the entry's index stays the last good one (answered
///   through LineShift on the lines the edits left alone), every file that
///   imports it keeps its rows, and the next text that parses is one
///   ordinary re-check from there. What the copy found is the buffer's
///   diagnostics until it changes again (Document::side_diags).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///


ffi "c" import "kals_io.h"
ffi "c" import "stdlib.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "optional"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "chrono"

import API::FS::LinkFS
import DocumentStore::DocumentStore
import Index::Snapshot::{
    SK_DIAG,
    SK_DIAGNOSTICS,
    SK_OK,
    SK_PATH,
}
import Index::WorkerKeys::*
import Json::{
    JsonDoc,
    JsonWriter,
    json_none,
}
import JsonRpc::Transport
import Protocol::*
import Resolution::ModulePath::kairo_dot_ext
import Server::Completion::*
import Server::Diagnostics::*
import Server::Output::*
import Server::Scheduling::*
import Server::Server::*
import Server::SyntaxWorker::*
import Server::Workers::*
import Support::FileIO::AtomicFile::now_ns
import Support::FileIO::Path::Path
import Tooling::LiveCheck::{
    WHY_FILE_NOT_PARSED,
    WHY_SYNTAX_OUTSIDE_BODY,
}
import Tuning::*
import WorkerArgs::*
import std::io

/// Whether LiveCheck's reason `why` for refusing a buffer is the buffer's
/// own syntax (Compiler/Tooling/LiveCheck.k: _admit_bodies, _recheck): no
/// compile of the graph checks that text either.
fn refused_for_syntax_(const why: string) -> bool {
    return (why == WHY_SYNTAX_OUTSIDE_BODY) || (why == WHY_FILE_NOT_PARSED)
}

extend Server {
    /// The live child of entry `ei`, or usize::MAX.
    fn live_of(const self, ei: usize) -> usize {
        for var k: usize = 0; k < self.lives.size(); ++k {
            if self.lives[k].entry == self.entries[ei].entry {
                return k
            }
        }

        return usize::MAX
    }

    /// Requests in flight, over every child: scratch files they name must
    /// not be removed, and a live check counts as a run for can_start.
    fn live_inflight(const self) -> usize {
        var n: usize = 0
        for var k: usize = 0; k < self.lives.size(); ++k {
            n += self.lives[k].sent.size()
        }

        return n
    }

    /// Children busy with a request, other than entry `ei`'s own.
    fn live_busy_others(const self, ei: usize) -> usize {
        var n: usize = 0
        for var k: usize = 0; k < self.lives.size(); ++k {
            if (!self.lives[k].sent.is_empty()) && (self.lives[k].entry != self.entries[ei].entry) {
                n += 1
            }
        }

        return n
    }

    /// Is entry `ei` analysed by a live worker? A file checked on its own is
    /// from its first slow run until its buffer is closed: before that a
    /// process answers as fast and keeps no graph in memory. An entry that
    /// has no slot takes one here
    fn live_takes(self, ei: usize) -> bool {
        if (!self.live_on) || self.entries[ei].entry.is_empty() {
            return false
        }

        var k = self.live_of(ei)
        if self.entries[ei].adhoc
            && ((self.docs.index_of_path(self.entries[ei].entry) == usize::MAX)
                || ((k == usize::MAX) && (!self.entries[ei].slow))) {
            return false
        }

        if k == usize::MAX {
            var c = LiveChild()
            c.entry = self.entries[ei].entry.copy()
            self.lives.push(c)
            k = self.lives.size() - 1
        }

        if self.lives[k].failed || self.lives[k].restarts.out_of(LIVE_MAX_RESTARTS) {
            return false
        }

        if !self.lives[k].held {
            self.lives[k].held = self.live_free_slot_(ei)
        }

        return self.lives[k].held
    }

    /// Whether there is a slot for entry `ei`'s worker, stopping one if
    /// need be: of those with nothing in flight whose entry has nothing
    /// due, the one used least recently. An entry with work due is about to
    /// use its worker, and taking it would have the two take each other's
    /// at every change to a file both read, each time a whole check.
    fn live_free_slot_(self, ei: usize) -> bool {
        var held:   usize = 0
        var victim: usize = usize::MAX
        for var k: usize = 0; k < self.lives.size(); ++k {
            if !self.lives[k].held {
                continue
            }

            held += 1
            if (!self.lives[k].sent.is_empty())
                || (!self.lives[k].asks.is_empty())
                || self.live_due_(k) {
                continue
            }

            if (victim == usize::MAX) || (self.lives[k].used < self.lives[victim].used) {
                victim = k
            }
        }

        if held < LIVE_MAX_CHILDREN {
            return true
        }

        // Not before the taker may run: the worker would be stopped for
        // one that only waits.
        if (victim == usize::MAX) || (!self.can_start(ei)) {
            return false
        }

        self.trace("live worker taken from entry=" + self.lives[victim].entry)
        self.live_stop_(victim)
        self.lives[victim].held = false
        return true
    }

    /// Whether the entry of child `k` has a run due or in flight.
    fn live_due_(const self, k: usize) -> bool {
        for var i: usize = 0; i < self.entries.size(); ++i {
            if (self.entries[i].entry == self.lives[k].entry)
                && (self.entries[i].dirty || self.entries[i].running) {
                return true
            }
        }

        return false
    }

    /// Requests of child `k` whose first answer has not come.
    fn live_waiting_(const self, k: usize) -> usize {
        var n: usize = 0
        for var q: usize = 0; q < self.lives[k].sent.size(); ++q {
            if !self.lives[k].sent[q].draining {
                n += 1
            }
        }

        return n
    }

    fn live_spawn_(self, k: usize, ei: usize) -> bool {
        if self.lives[k].failed {
            return false
        }

        if self.lives[k].pid >= 0 {
            return true
        }

        // '\n'-separated words: the shim's argv (kals_child_spawn).
        var words = self.exe.copy() + "\n" + WA_WORKER + "\n" + WA_INDEX_SERVER + "\n" + WA_CWD + "\n" + self.entries[ei].dir
        words += "\n" + WA_ROOT + "\n" + self.project.dir + "\n" + WA_END
        for var i: usize = 0; i < self.entries[ei].args.size(); ++i {
            words += "\n" + self.entries[ei].args[i]
        }

        words += "\n" + self.entries[ei].entry
        var to_child:   i32 = -1
        var from_child: i32 = -1
        var pid: i64 = unsafe kals_child_spawn(
            unsafe &words.data()[0],
            words.size() as u64,
            unsafe &to_child,
            unsafe &from_child,
        )

        if pid < 0 {
            self.lives[k].failed = true
            self.lives[k].held   = false
            self.say(
                MSG_LOG,
                "live index worker unavailable here: " + self.entries[ei].entry + " is analysed by a process per run",
            )

            return false
        }

        // A new worker counts its steps from one: it sends every table.
        self.entries[ei].tb_have = 0
        self.lives[k].pid        = pid
        self.lives[k].steps      = 0
        self.lives[k].base_rss   = -1
        self.lives[k].drained    = 0
        self.lives[k].drains     = 0
        self.lives[k].plateau    = 0
        self.lives[k].sent.clear()
        self.lives[k].t        = Transport()
        self.lives[k].t.fd_in  = from_child
        self.lives[k].t.fd_out = to_child
        self.trace(
            f"live worker started pid={pid} entry={self.entries[ei].entry}",
        )

        return true
    }

    fn live_stop_(self, k: usize) {
        if self.lives[k].pid < 0 {
            return
        }

        unsafe kals_child_stop(
            self.lives[k].pid,
            self.lives[k].t.fd_out,
            self.lives[k].t.fd_in,
        )

        self.lives[k].pid = -1
        for var q: usize = 0; q < self.lives[k].sent.size(); ++q {
            self.garbage.push(self.lives[k].sent[q].out.copy())
            self.live_progress_end_(&self.lives[k].sent[q])
        }

        self.lives[k].sent.clear()

        // A completion it was asked for is a process's now.
        var asks = self.lives[k].asks.copy()
        self.lives[k].asks.clear()
        for var q: usize = 0; q < asks.size(); ++q {
            self.live_ask_falls_back_(&asks[q])
        }
    }

    /// The completion `a` goes to a process of its own (or, when its
    /// entry is gone, is answered with nothing).
    fn live_ask_falls_back_(self, a: *LiveAsk) {
        self.garbage.push(a->out.copy())
        // Nobody waits for it: not worth a whole compile.
        if a->cancelled {
            self.garbage.push(a->marked.copy())
            return
        }

        var ei = self.entry_by_id(a->entry_id)
        if (ei == usize::MAX) || (self.session == Session::ShutDown) {
            self.garbage.push(a->marked.copy())
            self.respond(a->lsp_id, "{\"isIncomplete\":true,\"items\":[]}")
            return
        }

        self.trace("live completion falls back to a process: " + a->path)
        self.complete_by_run_(
            ei,
            a->lsp_id,
            a->path,
            a->member,
            a->edit,
            a->bang,
            a->prefix,
            a->marked,
            a->key,
            a->t0_us,
        )
    }

    /// asks entry `ei`'s live worker for a completion: the marked
    /// buffer `mpath` is tried aside (LiveWorker.k), the file alone,
    /// and the items are what its walk found at the marker. False
    /// when there is no worker to ask: the caller starts a process.
    ///
    /// Not while the entry's first check is still to land (the
    /// worker has no graph to copy; a process is as fast), nor of
    /// a worker that is being restarted. The worker answers
    /// between two steps of whatever it is doing, a queue of
    /// importers included, which it then goes on with.
    fn live_complete_(self,
                      ei:          usize,
                      const id:    string,
                      const path:  string,
                      member:      bool,
                      const edit:  string,
                      const bang:  string,
                      const pre:   string,
                      const mpath: string,
                      key:         u64,
                      t0_us:       i64) -> bool {
        if !self.live_on {
            return false
        }

        var k = self.live_of(ei)
        if (k == usize::MAX)
            || self.lives[k].failed
            || (self.lives[k].pid < 0)
            || (!self.entries[ei].ran)
            || (!self.entries[ei].holds(path)) {
            return false
        }

        var a = LiveAsk()
        self.live_seq += 1
        a.id       = self.live_seq
        a.lsp_id   = id.copy()
        a.entry_id = self.entries[ei].id
        a.path     = path.copy()
        a.marked   = mpath.copy()
        a.out      = self.scratch(".json")
        a.edit     = edit.copy()
        a.bang     = bang.copy()
        a.prefix   = pre.copy()
        a.member   = member
        a.key      = key
        a.ms       = now_ms()
        a.t0_us    = t0_us

        var w = JsonWriter()
        w.begin_object()
        w.field_int(RQ_ID, a.id)
        w.field_bool(RQ_ONLY, true)
        w.field(RQ_ASIDE_OUT, a.out)
        w.key(RQ_ASIDE)
        w.begin_array()
        w.begin_object()
        w.field(RQ_PATH, path)
        w.field(RQ_FILE, mpath)
        w.end_object()
        w.end_array()
        w.end_object()
        self.lives[k].t.send(w.out)
        if self.lives[k].t.closed {
            self.garbage.push(a.out.copy())
            return false
        }

        self.lives[k].used = a.id
        self.lives[k].asks.push(a.copy())
        self.trace(f"live completion sent id={a.id} " + path)
        return true
    }

    /// A begin is always followed by an end, whatever became of the request.
    fn live_progress_end_(self, s: *LiveSent) {
        if !s->progress.is_empty() {
            self.progress(s->progress, "end", "", -1)
            s->progress = ""
        }

        if !s->prog_file.is_empty() {
            self.garbage.push(s->prog_file.copy())
            s->prog_file = ""
        }
    }

    fn live_stop_all(self) {
        for var k: usize = 0; k < self.lives.size(); ++k {
            self.live_stop_(k)
        }

        self.lives.clear()
    }

    /// Sends entry `ei`'s state to its live worker. False when this run
    /// is a process's instead (the caller starts one); true when a request
    /// went out, or one will on a later turn (a verdict is awaited, or
    /// another run holds the slot).
    fn live_send(self, ei: usize) -> bool {
        var k = self.live_of(ei)
        if k == usize::MAX {
            return false
        }

        // A process is running for this entry (a fallback run): its result
        // first, as a second process would wait.
        if self.entries[ei].running && (self.live_waiting_(k) == 0) {
            return true
        }

        if self.lives[k].skip_once {
            self.lives[k].skip_once = false
            return false
        }

        // One whole compile at a time unless every graph is small: the
        // rule of can_start, with a busy live worker counted as a run.
        if (self.live_waiting_(k) == 0)
            && ((!self.can_start(ei))
                || (self.live_busy_others(ei) > 0 && (!self.entries[ei].ran))) {
            return true
        }

        // A changed buffer that does not parse is not sent to be kept (see
        // the head of this file). The syntax pass says whether it does, a
        // few milliseconds after the change; it is waited for, briefly.
        var now = now_ms()
        for var b: usize = 0; b < self.docs.docs.size(); ++b {
            if self.entries[ei].ran && (!self.entries[ei].holds(self.docs.docs[b].path)) {
                continue
            }

            if !self.docs.docs[b].path.ends_with(".k") {
                continue
            }

            var known = self.docs.docs[b].syn.current(
                self.docs.docs[b].changed_at,
            )

            if (!known)
                && (self.docs.docs[b].changed_at > 0)
                && ((now - self.docs.docs[b].changed_ms) < LIVE_SYNTAX_WAIT_MS) {
                return true
            }
        }

        if !self.live_spawn_(k, ei) {
            return false
        }

        self.docs.sync_all()
        var s = LiveSent()
        self.live_seq += 1
        s.id       = self.live_seq
        s.rev      = self.rev
        s.out      = self.scratch(".json")
        s.ms       = now
        s.began_ns = now_ns()

        var aside_files: [string]
        var w                     = JsonWriter()
        w.begin_object()
        w.field_int(RQ_ID, s.id)
        w.field_int(RQ_HAVE, self.entries[ei].tb_have as i64)
        w.field(RQ_OUT, s.out)
        w.key(RQ_OPEN)
        w.begin_array()
        for var b: usize = 0; b < self.docs.docs.size(); ++b {
            var path = self.docs.docs[b].path.copy()
            // Before the first run the entry's files are unknown, so every
            // buffer is offered; one the graph never loads is ignored.
            if self.entries[ei].ran && (!self.entries[ei].holds(path)) {
                continue
            }

            if (self.docs.docs[b].tmp_rev != self.docs.docs[b].revision)
                || self.docs.docs[b].tmp_path.is_empty() {
                if !self.docs.docs[b].tmp_path.is_empty() {
                    self.garbage.push(self.docs.docs[b].tmp_path.copy())
                }

                self.docs.docs[b].tmp_path = self.scratch(".k")
                self.docs.docs[b].tmp_rev  = self.docs.docs[b].revision
                LinkFS::write(
                    self.docs.docs[b].tmp_path,
                    self.docs.docs[b].text,
                )
            }

            // Does not parse: this text is tried aside, and the text the
            // worker KEEPS for the file is the one an index last read (the
            // last that parsed), sent as any buffer is so that a worker
            // started since holds it too. Whichever entry's index that was:
            // a file left out of `open` is a closed one, and its worker
            // goes back to the disk's text. When no such text is known the
            // worker has, and keeps, the disk's.
            // So is a text that parses only as far as the syntax pass can
            // tell (Document::held_back): in the copy first, kept once the
            // copy has checked it whole (live_side_).
            if path.ends_with(".k") && self.docs.docs[b].held_back() {
                if !self.docs.docs[b].idx_entry.is_empty() {
                    if (self.docs.docs[b].held_rev != self.docs.docs[b].idx_rev)
                        || self.docs.docs[b].held_tmp.is_empty() {
                        if !self.docs.docs[b].held_tmp.is_empty() {
                            self.garbage.push(self.docs.docs[b].held_tmp.copy())
                        }

                        self.docs.docs[b].held_tmp = self.scratch(
                            kairo_dot_ext(),
                        )

                        self.docs.docs[b].held_rev = self.docs.docs[b].idx_rev
                        LinkFS::write(
                            self.docs.docs[b].held_tmp,
                            self.docs.docs[b].idx_text,
                        )
                    }

                    w.begin_object()
                    w.field(RQ_PATH, path)
                    w.field(RQ_FILE, self.docs.docs[b].held_tmp)
                    w.end_object()
                    s.text_paths.push(path.copy())
                    s.texts.push(self.docs.docs[b].idx_text.copy())
                }

                s.aside_paths.push(path.copy())
                aside_files.push(self.docs.docs[b].tmp_path.copy())
                continue
            }

            w.begin_object()
            w.field(RQ_PATH, path)
            w.field(RQ_FILE, self.docs.docs[b].tmp_path)
            w.end_object()
            s.text_paths.push(path.copy())
            s.texts.push(self.docs.docs[b].text.copy())
        }

        w.end_array()
        if !s.aside_paths.is_empty() {
            s.aside_out = self.scratch(".json")
            w.field(RQ_ASIDE_OUT, s.aside_out)
            w.key(RQ_ASIDE)
            w.begin_array()
            for var q: usize = 0; q < s.aside_paths.size(); ++q {
                w.begin_object()
                w.field(RQ_PATH, s.aside_paths[q])
                w.field(RQ_FILE, aside_files[q])
                w.end_object()
            }

            w.end_array()
            self.trace(
                f"live aside entry={self.entries[ei].entry}: {s.aside_paths.size()} buffer(s) that do not parse",
            )
        }

        w.key(RQ_CHANGED)
        w.begin_array()
        for var q: usize = 0; q < self.entries[ei].live_changed.size(); ++q {
            w.str(self.entries[ei].live_changed[q])
        }

        w.end_array()
        // A first check, or one already known to be slow, shows progress,
        // as a run does (start_index).
        var want = (!self.entries[ei].ran) || self.entries[ei].slow
        if want {
            s.prog_file = self.scratch(".prog")
            w.field(RQ_PROGRESS, s.prog_file)
        }

        w.end_object()

        self.lives[k].t.send(w.out)
        if self.lives[k].t.closed {
            self.live_lost(k, "exited")
            return false
        }

        if want && self.progress_ok {
            s.progress = self.progress_create()
            var m = self.entries[ei].files.size() as i64
            if m > 0 {
                self.progress(s.progress, "begin", f"0/{m}", 0)
            } else {
                self.progress(
                    s.progress,
                    "begin",
                    Path::filename_of(self.entries[ei].entry),
                    -1,
                )
            }
        } else if want {
            self.say(MSG_LOG, "indexing " + self.entries[ei].entry)
        }

        self.entries[ei].live_changed.clear()
        self.entries[ei].dirty   = false
        self.entries[ei].running = true
        self.lives[k].used       = s.id
        self.lives[k].sent.push(s.copy())
        self.trace(
            f"live send entry={self.entries[ei].entry} rev={s.rev} id={s.id}",
        )

        return true
    }

    /// The worker of child `k` died or hung: its requests are dropped and
    /// the entry's next run is a process, so this revision still gets its
    /// results (and a crash that the text causes is reported by that run).
    fn live_lost(self, k: usize, const why: string) {
        var entry = self.lives[k].entry.copy()
        self.live_stop_(k)
        self.lives[k].skip_once = true
        self.trace("live worker " + why + " entry=" + entry)
        if self.lives[k].restarts.lose(LIVE_MAX_RESTARTS) {
            // live_takes sends every run to a process from here, so there
            // is none left to skip once the budget is forgiven, and the
            // slot is another entry's to use.
            self.lives[k].skip_once = false
            self.lives[k].held      = false
            self.say(
                MSG_WARNING,
                f"live index worker keeps failing: {entry} is analysed by a process per run until {RESTART_FORGIVE_MS / 60000} minutes pass without a failure",
            )
        }

        for var i: usize = 0; i < self.entries.size(); ++i {
            if self.entries[i].entry == entry {
                self.entries[i].running = false
                self.entries[i].dirty   = true
            }
        }
    }

    /// Takes every child's answers.
    fn live_read(self) {
        for var k: usize = 0; k < self.lives.size(); ++k {
            if self.lives[k].pid < 0 {
                continue
            }

            while (self.lives[k].pid >= 0) && self.lives[k].t.wait(0) {
                self.live_answer(k, self.lives[k].t.take())
            }

            if (self.lives[k].pid >= 0) && self.lives[k].t.closed {
                self.live_lost(k, "exited")
            }
        }
    }

    fn live_answer(self, k: usize, const msg: string) {
        var d = JsonDoc()
        if !d.parse(msg) {
            return
        }

        var id = d.get_int(d.root, RP_ID)

        // A completion's: the items are in what the worker's copy wrote.
        if d.get_bool(d.root, RP_ONLY) {
            var rest: [LiveAsk]
            var mine            = LiveAsk()
            var have            = false
            for var q: usize = 0; q < self.lives[k].asks.size(); ++q {
                if self.lives[k].asks[q].id == id {
                    mine = self.lives[k].asks[q].copy()
                    have = true
                } else {
                    rest.push(self.lives[k].asks[q].copy())
                }
            }

            if !have {
                return // past its time: a process has it
            }

            self.lives[k].asks = rest.copy()
            // The copy has to have CHECKED the marked buffer: one it could
            // not make, or one that refused the file (unchecked, none), has
            // no items, and a process finds them.
            var why: string = ""
            var how         = self.live_side_states_(mine.out, &why)
            // Except when the copy refused the text for its own syntax: a
            // process admits a file past its syntax errors by the same rule
            // (Worker.k leaves it unchecked), and would find nothing after a
            // compile of the whole graph. A bare name still has the file's
            // last good outline, the macros and the words (answer_complete_);
            // a member has nothing, and is asked again at the next letter.
            var refused = (d.get_str(d.root, RP_ASIDE) == ASIDE_OK)
                && (how == AS_UNCHECKED)
                && refused_for_syntax_(why)
            if refused && mine.member {
                self.garbage.push(mine.out.copy())
                self.garbage.push(mine.marked.copy())
                if !mine.cancelled {
                    self.respond(
                        mine.lsp_id,
                        "{\"isIncomplete\":true,\"items\":[]}",
                    )

                    self.completed_(HOW_LIVE, WHAT_MEMBER, 0, mine.t0_us)
                }

                return
            }

            if (!refused)
                && ((d.get_str(d.root, RP_ASIDE) != ASIDE_OK)
                    || ((how != AS_CHECKED) && (how != AS_PARTIAL))) {
                self.live_ask_falls_back_(&mine)
                return
            }

            var cj = Job()
            cj.kind      = JobKind::Complete
            cj.entry_id  = mine.entry_id
            cj.out       = mine.out.copy()
            cj.id        = mine.lsp_id.copy()
            cj.path      = mine.path.copy()
            cj.member    = mine.member
            cj.key       = mine.key
            cj.edit      = mine.edit.copy()
            cj.bang      = mine.bang.copy()
            cj.prefix    = mine.prefix.copy()
            cj.how       = HOW_LIVE.copy()
            cj.t0_us     = mine.t0_us
            cj.cancelled = mine.cancelled
            self.trace(f"live completion done id={id} {now_ms() - mine.ms} ms")
            self.finish_complete(&cj, 0)
            self.garbage.push(mine.out.copy())
            self.garbage.push(mine.marked.copy())
            return
        }

        var at = usize::MAX
        for var q: usize = 0; q < self.lives[k].sent.size(); ++q {
            if self.lives[k].sent[q].id == id {
                at = q
            }
        }

        if at == usize::MAX {
            return
        }

        // More answers come under this id while files are queued.
        var bg      = d.get_bool(d.root, RP_BG)
        var pending = d.get_int(d.root, RP_PENDING)
        var more    = d.get_bool(d.root, RP_OK) && (pending > 0)
        self.lives[k].sent[at].draining = more
        self.lives[k].sent[at].ms       = now_ms()
        var s = self.lives[k].sent[at].copy()
        if !more {
            var rest: [LiveSent]
            for var q: usize = 0; q < self.lives[k].sent.size(); ++q {
                if q != at {
                    rest.push(self.lives[k].sent[q].copy())
                }
            }

            self.lives[k].sent = rest.copy()
        } else {
            self.lives[k].sent[at].progress  = ""
            self.lives[k].sent[at].prog_file = ""
        }

        var ptoken = s.progress.copy()
        s.progress = ""
        self.live_progress_end_(&s)

        var ei = usize::MAX
        for var i: usize = 0; i < self.entries.size(); ++i {
            if self.entries[i].entry == self.lives[k].entry {
                ei = i
            }
        }

        if (!ptoken.is_empty()) && ((ei == usize::MAX) || (!d.get_bool(d.root, RP_OK))) {
            self.progress(ptoken, "end", "", -1)
            ptoken = ""
        }

        if (!bg) && (!s.aside_out.is_empty()) {
            self.garbage.push(s.aside_out.copy()) // read below, in this call
        }

        if d.get_bool(d.root, RP_SUPERSEDED) {
            self.garbage.push(s.out.copy())
            self.trace(f"live superseded id={id}")
            return
        }

        // A whole check is no drain.
        if d.get_str(d.root, RP_MODE) == "full" {
            self.lives[k].drained = 0
        } else {
            self.lives[k].drained += d.get_int(d.root, RP_RECHECKED)
        }

        // A slice's snapshot is a file of its own; a slice that changed
        // nothing a snapshot holds sends none.
        var out = d.get_str(d.root, RP_OUT)
        // Nor is a slice installed over something newer: a process run of
        // a later text (a buffer that stopped parsing while files were
        // queued) that is in flight, or has landed. Its snapshot is of the
        // text before that run's, and installing it would put the older
        // result, and the older revision, back.
        var newer = false
        if bg && (ei != usize::MAX) {
            newer = self.entries[ei].has_snap && (s.rev < self.entries[ei].snap_rev)
            for var q: usize = 0; q < self.jobs.size(); ++q {
                if (self.jobs[q].kind == JobKind::Index)
                    && (self.jobs[q].entry_id == self.entries[ei].id) {
                    newer = true
                }
            }
        }

        if newer && (!out.is_empty()) {
            self.garbage.push(out.copy())
            out = ""
        }

        if bg && out.is_empty() && d.get_bool(d.root, RP_OK) && (ei != usize::MAX) {
            self.entries[ei].live_pending = pending as usize
            var nj = Job()
            nj.kind        = JobKind::Index
            nj.entry_id    = self.entries[ei].id
            nj.rev         = s.rev
            nj.live        = true
            nj.l_mode      = d.get_str(d.root, RP_MODE)
            nj.l_why       = d.get_str(d.root, RP_WHY)
            nj.l_rechecked = d.get_int(d.root, RP_RECHECKED) as usize
            nj.l_pending   = pending as usize
            self.analysed_(ei, &nj, 0)
            return
        }

        if out.is_empty() {
            out = s.out.copy()
        }

        if ei == usize::MAX {
            self.garbage.push(s.out.copy())
            return // the project was reloaded under this request
        }

        if !d.get_bool(d.root, RP_OK) {
            // The command line was refused: the process run says so in
            // the words a user is shown, and the worker starts over.
            self.garbage.push(s.out.copy())
            self.live_stop_(k)
            self.lives[k].skip_once  = true
            self.entries[ei].running = false
            self.entries[ei].dirty   = true
            return
        }

        self.lives[k].steps += 1
        var j = Job()
        j.kind     = JobKind::Index
        j.entry_id = self.entries[ei].id
        j.out      = out.copy()
        j.rev      = s.rev
        j.began_ns = s.began_ns
        // A slice took what the worker says it took, not the time since
        // the request: `slow` is about how long an answer is waited for.
        j.started_ms = if (bg) => (now_ms() - (d.get_int(d.root, RP_US) / 1000)) else => (s.ms)
        j.rooted      = true
        j.text_paths  = s.text_paths.copy()
        j.texts       = s.texts.copy()
        j.live        = true
        j.l_mode      = d.get_str(d.root, RP_MODE)
        j.l_why       = d.get_str(d.root, RP_WHY)
        j.l_rechecked = d.get_int(d.root, RP_RECHECKED) as usize
        j.l_pending   = d.get_int(d.root, RP_PENDING) as usize
        j.held_paths  = s.aside_paths.copy()
        // The buffers tried aside that are still the text that was sent.
        var tried: [string]
        if (!bg) && (d.get_str(d.root, RP_ASIDE) == ASIDE_OK) {
            for var q: usize = 0; q < s.aside_paths.size(); ++q {
                var tdi = self.docs.index_of_path(s.aside_paths[q])
                if (tdi != usize::MAX) && (self.docs.docs[tdi].changed_at <= s.rev) {
                    tried.push(s.aside_paths[q].copy())
                }
            }
        }

        if !tried.is_empty() {
            var why: string = ""
            j.l_aside = self.live_side_states_(s.aside_out, &why)
        }

        // A text tried only because its syntax verdict was unsure, where
        // the copy found out nothing (no copy on this platform, a copy that
        // failed): kept as before, a whole check if it does not parse.
        if (!bg) && (d.get_str(d.root, RP_ASIDE) != ASIDE_OK) {
            for var q: usize = 0; q < s.aside_paths.size(); ++q {
                var udi = self.docs.index_of_path(s.aside_paths[q])
                if (udi != usize::MAX)
                    && (self.docs.docs[udi].changed_at <= s.rev)
                    && self.docs.docs[udi].syn.parsed {
                    self.keep_next_(udi)
                }
            }
        }

        self.entries[ei].live_pending = pending as usize
        // A slice that re-checked an open buffer changed its rows with no
        // edit of its own: the editor is asked to draw it again, though
        // the revision is one a refresh already went out for.
        if bg && d.get_bool(d.root, RP_TOUCHED) {
            self.entries[ei].owe_refresh = true
            self.refreshed_rev           = 0
        }

        var was_dirty = self.entries[ei].dirty
        self.finish_index(&j, 0)
        self.live_side_(ei, const &tried, s.aside_out, s.began_ns)
        if self.entries[ei].dirty {
            was_dirty = true
        }

        // A text the copy checked whole and this request KEPT: the index is
        // now of it, and the copy's diagnostics give way to it.
        if !bg {
            for var q: usize = 0; q < s.text_paths.size(); ++q {
                var kdi = self.docs.index_of_path(s.text_paths[q])
                if (kdi != usize::MAX)
                    && self.docs.docs[kdi].side_has
                    && (self.docs.docs[kdi].probe_ok_at != 0)
                    && (self.docs.docs[kdi].probe_ok_at == self.docs.docs[kdi].changed_at)
                    && (self.docs.docs[kdi].changed_at <= s.rev)
                    && (!self.docs.docs[kdi].held_back()) {
                    self.docs.docs[kdi].side_has = false
                    self.publish_doc(ei, kdi)
                }
            }
        }

        self.garbage.push(out.copy())
        // A change made since is still to be sent: a slice's result is of
        // the text before it.
        if was_dirty {
            self.entries[ei].dirty = true
        }

        if !ptoken.is_empty() {
            self.progress(ptoken, "end", "", -1)
        }

        // A newer request is still to be answered (one that is only
        // draining has been: its first tier is what was asked for).
        for var q: usize = 0; q < self.lives[k].sent.size(); ++q {
            if !self.lives[k].sent[q].draining {
                self.entries[ei].running = true
            }
        }

        // Recycled between requests once it has grown: a re-check keeps
        // the trees it replaced (Tuning.k).
        var rss = self.live_rss_(k)
        // The first check's size and no later one: a whole check inside the
        // worker is growth, not a new baseline.
        if self.lives[k].base_rss < 0 {
            self.lives[k].base_rss = rss
        }

        self.lives[k].rss     = rss
        self.lives[k].last_ms = now_ms()
        var rmb = d.get_int(d.root, RP_RETIRED_MB)
        var rfi = d.get_int(d.root, RP_RETIRED_FILES)
        self.trace(
            f"live done entry={self.lives[k].entry} id={id} mode={j.l_mode} rechecked={j.l_rechecked} pending={pending} rss={rss} MB retired={rfi} trees {rmb} MB",
        )

        if !self.lives[k].sent.is_empty() {
            return
        }

        // What a drain over much of the graph leaves is what the worker
        // will hold after every such drain: the first few set the plateau.
        var drained = self.lives[k].drained
        self.lives[k].drained = 0
        if (self.lives[k].drains < LIVE_WIDE_DRAINS)
            && (drained > 0)
            && ((drained * 100) >= (d.get_int(d.root, RP_FILES) * LIVE_WIDE_DRAIN_PCT)) {
            self.lives[k].drains += 1
            if rss > self.lives[k].plateau {
                self.lives[k].plateau = rss
            }
        }

        if (rss > 0)
            && (rss > (((self.lives[k].base_rss * LIVE_RSS_FACTOR_PCT) / 100) + LIVE_RSS_SLACK_MB)) {
            self.live_recycle_(k, ei)
        }
    }

    /// The resident MB past which child `k` is restarted while the editor is
    /// quiet: it has grown past what its wide drains left. Meaningful once
    /// LIVE_WIDE_DRAINS of them were seen.
    fn live_idle_limit_(const self, k: usize) -> i64 {
        var margin = (self.lives[k].base_rss * LIVE_RSS_IDLE_GROWTH_PCT) / 100
        return self.lives[k].plateau + margin + LIVE_RSS_SLACK_MB
    }

    /// Child `k`'s resident size in MB, -1 where unknown.
    /// KALS_DEBUG_LIVE_RSS_MB (`a,b,...`, a test knob) scripts it: the nth
    /// answer that leaves nothing in flight reads the nth number, and every
    /// one past the end the last.
    fn live_rss_(self, k: usize) -> i64 {
        var unsafe *env = getenv(r"KALS_DEBUG_LIVE_RSS_MB")
        if env == &null {
            return unsafe kals_child_rss_mb(self.lives[k].pid)
        }

        if !self.lives[k].sent.is_empty() {
            return self.lives[k].rss
        }

        var spec = string(unsafe ((env as unsafe *const u8) as *const u8))
        var at          = self.lives[k].scripted
        var seen: usize = 0
        var mb:   i64   = 0
        for var i: usize = 0; i < spec.size(); ++i {
            if spec.data()[i] != (',' as u8) {
                mb = (mb * 10) + ((spec.data()[i] - 48) as i64)
            } else if seen == at {
                break
            } else {
                seen += 1
                mb = 0
            }
        }

        self.lives[k].scripted += 1
        return mb
    }

    /// The states of an aside result, in order, comma-joined (`partial`,
    /// `unchecked`, ...): what `$/kals/analysed` says of it.
    fn live_side_states_(self, const out: string, why: *string) -> string {
        var text: string = ""
        var doc          = JsonDoc()
        var all:  string = ""
        if (!LinkFS::read(out, &text)) || (!doc.parse(text)) {
            return all
        }

        var st = doc.first(doc.get(doc.root, AS_STATES))
        while st != json_none() {
            if !all.is_empty() {
                all += ","
            }

            all += doc.get_str(st, AS_STATE)
            if why->is_empty() {
                *why = doc.get_str(st, AS_WHY)
            }

            st = doc.next(st)
        }

        return all
    }

    /// Buffer `di`'s text is to be kept, not tried, from the next request on:
    /// of every live worker that holds the file, since the others' answers to
    /// the change may still be out, and none of them asks for a request. Which
    /// files an entry holds is not known before its first run lands
    fn keep_next_(self, di: usize) {
        self.docs.docs[di].probe_ok_at = self.docs.docs[di].changed_at
        for var i: usize = 0; i < self.entries.size(); ++i {
            var k = self.live_of(i)
            // The record outlives a worker another entry took.
            if (k != usize::MAX)
                && self.lives[k].held
                && ((!self.entries[i].ran) || self.entries[i].holds(self.docs.docs[di].path)) {
                self.entries[i].dirty      = true
                self.entries[i].change_rev = self.rev
            }
        }
    }

    /// What the worker's copy found for the buffers `tried` (LiveWorker.k,
    /// live_aside_copy, in `out`) becomes their diagnostics, until they
    /// change again. The request that tried them began at `since`.
    fn live_side_(self, ei: usize, tried: *const [string], const out: string, since: u64) {
        if tried->is_empty() {
            return
        }

        var text: string = ""
        var doc          = JsonDoc()
        if (!LinkFS::read(out, &text)) || (!doc.parse(text)) || (!doc.get_bool(doc.root, SK_OK)) {
            return
        }

        for var q: usize = 0; q < tried->size(); ++q {
            var di = self.docs.index_of_path((*tried)[q])
            if di == usize::MAX {
                continue
            }

            var state: string = ""
            var why:   string = ""
            var st            = doc.first(doc.get(doc.root, AS_STATES))
            while st != json_none() {
                if doc.get_str(st, SK_PATH) == (*tried)[q] {
                    state = doc.get_str(st, AS_STATE)
                    why   = doc.get_str(st, AS_WHY)
                }

                st = doc.next(st)
            }

            var diags: string = ""
            var n:     usize  = 0
            var wrong: bool   = false // an error is among them
            var x             = doc.first(doc.get(doc.root, SK_DIAGNOSTICS))
            while x != json_none() {
                if doc.get_str(x, SK_PATH) == (*tried)[q] {
                    if n > 0 {
                        diags += ","
                    }

                    var d = doc.get(x, SK_DIAG)
                    diags += doc.dump(d)
                    wrong = wrong || (doc.get_int(d, K_SEVERITY) == SEVERITY_ERROR)
                    n += 1
                }

                x = doc.next(x)
            }

            // A text that parsed as far as the syntax pass could tell
            // (unsure) and that the copy checked whole, or about which it
            // found out nothing: it is to be KEPT, on the next request.
            // So is a sound one the copy refused for what takes a whole check
            // (an import added). Partial, or refused with an error of its own
            // (its syntax, a macro's arguments half typed), it is held back as
            // a text that does not parse is: the worker never sees it.
            var probe = self.docs.docs[di].syn.parsed && self.docs.docs[di].syn.unsure
            var sound = (state != AS_UNCHECKED) || ((!wrong) && (!refused_for_syntax_(why)))
            if probe && (state != AS_PARTIAL) && sound {
                self.keep_next_(di)
            }

            // Nothing was found out about it: the syntax pass's errors and
            // the last run's stand, as without a live worker.
            if (state != AS_CHECKED) && (state != AS_PARTIAL) && (state != AS_UNCHECKED) {
                continue
            }

            self.docs.docs[di].side_has   = true
            self.docs.docs[di].side_at    = self.docs.docs[di].changed_at
            self.docs.docs[di].side_state = state.copy()
            self.docs.docs[di].side_diags = diags.copy()
            self.docs.docs[di].side_n     = n
            self.trace(
                f"live aside landed: {state}, {n} diagnostics " + (*tried)[q],
            )

            self.publish_doc(ei, di)
        }

        // An import that names no file may be all that holds a text back, and
        // its error is in no snapshot.
        self.seek_imports_(ei, since)
        self.disk.stale = true
    }

    /// Restarts child `k` and has the new one check the graph at once, in
    /// the background: the entry goes on answering from the snapshot it
    /// has, which is of the same text, and the next edit usually finds the
    /// worker warm. (An edit that arrives before then waits for the rest
    /// of that check.)
    fn live_recycle_(self, k: usize, ei: usize) {
        self.trace(
            f"live worker recycled after {self.lives[k].steps} steps, {self.lives[k].rss} MB (first check {self.lives[k].base_rss} MB)",
        )

        self.live_stop_(k)
        self.lives[k].rss = -1
        var running = self.entries[ei].running
        var dirty   = self.entries[ei].dirty
        var slow    = self.entries[ei].slow
        // Not shown as progress: nothing the user asked for is waiting.
        self.entries[ei].slow = false
        var ran = self.entries[ei].ran
        // Nobody used the entry: it is no more recent than it was.
        var used = self.lives[k].used
        if self.live_send(ei) && (self.live_waiting_(k) > 0) {
            self.entries[ei].running = running
            self.entries[ei].dirty   = dirty
        }

        self.lives[k].used = used

        self.entries[ei].slow = slow
        self.entries[ei].ran  = ran
    }

    /// Whether child `k` has nothing in flight and nobody reads its graph: the
    /// file was checked on its own, and its buffer is closed or a project's
    /// entry holds it
    fn live_unread_(const self, k: usize) -> bool {
        if (self.lives[k].pid < 0) || (!self.lives[k].sent.is_empty()) {
            return false
        }

        for var i: usize = 0; i < self.entries.size(); ++i {
            if self.entries[i].entry == self.lives[k].entry {
                return self.entries[i].adhoc
                    && (self.docs.index_of_path(self.lives[k].entry) == usize::MAX)
            }
        }

        return true
    }

    /// Once a loop turn: answers, a request past its time, and an entry
    /// whose live check has outlasted a request's patience (slow, as a
    /// run's is: what is parked on it is answered from what there is).
    fn live_watch(self) {
        self.live_read()
        var now = now_ms()
        for var k: usize = 0; k < self.lives.size(); ++k {
            if self.live_unread_(k) {
                self.trace(
                    "live worker stopped, nobody reads it: entry=" + self.lives[k].entry,
                )

                self.live_stop_(k)
                self.lives[k].held = false
                continue
            }

            // Grown, and the editor quiet: restart it now, while nobody
            // waits for it (Tuning.k, LIVE_RSS_IDLE_GROWTH_PCT).
            if (self.lives[k].pid >= 0)
                && self.lives[k].sent.is_empty()
                && (self.lives[k].rss > 0)
                && (self.lives[k].drains >= LIVE_WIDE_DRAINS)
                && ((now - self.last_change_ms) > LIVE_IDLE_RECYCLE_MS)
                && ((now - self.lives[k].last_ms) > LIVE_IDLE_RECYCLE_MS)
                && (self.lives[k].rss > self.live_idle_limit_(k)) {
                for var i: usize = 0; i < self.entries.size(); ++i {
                    if (self.entries[i].entry == self.lives[k].entry)
                        && (!self.entries[i].dirty)
                        && (!self.entries[i].running)
                        && self.entries[i].ran {
                        self.live_recycle_(k, i)
                        break
                    }
                }

                continue
            }

            // A completion the worker has not got to: a process, now.
            if (self.lives[k].pid >= 0)
                && (!self.lives[k].asks.is_empty())
                && ((now - self.lives[k].asks[0].ms) > LIVE_ASK_TIMEOUT_MS) {
                var late            = self.lives[k].asks[0].copy()
                var rest: [LiveAsk]
                for var q: usize = 1; q < self.lives[k].asks.size(); ++q {
                    rest.push(self.lives[k].asks[q].copy())
                }

                self.lives[k].asks = rest.copy()
                self.live_ask_falls_back_(&late)
            }

            if (self.lives[k].pid < 0) || self.lives[k].sent.is_empty() {
                continue
            }

            // The count of checked files, as report_progress reads a run's.
            for var q: usize = 0; q < self.lives[k].sent.size(); ++q {
                if self.lives[k].sent[q].progress.is_empty() {
                    continue
                }

                var text: string = ""
                if !LinkFS::read(self.lives[k].sent[q].prog_file, &text) {
                    continue
                }

                var n: i64 = 0
                for var c: usize = 0; c < text.size(); ++c {
                    if (text.data()[c] >= 48) && (text.data()[c] <= 57) {
                        n = (n * 10) + ((text.data()[c] - 48) as i64)
                    }
                }

                if n == self.lives[k].sent[q].prog_n {
                    continue
                }

                self.lives[k].sent[q].prog_n = n
                self.progress(
                    self.lives[k].sent[q].progress,
                    "report",
                    f"{n} files",
                    -1,
                )
            }

            // One that is draining is answered, and its slices are not waited
            // for. A request behind it is: a slice can be a whole check
            var first: usize = 0
            while (first < self.lives[k].sent.size()) && self.lives[k].sent[first].draining {
                first += 1
            }

            if first == self.lives[k].sent.size() {
                continue
            }

            var waited = now - self.lives[k].sent[first].ms
            if waited > LIVE_TIMEOUT_MS {
                self.say(
                    MSG_WARNING,
                    "live index worker timed out: " + self.lives[k].entry + " is analysed by a process this time",
                )

                self.live_lost(k, "timed out")
                continue
            }

            if waited > SLOW_RUN_MS {
                for var i: usize = 0; i < self.entries.size(); ++i {
                    if (self.entries[i].entry == self.lives[k].entry) && (!self.entries[i].slow) {
                        self.entries[i].slow = true
                        self.retry_parked(false)
                    }
                }
            }
        }
    }
}
