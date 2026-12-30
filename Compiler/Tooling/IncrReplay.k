/// --- The Kairo Project ------------------------- Tooling/IncrReplay.k --- ///
///
/// --incr-replay=<script>: the driver's test mode for a live check
/// (Tooling/LiveCheck.k). The entry is type-checked once; then each
/// step of the script edits files on disk and the SAME process
/// brings the result up to date, printing the step's diagnostics.
///
///   The script, one command per line (`#` starts a comment):
///
///     step <name>                       a new step; the edits below are its
///     replace <file>:::<old>:::<new>    <old> occurs exactly once in <file>
///     write <file>:::<text>             create or overwrite
///     append <file>:::<text>            add at the end
///     remove <file>
///     prefer <file>                     with --incr-replay-two-tier: the
///                                       queue is re-checked towards this
///                                       file first, to the step's end
///     drain <n>                         with --incr-replay-two-tier: n of
///                                       the queued files are re-checked
///                                       before the step's next edit
///     aside <edit>                      with --incr-replay-two-tier and
///                                       --incr-replay-overlay: the edit
///                                       (a replace, write or append of an
///                                       existing .k file) is tried and
///                                       thrown away: re-checked in a copy
///                                       of the process (LiveCheck::aside,
///                                       with LiveCheck::past_syntax),
///                                       which prints `incr-replay:   aside
///                                       <file>: <mode> (<why>), <ms> ms`
///                                       and on stderr `== incr-replay
///                                       aside <n> <file>` with the file's
///                                       diagnostics; the session goes on
///                                       from the text before it
///
///   `\n` in <old>, <new> and <text> is a line break. Paths are relative to
///   the working directory. Step 0 is the first check, before any edit.
///
///   Per step, on stdout: `incr-replay: step <n> <name>: <mode> (<why>),
///   <files> files, <errors> errors, <ms> ms`; on stderr a line
///   `== incr-replay step <n> <name>` and then the diagnostics exactly as a
///   run of `kairo --type-check-only` on the files as they then stand prints
///   them. That equality is what Scripts/fuzz.py replay checks, with
///   --incr-replay-dump's interface dumps, against a fresh process per step.
///   The exit status is 1 only when the script cannot be applied.
///   With --time-passes the timing report so far follows each step and
///   each first tier on stderr, after `== incr-replay times <tag>`.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "stdio.h"
ffi "c" import "string.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "chrono"
ffi "c++" import "Native/Shims.hh"

import API::FS::*
import Sema::SemaContext::SemaContext
import Support::Ascii::{
    find,
    parse_decimal,
    trim,
    utf8_next,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::TimeReport::{
    time_enabled,
    time_print,
}
import Tooling::LiveCheck::LiveCheck
import Tooling::SemaObserver::SemaObserver
import std::c_char
import std::io

/// The command word of a script line, and in `arg` what follows the
/// space after it: `replace a:::b:::c` is `replace` and `a:::b:::c`. A line
/// with no space has no command ("").
fn replay_command(const line: string, @inout arg: string) -> string {
    var sp = find(line, " ", 0)
    if sp == usize::MAX {
        arg = ""
        return ""
    }

    arg = line[sp + 1..].copy()
    return line[0..sp].copy()
}

/// An edit command: its name, how many `:::` fields its argument has (0:
/// the argument is one path), and the argument's shape for a message.
struct ReplayEdit {
    pub var name:   string
    pub var fields: usize  = 0
    pub var usage:  string
}

/// The edit commands; `name` is "" when `cmd` is none of them.
fn replay_edit(const cmd: string) -> ReplayEdit {
    var e = ReplayEdit()
    if cmd == "replace" {
        e.fields = 3
        e.usage  = "<file>:::<old>:::<new>"
    } else if cmd == "write" || cmd == "append" {
        e.fields = 2
        e.usage  = "<file>:::<text>"
    } else if cmd != "remove" {
        return e
    }

    e.name = cmd.copy()
    return e
}

/// `\n` (two characters) becomes a line break.
fn replay_unescape(const s: string, const nl: string = "\n") -> string {
    var out       = ""
    var i:  usize = 0
    while i < s.size() {
        if s.data()[i] == (92 as u8) && i + 1 < s.size() && s.data()[i + 1] == ('n' as u8) {
            out += nl
            i += 2
            continue
        }

        var e = utf8_next(s, i)
        out += s[i..e]
        i = e
    }

    return out
}

/// The fields of `a:::b:::c`.
fn replay_fields(const s: string) -> [string] {
    var out:   [string]
    var start: usize    = 0
    while true {
        var at = find(s, ":::", start)
        if at == usize::MAX {
            break
        }

        out.push(s[start..at].copy())
        start = at + 3
    }

    out.push(s[start..].copy())
    return out
}

fn replay_now_ms() -> u64 {
    return (cxx::std::chrono::duration_cast<cxx::std::chrono::milliseconds>(
        cxx::std::chrono::steady_clock::now().time_since_epoch(),
    ).count() as u64)
}

/// --incr-replay-observe: the observer a tool installs
/// (LiveCheck::observer), printing the files each step calls it for, in
/// call order: `incr-replay:   checked <file>` and `lowered <file>`.
class ReplayObserver derives SemaObserver {
    pub fn ReplayObserver(self) = default

    priv fn say_(self, const what: string, sc: *SemaContext?) {
        if sc == &null || is_null_addr(sc->ctx) {
            return
        }

        var name = Path(sc->ctx->sm->get_filename(sc->ctx->fid)).filename()
        io::println(f"incr-replay:   {what} {name}")
    }

    /* OVERRIDE */
    pub fn on_checked(self, sc: *SemaContext) {
        self.say_("checked", sc)
    }

    /* OVERRIDE */
    pub fn on_lowered(self, sc: *SemaContext) {
        self.say_("lowered", sc)
    }

    /* OVERRIDE */
    pub fn on_freed(self) {
        io::eprintln("incr-replay:   trees freed")
    }
}

/// The buffers of an overlay session (--incr-replay-overlay): the text of
/// each file an edit has touched, which the disk does not have.
class ReplayBuffers {
    pub var on:    bool     = false
    pub var paths: [string]
    pub var texts: [string]

    pub fn ReplayBuffers(self) = default

    pub fn read(self, const path: string, @inout out: string) -> bool {
        for var i: usize = 0; i < self.paths.size(); ++i {
            if self.paths[i] == path {
                out = self.texts[i].copy()
                return true
            }
        }

        return LinkFS::read(path, &out)
    }

    /// The edit's result: to the disk, or with `on` to the buffer (the
    /// caller hands it to the live check).
    pub fn write(self, const path: string, const text: string) -> bool {
        // A header is read by clang, which has no buffer of ours.
        if (!self.on) || (!path.ends_with(".k")) || !LinkFS::exists(path) {
            return LinkFS::write(path, text)
        }

        for var i: usize = 0; i < self.paths.size(); ++i {
            if self.paths[i] == path {
                self.texts[i] = text.copy()
                return true
            }
        }

        self.paths.push(path.copy())
        self.texts.push(text.copy())
        return true
    }
}

/// One edit command; "" when applied, else why not. `touched` gets the file.
fn replay_apply(const line: string, touched: *[string], bufs: *ReplayBuffers) -> string {
    var arg = ""
    var e   = replay_edit(replay_command(line, &arg))
    if e.name.is_empty() {
        return "unknown command: " + line
    }

    if e.name == "remove" {
        LinkFS::remove(arg)
        touched->push(arg.copy())
        return ""
    }

    var f = replay_fields(arg)
    if f.size() != e.fields {
        return f"{e.name} wants {e.usage}"
    }

    if e.name == "replace" {
        var text = ""
        if !bufs->read(f[0], &text) {
            return "cannot read " + f[0]
        }

        // A file with CRLF breaks (a Windows checkout) takes the script's
        // line breaks as CRLF, in <old> and in <new>.
        var nl: string = "\n"
        if find(text, "\r\n", 0) != usize::MAX {
            nl = "\r\n"
        }

        // An empty <old> is in no file.
        var old_ = replay_unescape(f[1], nl)
        var at = if (old_.is_empty()) => (usize::MAX) else => find(text, old_, 0)
        if at == usize::MAX {
            return "the old text is not in " + f[0]
        }

        if find(text, old_, at + 1) != usize::MAX {
            return "the old text occurs more than once in " + f[0]
        }

        var next = text[0..at].copy() + replay_unescape(f[2], nl) + text[at + old_.size()..].copy()

        if !bufs->write(f[0], next) {
            return "cannot write " + f[0]
        }

        touched->push(f[0].copy())
        return ""
    }

    if e.name == "write" {
        if !bufs->write(f[0], replay_unescape(f[1])) {
            return "cannot write " + f[0]
        }

        touched->push(f[0].copy())
        return ""
    }

    // append
    var text = ""
    if !bufs->read(f[0], &text) {
        return "cannot read " + f[0]
    }

    if !bufs->write(f[0], text.copy() + replay_unescape(f[1])) {
        return "cannot write " + f[0]
    }

    touched->push(f[0].copy())
    return ""
}

/// --incr-replay-two-tier: the first tier of an edit of `file`, at once.
/// On stdout what it did; on stderr `== incr-replay fg <n> <file>` and the
/// diagnostics `file` owns now, which Scripts/fuzz.py replay
/// compares with that file's part of the step's fresh run.
fn replay_fg(live:       *LiveCheck,
             bufs:       *ReplayBuffers,
             const file: string,
             n:          usize,
             const what: string) {
    var full = Path(file).full_path()
    if bufs->on {
        for var bi: usize = 0; bi < bufs->paths.size(); ++bi {
            if bufs->paths[bi] == file {
                live->set_overlay(full, bufs->texts[bi])
            }
        }
    }

    var t0 = replay_now_ms()
    live->replace_file(full)
    var ms = replay_now_ms() - t0
    replay_times(f"{what} {n}")
    io::println(
        f"incr-replay:   {what} {file}: {live->mode} ({live->why}), {ms} ms",
    )

    if !live->detail.is_empty() {
        io::println(f"incr-replay:   detail: {live->detail}")
    }

    fflush(kairo::std_out())
    io::eprintln(f"== incr-replay {what} {n} {file}")
    var *fd? = live->file_diags()
    if fd != &null && live->ci() != &null {
        for var i: usize = 0; i < fd->diags.size(); ++i {
            // Its own, and what was reported for it before Sema (the
            // preprocessor's, the parser's: no file owns those).
            var owner: string = fd->owners[i].copy()
            var early = owner.is_empty()
                && fd->diags[i]->has_loc
                && unwrap!(live->ci())->sm()->get_filename(fd->diags[i]->loc) == full
            if owner == full || early {
                io::eprint(f"{unwrap!(live->ci())->incr_render(fd->diags[i])}")
            }
        }
    }

    fflush(kairo::std_err())
}

/// `aside <edit>`: the edit and its first tier in a copy of this process,
/// which ends; this one is as it was. "" when the copy ran, else why not.
fn replay_aside(live: *LiveCheck, bufs: *ReplayBuffers, const edit: string, n: usize) -> string {
    if (!live->two_tier) || !bufs->on {
        return "aside needs --incr-replay-two-tier and --incr-replay-overlay"
    }

    // A text is tried on a checked graph, as a tool does
    if live->whole_due() {
        live->drain(1, [])
    }

    var pid = kairo::aside_fork()
    if pid < 0 {
        return "aside: this platform has no copy of a process"
    }

    if pid == 0 {
        var touched: [string]
        var why               = replay_apply(edit, &touched, bufs)
        if !why.is_empty() {
            io::eprintln(f"error [U038E]: --incr-replay aside: {why}")
            kairo::aside_exit(3)
        }

        // Nothing of this copy is the session's: no dump of the step's,
        // and none left over from an earlier step's path.
        live->dump_interface = ""
        if live->ci() != &null {
            unwrap!(live->ci())->invocation()->frontend.dump_interface = ""
        }

        live->past_syntax = true
        live->aside       = true
        replay_fg(live, bufs, touched[touched.size() - 1], n, "aside")
        kairo::aside_exit(0)
    }

    var rc = kairo::aside_wait(pid, 600000)
    if rc != 0 {
        return f"aside: the copy ended with {rc}"
    }

    return ""
}

/// --time-passes: the regions so far, on stderr after `== incr-replay
/// times <tag>`, after each step and each first tier. The report is
/// cumulative; one step's (one tier's) cost per stage is the difference
/// from the report before it (where an edit's time goes).
fn replay_times(const tag: string) {
    if !time_enabled() {
        return
    }

    fflush(kairo::std_out())
    io::eprintln(f"== incr-replay times {tag}")
    time_print()
    fflush(kairo::std_err())
}

/// `kept` is false for a step of asides alone: nothing was checked for the
/// step, so live's mode and why are the previous step's and are not printed.
fn replay_report(live: *LiveCheck, n: usize, const name: string, t0: u64, kept: bool) {
    var ms = replay_now_ms() - t0
    replay_times(f"step {n}")
    var mode = if (kept) => (live->mode.copy()) else => ("aside")
    var why = if (kept) => (live->why.copy()) else => ("asides only, nothing kept")
    io::println(
        f"incr-replay: step {n} {name}: {mode} ({why}), {live->files} files, {live->errors} errors, {ms} ms",
    )

    if !live->detail.is_empty() {
        io::println(f"incr-replay:   detail: {live->detail}")
    }

    fflush(kairo::std_out())
    io::eprintln(f"== incr-replay step {n} {name}")
    live->flush()
}

/// ### Parameters
/// - `argv`: the driver's own command line; the two replay flags are
///   taken out and the rest is the compile command.
pub fn incr_replay_main(argc:         i32,
                        argv:         unsafe *(unsafe *c_char),
                        const script: string,
                        const dump:   string) -> i32 {
    var words:     [string]
    var in_place            = false
    var strict_cxx          = false
    var bufs                = ReplayBuffers()
    var observe             = false
    var two                 = false
    for var i: i32 = 1; i < argc; ++i {
        var w = string(
            unsafe ((argv[i] as unsafe *const u8) as *const u8),
            strlen(argv[i]),
        )

        if w == "--incr-replay-in-place" {
            in_place = true
        }

        // Edits of existing files reach the live check as overlays and the
        // disk keeps the old text: what a tool with unsaved buffers does.
        if w == "--incr-replay-overlay" {
            bufs.on = true
        }

        // The edited file first, the files that import it afterwards
        // (LiveCheck::two_tier): each edit command is re-checked as it is
        // read, `drain <n>` re-checks n queued files, and the step's
        // result is printed once the queue is empty.
        if w == "--incr-replay-two-tier" {
            two = true
        }

        if w == "--incr-replay-observe" {
            observe = true
        }

        if w == "--incr-replay-strict-cxx" {
            strict_cxx = true
        }

        if w.starts_with("--incr-replay") {
            continue
        }

        words.push(w)
    }

    var text = ""
    if !LinkFS::read(script, &text) {
        io::eprintln(
            f"error [U023E]: cannot read the --incr-replay script '{script}'",
        )

        return 1
    }

    if (!dump.is_empty()) && !LinkFS::make_dirs(dump) {
        io::eprintln(f"error [U023E]: cannot create '{dump}'")
        return 1
    }

    var live   = LiveCheck(words)
    var *watch = @create ReplayObserver()
    finally {
        @destroy watch
    }

    if observe {
        live.observer = unsafe (watch as unsafe *void)
    }

    live.in_place   = in_place
    live.two_tier   = two && in_place
    two             = live.two_tier
    live.strict_cxx = strict_cxx
    var n: usize = 0
    var t0       = replay_now_ms()
    if !dump.is_empty() {
        live.dump_interface = f"{dump}/step{n}.interface.json"
    }

    live.check()
    replay_report(&live, n, "initial", t0, true)

    // The script's lines, a step at a time: its edits, then one
    // replace_file per file they touched.
    var name              = ""
    var open_             = false
    var touched: [string]
    var at:      usize    = 0
    var pref:    [string]         ///< `prefer` lines of the open step
    var asides:  usize    = 0     ///< `aside` lines of the open step
    while at <= text.size() {
        var e = at
        while e < text.size() && text.data()[e] != ('\n' as u8) {
            e += 1
        }

        // A CRLF script (a Windows checkout) ends each line with `\r`.
        var le = e
        if le > at && text.data()[le - 1] == (13 as u8) {
            le -= 1
        }

        var line = text[at..le].copy()
        var last = e >= text.size()
        var arg  = ""
        var cmd  = replay_command(line, &arg)
        at = e + 1
        if cmd == "aside" {
            if !open_ {
                io::eprintln(
                    f"error [U038E]: --incr-replay: an edit before the first `step`: {line}",
                )

                return 1
            }

            var no = replay_aside(&live, &bufs, arg, n + 1)

            if !no.is_empty() {
                io::eprintln(
                    f"error [U038E]: --incr-replay step '{name}': {no}",
                )

                return 1
            }

            asides += 1
            line = ""
            cmd  = ""
        }

        var is_step = cmd == "step"
        if (is_step || last) && open_ {
            if last
                && (!line.is_empty())
                && (!is_step)
                && line.data()[0] != ('#' as u8)
                && cmd != "drain"
                && cmd != "prefer" {
                var why = replay_apply(line, &touched, &bufs)
                if !why.is_empty() {
                    io::eprintln(
                        f"error [U038E]: --incr-replay step '{name}': {why}",
                    )

                    return 1
                }

                if two {
                    replay_fg(
                        &live,
                        &bufs,
                        touched[touched.size() - 1],
                        n + 1,
                        "fg",
                    )
                }
            }

            n += 1
            t0 = replay_now_ms()
            if !dump.is_empty() {
                live.dump_interface = f"{dump}/step{n}.interface.json"
            }

            // A step that touched nothing still re-checks.
            var first = if (touched.is_empty()) => ("") else => Path(touched[0]).full_path()
            if two {
                // Each edit had its first tier when it was read; what is
                // still queued is re-checked now.
                // A step of asides alone changed nothing that is kept.
                if touched.is_empty() && asides == 0 {
                    live.replace_file(first)
                }

                while live.drain(1000000, pref) { }

                pref.clear()
            } else if bufs.on {
                // Every buffer the step changed, then one step per file:
                // a refresh re-reads only the files of its set.
                for var ti: usize = 0; ti < touched.size(); ++ti {
                    for var bi: usize = 0; bi < bufs.paths.size(); ++bi {
                        if bufs.paths[bi] == touched[ti] {
                            live.set_overlay(
                                Path(touched[ti]).full_path(),
                                bufs.texts[bi],
                            )
                        }
                    }
                }

                for var ti: usize = 0; ti < touched.size(); ++ti {
                    live.replace_file(Path(touched[ti]).full_path())
                }

                if touched.is_empty() {
                    live.replace_file(first)
                }
            } else {
                live.replace_file(first)
            }

            replay_report(
                &live,
                n,
                name,
                t0,
                !(two && touched.is_empty() && asides != 0),
            )

            touched.clear()
            asides = 0
            open_  = false
        }

        if is_step {
            name  = arg.copy()
            open_ = true
            // In two tiers an edit is re-checked as it is read, and one
            // that takes a full check writes the step's dump then.
            if two && !dump.is_empty() {
                live.dump_interface = f"{dump}/step{n + 1}.interface.json"
            }

            continue
        }

        if last || line.is_empty() || line.data()[0] == ('#' as u8) {
            continue
        }

        if !open_ {
            io::eprintln(
                f"error [U038E]: --incr-replay: an edit before the first `step`: {line}",
            )

            return 1
        }

        // `prefer <file>`: from here to the step's end the queue is
        // re-checked towards that file first (LiveCheck::drain's prefer: a
        // tool's open buffers), then in Sema's order.
        if cmd == "prefer" {
            pref.push(Path(arg).full_path())
            continue
        }

        // `drain <n>`: n queued files are re-checked before the step's next
        // edit (which then pre-empts the rest). Nothing, without two tiers.
        if cmd == "drain" {
            if two {
                var k = parse_decimal(trim(arg)) as usize
                live.drain(k, pref)
                io::println(
                    f"incr-replay:   drain {k}: {live.mode} ({live.why})",
                )

                fflush(kairo::std_out())
            }

            continue
        }

        var why = replay_apply(line, &touched, &bufs)
        if !why.is_empty() {
            io::eprintln(f"error [U038E]: --incr-replay step '{name}': {why}")
            return 1
        }

        if two {
            replay_fg(&live, &bufs, touched[touched.size() - 1], n + 1, "fg")
        }
    }

    return 0
}
