/// --- The Kairo Project -------------------------- Tooling/LiveCheck.k --- ///
///
/// One entry point, checked and kept: the API a process that stays
/// up calls when a file of the graph changes
/// (Compiler/Spec/IncrementalSema.md, phase 4).
///
///   check() type-checks the entry's graph. replace_file(path) says that
///   file's text changed (on disk, or through set_overlay) and brings the
///   result up to date. After either, the diagnostics are per file, as
///   objects (file_diags()), and flush() prints them as `kairo` would.
///
///   Without `in_place` every replace_file is a full check in a new
///   CompilerInstance (`mode` "full"). With it, an edit is re-checked in
///   place where that is sound: the edited file and every file that imports
///   it, however far (the refresh set), against the rest of the graph as it
///   stands (`mode` "refresh"). With `two_tier` as well, replace_file
///   re-checks the edited file at once and queues its importers, which
///   drain() re-checks a slice at a time. An edit that cannot be re-checked
///   in place is a full check, with the reason in `why`: at once, or at the
///   next drain() when the reason came after Sema had run over the files, so
///   that a caller shows those first (whole_due()). In a copy of the
///   process that is thrown away (`aside`) it is refused instead (`mode`
///   "refused", nothing is brought up to date). A full check, and a
///   refresh once nothing is queued, are meant to print what a fresh run
///   prints, and the oracle compares them with one: --incr-replay, and
///   Scripts/fuzz.py replay, which runs a clean check per step. While
///   files are queued the result mixes new and old (`two_tier`); a kept
///   C++ instance can make a refresh wrong (`strict_cxx`); and a
///   `past_syntax` check in an `aside` copy is not what a run prints.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

// signal.h declares its own C linkage. Imported as C++: an `ffi "c"` import
// wraps the header in extern "C" for the whole graph, which puts it in the
// object key of every TU that reaches it, so kairo and kals (which hold this
// module) would key those TUs apart from kcc and kfmt (which do not).
ffi "c++" import "signal.h"
ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "llvm/ADT/STLExtras.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/StringMap.h"

import API::FS::LinkFS
import AST::Context::ASTContext::ASTContext
import Config::Diagnostic::renders_through_basic
import Diagnostic::Diagnostic::Diagnostic
import Diagnostic::FileDiagnostics::FileDiagConsumer
import Diagnostic::Severity::DiagSeverity
import Driver::CompilerGraph
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerRecovery
import Driver::FrontendAction::FrontendAction
import Driver::InputSet::InputsRead
import Driver::TUStage::TUStage
import Native::GlobalRecycler::GlobalRecycler
import Native::ObjCache::{
    objcache_hash128,
    objcache_hash128_bytes,
}
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Resolution::SearchRoot::{
    pin_names_library,
    read_module_pin,
    read_module_pin_bytes,
}
import Sema::Incremental::StepCost::StepPhase
import Support::Ascii::copy_strings
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Tooling::ParseAPI::{
    _apply_stop_at,
    entry_module_path,
    release_all,
}
import Tooling::SemaObserver::SemaObserver
import std::io

/// Freed arena bytes from which a live check asks the allocator to give
/// its free pages back at once (kairo::heap_trim, a walk of the heap: a
/// few ms). Below it the pages are reused by the next edit anyway.
const LIVE_TRIM_BYTES: usize = 64 * 1024 * 1024

/// One overlay of a LiveCheck, by path. `cur` is the text the live
/// instance VIEWS (the source manager does not copy): one heap string per
/// slot, so its bytes never move and are freed only once the instance views
/// something else. `next` is the text set since, which the next step that
/// re-reads the file swaps in. `gone`: the overlay was cleared, the next
/// step reads the disk. `disk`: the current text is the LiveCheck's copy
/// of the disk's (a file that was a buffer cannot go back to a mapping
/// without a new fid).
struct LiveOverlay {
    pub var path: string
    pub var cur:  unsafe *string = &null
    pub var next: unsafe *string = &null
    pub var gone: bool           = false
    pub var disk: bool           = false
}

/// LiveCheck::_snapshot's record of a group of files before a re-check.
struct GroupSnapshot {
    pub var headers: [unsafe *void]
    pub var imports: [[u32]]
    pub var mods:    [ModulePath]
}

/// The reasons `_admit_bodies` and `_recheck` give for refusing a buffer for
/// its own syntax: a caller that must tell them from the other refusals
/// compares with these.
pub const WHY_SYNTAX_OUTSIDE_BODY: string = "a syntax error outside a function body"
pub const WHY_FILE_NOT_PARSED:     string = "a file did not parse"

/// The one reason of LiveCheck::_due after which a further edit is re-checked
/// in place: the instance is as after any other step
const WHY_EXTENDS_OUTSIDE: string = "the edit extends a record of a file outside its refresh set"

pub class LiveCheck {
    /// What the last check() / replace_file() / drain() did: "full" (every
    /// file checked, in a new CompilerInstance), "refresh" (re-checked in
    /// place) or "refused" (`aside`). `why` says why, or how much.
    pub var mode: string = ""
    pub var why:  string = ""
    /// The last step's counts.
    pub var errors:   u32   = 0
    pub var warnings: u32   = 0
    pub var files:    usize = 0
    /// Name the entry as the driver does (its module path under the -I
    /// roots), so a result equals `kairo`'s. kals checks a pathless entry
    /// and sets this false.
    pub var as_module: bool = true
    /// Re-check in place where it is sound: the edited file and every
    /// file that imports it, however far (the refresh set), against the
    /// rest of the graph as it stands. Off, every replace_file is a full
    /// check. `mode` is then "refresh" and `why` the set's size; an edit
    /// that cannot be re-checked in place is still "full", with the reason.
    pub var in_place: bool = false
    /// With `in_place`: replace_file re-checks the edited file alone (with
    /// the queued files it imports) and QUEUES the files that import it;
    /// drain() re-checks those, a slice at a time. `pending` is how many
    /// are queued. Until it is 0 the result is the edited files' new one and
    /// the queued files' old one; at 0 it is what a fresh run gives. While a
    /// full check waits (whole_due()) it is every file of the graph
    pub var two_tier: bool  = false
    pub var pending:  usize = 0
    /// The last refresh's registry retraction: instances dropped (they
    /// named a declaration of the set) and re-armed (made live by the set).
    pub var dropped_instances: usize = 0
    pub var rearmed_instances: usize = 0
    /// Refuse to re-check in place when a kept C++ template instance was
    /// filled on behalf of a file of the refresh set: the fill runs once,
    /// for that file, and is not run again. Sound, and on a graph that
    /// uses C++ containers nearly every edit is then a full check. Off,
    /// such edits are re-checked in place, which the oracle has shown
    /// WRONG once (Compiler/Spec/IncrementalSema.md, "Known wrong result"):
    /// a tool that cannot run the oracle sets this.
    pub var strict_cxx: bool = false
    /// Kept C++ template shells the last refresh found filled for the set.
    pub var fills_owned: usize = 0
    /// More about why the last step was a full check, when there is more
    /// (which instance moved): for a log, not part of `why`.
    pub var detail: string = ""
    /// When set, the next step writes --dump-interface there.
    pub var dump_interface: string = ""
    /// With `two_tier`: a file whose re-parse reports syntax errors is
    /// checked as --check-past-syntax-errors checks it, when every error is
    /// inside function bodies that can be dropped
    /// (CompilerInstance::admit_bodies_in_place): those functions are their
    /// signatures, the parser's diagnostics are the file's own, and the
    /// rest of it is checked. `dropped_bodies` says a step did that.
    /// Off, such a re-parse is a full check ("a diagnostic from before
    /// Sema"), as it has always been.
    ///
    /// FOR AN INSTANCE THAT IS THROWN AWAY (`aside`): the files that
    /// import the file are queued as for any edit and would be re-checked
    /// against signatures whose bodies were never checked, and the result
    /// is not one a run without the flag prints.
    pub var past_syntax:    bool = false
    pub var dropped_bodies: bool = false
    /// This object lives in a copy of the process that ends after one
    /// replace_file (kairo::aside_fork: a text that is tried and not
    /// kept). A re-check that cannot be done in place is then REFUSED
    /// (`mode` "refused", `why` the reason) where it would be a full
    /// check: the copy has nothing to bring up to date. The parser's
    /// diagnostics of the refused file are in file_diags(), without an owner.
    pub var aside: bool = false
    /// With `aside`, for a caller that reads the one file's rows and no
    /// diagnostics (a completion): the file is re-checked by ITSELF. What
    /// imports it is neither retracted nor queued, so of an import cycle
    /// only this file is checked again, against the others as they stand.
    /// Those still name the declarations of the file's replaced tree: a
    /// caller must not trust a row made from one
    /// (IndexWalker::complete_member_).
    pub var alone: bool = false

    priv var _words:  [string]
    priv var _ci:     *CompilerInstance? = null
    priv var _fd:     *FileDiagConsumer? = null
    priv var _action: *FrontendAction?   = null
    priv var _pre:    usize              = 0 ///< console diagnostics from before the check
    priv var _q:      [u32] ///< two_tier: files queued, in Sema's order
    priv var _edited: [u32] ///< two_tier: files edited since the queue was last empty
    /// two_tier: why a full check has to follow the files re-checked so far; ""
    /// when none has to. Only _full clears it: no result is final before
    priv var _due: string = ""
    /// How many diagnostics of _fd each file owns (_own).
    priv var _owned: llvm::StringMap<u32>
    /// The files of _q.
    priv var _in_q: llvm::DenseSet<u64>
    /// The files the last refresh re-checked, by name (empty after a full
    /// check: every file was).
    pub var rechecked: [string]
    /// A Tooling::SemaObserver for every file a step checks: all of them on
    /// a full check, the refresh set on a refresh. Installed in each new
    /// instance. A refresh that turns into a full check has called it for
    /// its set before the full check calls it for every file: a host reads
    /// `mode` before it uses what it collected.
    pub var observer: unsafe *void = &null

    /// Overlays, one slot per path (LiveOverlay).
    priv var _ov: [LiveOverlay]

    /// ### Parameters
    /// - `words`: the compile command without its program name: the entry
    ///   and its flags. --type-check-only is added.
    pub fn LiveCheck(self, const words: [string]) {
        self._words = copy_strings(words)
        self._words.push("--type-check-only")
    }

    @copy fn LiveCheck(self, const other: Self) = delete

    fn op finally (self) {
        self._drop()
        for var i: usize = 0; i < self._ov.size(); ++i {
            if self._ov[i].cur != &null {
                @destroy unsafe (self._ov[i].cur as *string)
            }

            if self._ov[i].next != &null {
                @destroy unsafe (self._ov[i].next as *string)
            }
        }
    }

    /// The first check of the entry's graph.
    pub fn check(self) -> bool {
        return self._full("the first check")
    }

    /// `path`'s text changed. false when the command line was refused or
    /// names no entry; the diagnostics say which.
    pub fn replace_file(self, const path: string) -> bool {
        var why = "re-checking in place is off"
        self.detail         = ""
        self.dropped_bodies = false
        self.rechecked.clear()
        if self.in_place {
            why = "no live check"
            if self._ci != &null && self._action != &null {
                unwrap!(self._action)->cost.start()
                if pin_names_library(path) && unwrap!(self._ci->imp())->reads_pin_of(path) {
                    // The import index named libraries by the old pin. An
                    // edit of any other pin is _pin_moved's to find.
                    why = "a library's pin changed"
                } else if !self._due.is_empty() && self._due != WHY_EXTENDS_OUTSIDE {
                    // An instance's first use moved, or a C++ stand-in has
                    // an old layout: no state to re-check a file in
                    why = self._due.copy()
                } else if self.two_tier {
                    why = self._tier_begin(path)
                    // What one refresh decides at its end is about the
                    // whole result once every importer is re-checked (an
                    // instance's first use, a stand-in's layout). A copy
                    // that is thrown away reports the edited file and never
                    // gets there, so it does not ask.
                    if why.is_empty() && !self.aside {
                        self._tier_end()
                    }

                    if why.is_empty() {
                        self._count_pending()
                    }
                } else {
                    why = self._refresh(path)
                }

                self._cost_line()
            }
        }

        if (!why.is_empty()) && self.aside {
            self.mode = "refused"
            self.why  = why.copy()
            self._count()
            return true
        }

        if !why.is_empty() {
            return self._full(why)
        }

        self.mode = "refresh"
        self._count()
        return true
    }

    /// KAIRO_LIVE_DEBUG: what the re-checks since cost.start() cost.
    priv fn _cost_line(self) {
        if unwrap!(self._action)->cost.on {
            io::eprintln(
                f"[live] {unwrap!(self._action)->cost.line(self.rechecked.size())}",
            )
        }
    }

    /// `past_syntax`: the diagnostics from index `n0` on are the re-parse's.
    /// "" when they are all syntax errors of files of `group` that can be
    /// checked without the bodies they are in; those bodies are dropped and
    /// the diagnostics given to their files. Otherwise why not.
    priv fn _admit_bodies(self, group: [const u32;], n0: usize) -> string {
        var broken: [u32]
        var owned:  u32   = 0
        if !unwrap!(self._ci)->admit_bodies_in_place(
            self._ci->global_scope(),
            group,
            &broken,
            &owned,
        ) {
            return WHY_SYNTAX_OUTSIDE_BODY.copy()
        }

        // Exact, as the driver's own admission is: a diagnostic from the
        // preprocessor, or one in a file that has no syntax error, belongs
        // to no body.
        var errors: u32 = 0
        for var i: usize = n0; i < unwrap!(self._fd)->diags.size(); ++i {
            var *d = unwrap!(self._fd)->diags[i]
            if !d->has_loc {
                return "a diagnostic from before Sema"
            }

            var at   = unwrap!(self._ci)->sm()->resolve(d->loc).fid as u32
            var mine = false
            for var f: u32 in broken {
                if f == at {
                    mine = true
                }
            }

            if !mine {
                return "a diagnostic from before Sema"
            }

            var sev = d->code.severity()
            if sev == DiagSeverity::Error || sev == DiagSeverity::Fatal {
                errors += 1
            }

            // The file's own from here: the next re-check of it forgets
            // them with the rest (_forget), and _plan does not read them as
            // a diagnostic nothing replaces.
            unwrap!(self._fd)->owners[i] = unwrap!(self._ci)->sm()->get_filename(at)
        }

        if errors != owned {
            return "a diagnostic from before Sema"
        }

        self.dropped_bodies = true
        return ""
    }

    /// The files of an import edge list, as fids, sorted. A module the text
    /// names by its full path counts as one it imports
    /// (ImportDecl::qualified_path): checked before that module, a file would
    /// be left with a tree that points into the one the module's own check
    /// replaces
    priv fn _imports_of(self, fid: u32) -> [u32] {
        var out:  [u32]
        var *ctx?       = unwrap!(self._ci)->global_scope()->get_context(fid)
        if ctx == &null || ctx->tu == &null {
            return out
        }

        for var i: usize = 0; i < unwrap!(ctx->tu)->import_edges.size(); ++i {
            var *e = unwrap!(ctx->tu)->import_edges.get(i)
            // The prelude edge is the driver's (injected when Sema
            // starts), not the text's.
            if is_null_addr(e) || unwrap!(self._ci)->is_foreign_fid(e->target_fid) {
                continue
            }

            var *d? = e->decl
            if d != &null && d->is_prelude && d->qualified_path.is_empty() {
                continue
            }

            out.push(e->target_fid)
        }

        out.sort()
        return out
    }

    /// The refresh set of an edit of `path` (into `set`, the file first,
    /// with the files' names in `names`) and every reason it cannot be
    /// re-checked in place that is known before anything is touched. ""
    /// when it can be tried.
    priv fn _plan(self,
                  const path: string,
                  out_fid:    *u32,
                  set:        *[u32],
                  names:      *[string]) -> string {
        if !renders_through_basic(unwrap!(self._ci)->invocation()->diag.error_format) {
            return "the pretty renderer coalesces across files"
        }

        if unwrap!(self._ci)->invocation()->pp.prelude_path.size() > 0
            || unwrap!(self._ci)->invocation()->pp.force_includes.size() > 0 {
            return "--prelude or --force-include"
        }

        var fid = unwrap!(self._ci)->sm()->find_fid(Path(path))
        *out_fid = fid
        if fid == u32::MAX {
            return "not a checked file of the graph"
        }

        var *ctx? = unwrap!(self._ci)->global_scope()->get_context(fid)
        if ctx == &null || ctx->tu == &null {
            return "not a checked file of the graph"
        }

        if unwrap!(self._ci)->is_foreign_fid(fid) {
            return "a C or C++ header"
        }

        if self._pin_moved(unwrap!(ctx), path) {
            return "the file's module path changed"
        }

        // The refresh set: the file and every file that imports it,
        // however far. Nothing outside it points into it. Over the graph's
        // edges turned round once: a core file's set is half the graph,
        // and asking each of its files who imports it walked every file
        // of the build per file.
        // `alone`: the file itself is the whole set.
        var rev:   [[u32]]
        var in_set         = llvm::DenseSet<u64>()
        var added: [u32]
        set->push(fid)
        in_set.insert(fid as u64)
        if !self.alone {
            rev = self._importer_table()
            added.push(fid)
            self._grow(&rev, fid, set, &in_set, &added)
        }

        // A file whose record a file of the set extends sees the
        // extension without importing it: it joins, with its importers.
        while !added.is_empty() {
            var extra: [u32]
            unwrap!(self._action)->refresh_extends(added, &extra)
            added.clear()
            for var x: u32 in extra {
                if in_set.contains(x as u64) {
                    continue
                }

                self._grow(&rev, x, set, &in_set, &added)
                in_set.insert(x as u64)
                set->push(x)
                added.push(x)
            }
        }

        var blocked = unwrap!(self._action)->refresh_blocker(*set)
        if !blocked.is_empty() {
            return blocked
        }

        for var f: u32 in *set {
            if unwrap!(self._ci)->global_scope()->is_builtin_fid(f) {
                return "a builtin file"
            }
        }

        // Its diagnostics are not read.
        if self.alone {
            names->push(unwrap!(self._ci)->sm()->get_filename(fid))
            return ""
        }

        // A diagnostic of one of the files that no Sema drain delivered
        // (the preprocessor's, the parser's) has no owner to replace it by.
        var is_name = llvm::StringMap<u32>()
        for var f: u32 in *set {
            names->push(unwrap!(self._ci)->sm()->get_filename(f))
            is_name.try_emplace(
                kairo::sref((*names)[names->size() - 1]),
                1 as u32,
            )
        }

        for var i: usize = 0; i < unwrap!(self._fd)->diags.size(); ++i {
            var *d = unwrap!(self._fd)->diags[i]
            if !d->has_loc {
                continue
            }

            var at     = unwrap!(self._ci)->sm()->get_filename(d->loc)
            var inside = is_name.find(kairo::sref(at)) != is_name.end()
            if unwrap!(self._fd)->owners[i].is_empty() {
                if inside {
                    return "a diagnostic from before Sema"
                }

                continue
            }

            // A diagnostic a file of the set owns that is located outside
            // the set came out of an instance it was first to name. The
            // instance stays checked, so a re-check would not report it
            // again.
            var owner: string = unwrap!(self._fd)->owners[i].copy()
            var mine = is_name.find(kairo::sref(owner)) != is_name.end()
            if mine && !inside {
                return "a diagnostic from inside an instance"
            }
        }

        return ""
    }

    /// For each file id, the files with an import edge into it (any edge,
    /// as CompilerInstance::importers_of reads them).
    priv fn _importer_table(self) -> [[u32]] {
        var rev: [[u32]]
        for var other: u32 in unwrap!(self._ci)->global_scope()->all_fids() {
            var *octx? = unwrap!(self._ci)->global_scope()->get_context(other)
            if octx == &null || octx->tu == &null {
                continue
            }

            for var i: usize = 0; i < unwrap!(octx->tu)->import_edges.size(); ++i {
                var *e = unwrap!(octx->tu)->import_edges.get(i)
                if is_null_addr(e) || e->target_fid == u32::MAX || e->target_fid == other {
                    continue
                }

                while rev.size() <= (e->target_fid as usize) {
                    rev.push([])
                }

                rev[e->target_fid as usize].push(other)
            }
        }

        return rev
    }

    /// Every file that imports `root`, however far, that `in_set` does
    /// not hold yet: appended to `set` and `added`, nearest first.
    priv fn _grow(self,
                  rev:    *[[u32]],
                  root:   u32,
                  set:    *[u32],
                  in_set: *llvm::DenseSet<u64>,
                  added:  *[u32]) {
        var frontier: [u32]
        frontier.push(root)
        while !frontier.is_empty() {
            var next: [u32]
            for var f: u32 in frontier {
                if (f as usize) >= rev->size() {
                    continue
                }

                for var imp: u32 in (*rev)[f as usize] {
                    if !in_set->insert(imp as u64).second {
                        continue
                    }

                    set->push(imp)
                    added->push(imp)
                    next.push(imp)
                }
            }

            frontier = next
        }
    }

    /// The diagnostics of the files `names` leave the per-file list and
    /// the engine (its duplicate filter, its counts, the poison scopes
    /// inside them): they go with the files' trees. Returns the size of
    /// the list afterwards.
    priv fn _forget(self, const names: [string]) -> usize {
        var is_name = llvm::StringMap<u32>()
        for var n in names {
            is_name.try_emplace(kairo::sref(n), 1 as u32)
        }

        // The files' diagnostics go with their trees. Most files have none,
        // and the list is then not read.
        var t                   = unwrap!(self._action)->cost.tick()
        var gone: [*Diagnostic]
        var mine: usize         = 0
        for var n in names {
            var it = self._owned.find(kairo::sref(n))
            if it != self._owned.end() {
                mine += it->second as usize
                self._owned.erase(kairo::sref(n))
            }
        }

        var at: usize = 0
        while gone.size() < mine {
            if is_name.find(kairo::sref(unwrap!(self._fd)->owners[at])) == is_name.end() {
                at += 1
                continue
            }

            gone.push(unwrap!(self._fd)->diags.remove(at))
            unwrap!(self._fd)->owners.remove(at)
        }

        // The engine forgets the files too: its duplicate filter, its
        // counts, and the poison scopes inside them.
        var scopes      = unwrap!(self._ci)->diag()->poison_scopes()
        var keep:  [u8]
        for var i: usize = 0; i < scopes.size(); ++i {
            var at     = unwrap!(self._ci)->sm()->get_filename(scopes[i].start)
            var inside = is_name.find(kairo::sref(at)) != is_name.end()
            keep.push(if (inside) => (0 as u8) else => (1 as u8))
        }

        var read = unwrap!(self._ci)->diag()->begin_recheck(
            &gone,
            &unwrap!(self._fd)->diags,
            &keep,
        )

        unwrap!(self._action)->cost.add(
            StepPhase::Forget,
            &t,
            at + mine + read + scopes.size(),
        )

        return unwrap!(self._fd)->diags.size()
    }

    /// Counts the per-file list's entries from `from` on under their
    /// owners: after every check that added some.
    priv fn _own(self, from: usize) {
        for var i: usize = from; i < unwrap!(self._fd)->owners.size(); ++i {
            self._owned[kairo::sref(unwrap!(self._fd)->owners[i])] += 1
        }
    }

    /// What a re-check of a group of files compares the re-read files with:
    /// per file of the group, in its order, the header set, the import
    /// edges (_imports_of) and the module path it is preprocessed under.
    /// "" when every file is a checked file of the graph.
    priv fn _snapshot(self, files: [const u32;], out: *GroupSnapshot) -> string {
        for var f: u32 in files {
            var *c? = unwrap!(self._ci)->global_scope()->get_context(f)
            if c == &null || c->tu == &null {
                return "not a checked file of the graph"
            }

            out->headers.push(unwrap!(self._action)->header_set_of(f))
            out->imports.push(self._imports_of(f))
            out->mods.push(c->module_base.copy())
        }

        return ""
    }

    /// Re-reads, preprocesses, indexes and parses `group` (named `names`,
    /// `edited` the file whose text changed, u32::MAX for none), whose
    /// diagnostics _forget has taken out (`n0` is the per-file list's size
    /// since), and runs Sema on it again through the action. "" when done;
    /// otherwise why this takes a full check, with the instance possibly
    /// left half-refreshed.
    ///
    /// `tiered`: a re-parse that reports diagnostics may still be checked
    /// with its broken bodies dropped (`past_syntax`, _admit_bodies). The
    /// files are re-read importers first: no live tree may point into a
    /// file being re-read.
    priv fn _recheck(self,
                     group:       [const u32;],
                     const names: [string],
                     before:      *const GroupSnapshot,
                     edited:      u32,
                     n0:          usize,
                     tiered:      bool) -> string {
        var t = unwrap!(self._action)->cost.tick()
        for var i: usize = group.size(); i > 0; --i {
            if !self._reread(group[i - 1], names[i - 1], group[i - 1] == edited) {
                return "a file could not be re-read"
            }
        }

        // A queued file's text is the one it had, so what the edit's own step
        // found for the imports holds for it.
        var anew = edited != u32::MAX
        for var i: usize = 0; i < group.size(); ++i {
            unwrap!(self._action)->cost.count(StepPhase::Imports, if (anew) => (1 as usize) else => (0 as usize))
            if !unwrap!(unwrap!(self._ci)->pp())->preprocess_one(group[i], before->mods[i], anew) {
                return "the preprocessor refused a file"
            }

            anew = false
        }

        // Every hoisted table before any full parse: a file's parser reads
        // those of the files it imports, in whatever order they come here.
        for var i: usize = 0; i < group.size(); ++i {
            unwrap!(self._ci)->index_one(group[i])
        }

        for var i: usize = 0; i < group.size(); ++i {
            if !unwrap!(self._ci)->parse_one(group[i]) {
                return WHY_FILE_NOT_PARSED.copy()
            }

            var *nctx? = unwrap!(self._ci)->global_scope()->get_context(group[i])
            if nctx == &null || nctx->tu == &null {
                return WHY_FILE_NOT_PARSED.copy()
            }

            nctx->diag_sink.drain_into(unwrap!(self._ci)->diag(), nctx->sm)
        }

        if unwrap!(self._fd)->diags.size() != n0 {
            if !(tiered && self.past_syntax) {
                return "a diagnostic from before Sema"
            }

            var no = self._admit_bodies(group, n0)
            if !no.is_empty() {
                return no
            }
        }

        // Another list of C or C++ headers is another header set, which
        // this instance never parsed.
        for var i: usize = 0; i < group.size(); ++i {
            if unwrap!(self._action)->header_set_of(group[i]) != before->headers[i] {
                return "a C or C++ import was added or removed"
            }

            var now = self._imports_of(group[i])
            if now.size() != before->imports[i].size()
                || unwrap!(self._ci)->unresolved_import_count(group[i]) > 0 {
                return "an import was added or removed"
            }

            for var k: usize = 0; k < now.size(); ++k {
                if now[k] != before->imports[i][k] {
                    return "an import was added or removed"
                }
            }

            if unwrap!(self._action)->lacks_alloc_module(group[i]) {
                return "the graph has no allocator for @create"
            }
        }

        unwrap!(self._action)->cost.add(StepPhase::Reread, &t, group.size())
        // With a later step to do the full check in, a reason that is about
        // the rest of the graph leaves the group's own result to be shown
        var later = self.two_tier && !self.aside
        var moved = unwrap!(self._action)->refresh(group)
        if !moved.is_empty() {
            self.detail = unwrap!(self._action)->refresh_detail.copy()
            if !later || !unwrap!(self._action)->refresh_checked {
                return moved
            }

            self._due = moved.copy()
        }

        // _plan read the extensions of the text the edit replaced. One it
        // adds is seen by the file of the record it extends, which was then
        // not retracted, nor were its importers. A copy reports the edited
        // file alone and does not ask.
        if moved.is_empty() && edited != u32::MAX && !self.aside {
            var one:   [u32]
            var homes: [u32]
            one.push(edited)
            unwrap!(self._action)->refresh_extends(one, &homes)
            for var h: u32 in homes {
                if (h in group) || self._in_q.contains(h as u64) {
                    continue
                }

                if !later {
                    return WHY_EXTENDS_OUTSIDE.copy()
                }

                self._due = WHY_EXTENDS_OUTSIDE.copy()
            }
        }

        self._own(n0)
        return ""
    }

    /// Re-checks `path`'s refresh set in place. "" when done (`why` then
    /// says how many files); otherwise the reason this edit takes a full
    /// check, with the instance possibly left half-refreshed: the caller
    /// replaces it.
    priv fn _refresh(self, const path: string) -> string {
        var fid:   u32      = u32::MAX
        var set:   [u32]
        var names: [string]
        var t               = unwrap!(self._action)->cost.tick()
        var no              = self._plan(path, &fid, &set, &names)
        unwrap!(self._action)->cost.add(StepPhase::Plan, &t, set.size())
        if !no.is_empty() {
            return no
        }

        var before = GroupSnapshot()
        no = self._snapshot(set, &before)
        if !no.is_empty() {
            return no
        }

        var n0 = self._forget(names)

        // Out of the instantiation registry, while the old trees can
        // still say which declarations are theirs.
        t = unwrap!(self._action)->cost.tick()
        var rs = unwrap!(self._action)->retract(set)
        unwrap!(self._action)->cost.add(StepPhase::Retract, &t, set.size())
        self.dropped_instances = rs.dropped
        self.rearmed_instances = rs.rearmed
        self.fills_owned       = rs.fills_owned
        if self.strict_cxx && rs.fills_owned > 0 {
            self.detail = f"{rs.fills_owned} such instances"
            return "a C++ template instance was first filled for an edited file"
        }

        if !self.dump_interface.is_empty() {
            unwrap!(self._ci)->invocation()->frontend.dump_interface = self.dump_interface.copy()
        }

        no = self._recheck(set, names, const &before, fid, n0, false)
        if !no.is_empty() {
            return no
        }

        self.why       = f"{set.size()} of {self.files} files"
        self.rechecked = names
        self._self_check()
        self._release_retired()
        return ""
    }

    /// KAIRO_LIVE_DEBUG: every file of the re-check is done, so nothing
    /// kept may name a replaced tree any more. Says so, or what does.
    priv fn _self_check(self) {
        if getenv(r"KAIRO_LIVE_DEBUG") == &null {
            return
        }

        var bad = unwrap!(self._action)->verify_retired()
        io::eprintln(
            f"[live] self-check: {bad} of the purged stores' entries name a replaced tree ({unwrap!(self._ci)->retired.size()} replaced trees held, {unwrap!(self._ci)->retired_bytes() / 1048576} MB)",
        )

        self._mem_report("re-check done")
    }

    /// every file of every retraction is re-checked and the result
    /// stands: the trees the re-checks replaced are freed, once
    /// their addresses are out of the build-wide stores.
    ///
    /// KAIRO_LIVE_KEEP_RETIRED keeps them (what a live check did
    /// before this was built: a way to rule the free out).
    /// KAIRO_LIVE_POISON overwrites and keeps them instead, and
    /// then searches the heap for a word that still points into
    /// one: the use-after-free check, which the oracle runs under
    /// (a stale read then reads 0xDD.., not a new tree's node).
    priv fn _release_retired(self) {
        if unwrap!(self._ci)->retired.is_empty() || getenv(r"KAIRO_LIVE_KEEP_RETIRED") != &null {
            return
        }

        var dbg    = getenv(r"KAIRO_LIVE_DEBUG") != &null
        var poison = getenv(r"KAIRO_LIVE_POISON") != &null
        var dead   = kairo::AddrRanges()
        var own    = kairo::AddrRanges()
        own.label(kairo::std::to_std_string("a replaced tree's own"))
        unwrap!(self._ci)->retired_ranges(&dead, unsafe &own, dbg || poison)
        var swept = unwrap!(self._action)->sweep_retired(&dead)
        var n     = unwrap!(self._ci)->retired.size()
        var bytes = unwrap!(self._ci)->release_retired(poison)
        self.freed_files += n
        self.freed_bytes += bytes
        self._say_freed()
        // A core file's set is a quarter of the process: back to the
        // system at once, not as later allocations happen to pass by (a
        // host reads the resident size; Analyzer/Tuning.k, LIVE_RSS_*).
        if bytes >= LIVE_TRIM_BYTES {
            kairo::heap_trim()
        }

        if dbg {
            io::eprintln(
                f"[live] {n} replaced trees freed ({bytes / 1048576} MB of arena blocks); swept {swept}",
            )

            self._mem_report("replaced trees freed")
        }

        if (!poison) || (!dbg) {
            return
        }

        // Who points where: the kept trees and the two stores with an
        // arena of their own are named, the rest is "the heap".
        var where_ = kairo::AddrRanges()
        for var f: u32 in unwrap!(self._ci)->global_scope()->all_fids() {
            var *c? = unwrap!(self._ci)->global_scope()->get_context(f)
            if c != &null {
                var nm = "the tree of " + unwrap!(self._ci)->sm()->get_filename(f)
                c->ranges_into(
                    &where_,
                    where_.label(kairo::std::to_std_string(nm)),
                )
            }
        }

        unwrap!(self._ci)->global_scope()->types()->ranges_into(
            &where_,
            where_.label(kairo::std::to_std_string("the canonical types")),
        )

        unwrap!(self._ci)->global_scope()->instances()->ranges_into(
            &where_,
            where_.label(
                kairo::std::to_std_string("the instantiation registry"),
            ),
        )

        where_.add(
            unsafe (self._ci as unsafe *const void),
            sizeof(CompilerInstance),
            where_.label(kairo::std::to_std_string("the CompilerInstance")),
        )

        where_.add(
            unsafe (unwrap!(self._action) as unsafe *const void),
            sizeof(FrontendAction),
            where_.label(kairo::std::to_std_string("the FrontendAction")),
        )

        where_.add(
            unsafe (unwrap!(self._fd) as unsafe *const void),
            sizeof(FileDiagConsumer),
            where_.label(kairo::std::to_std_string("the FileDiagConsumer")),
        )

        where_.add(
            unsafe (unwrap!(self._ci)->sm() as unsafe *const void),
            256,
            where_.label(kairo::std::to_std_string("the SourceManager")),
        )

        where_.add(
            unsafe (unwrap!(self._ci)->diag() as unsafe *const void),
            256,
            where_.label(kairo::std::to_std_string("the DiagEngine")),
        )

        where_.add(
            unsafe (unwrap!(self._ci->pp()) as unsafe *const void),
            256,
            where_.label(kairo::std::to_std_string("the Preprocessor")),
        )

        where_.add(
            unsafe (unwrap!(self._ci)->global_scope() as unsafe *const void),
            256,
            where_.label(kairo::std::to_std_string("the GlobalDisambigTable")),
        )

        where_.seal()
        var total: usize = 0
        var rep = kairo::std::from_std_string<string>(
            kairo::heap_scan_report(dead, own, where_, 60, &total),
        )

        self.dangling += total
        io::eprint(f"[live] heap scan: {rep}")

        // For a debugger: stop where the holders can still be read.
        if total > 0 && getenv(r"KAIRO_LIVE_SCAN_TRAP") != &null {
            fflush(kairo::std_err())
            raise(5) // SIGTRAP: a debugger stops here and goes on
        }
    }

    /// Tells the observer that trees it was shown are gone.
    priv fn _say_freed(self) {
        if self.observer != &null {
            unsafe {
                (self.observer as unsafe *SemaObserver)->on_freed()
            }
        }
    }

    /// What _release_retired has freed since the last full check, and (under
    /// KAIRO_LIVE_POISON) how many words of the heap still pointed into a
    /// freed tree.
    pub var freed_files: usize = 0
    pub var freed_bytes: usize = 0
    pub var dangling:    usize = 0

    priv var _census:  kairo::HeapCensus
    priv var _rss_kib: u64               = 0

    /// KAIRO_LIVE_DEBUG: where the process's memory is, and what moved
    /// since the last line.
    priv fn _mem_report(self, const what: string) {
        var now = kairo::HeapCensus()
        kairo::heap_census(&now)
        var rss       = kairo::resident_kib() as u64
        var rb: usize = 0
        var rn: usize = 0
        GlobalRecycler::instance()->stats(&rn, &rb)
        var d_use = ((now.in_use as i64) - (self._census.in_use as i64)) / 1024
        var d_rss = (rss as i64) - (self._rss_kib as i64)
        io::eprintln(
            f"[live] memory, {what}: resident {rss / 1024} MB ({d_rss} KB since), heap in use {now.in_use / 1048576} MB ({d_use} KB since) of {now.committed / 1048576} MB in pages, arena blocks recycled {rb / 1048576} MB; replaced trees: {if (self._ci != &null) => (self._ci->retired_profile()) else => "none"}",
        )

        var delta = kairo::std::from_std_string<string>(
            kairo::heap_census_delta(self._census, now, 14),
        )

        io::eprint(f"{delta}")
        self._census  = now
        self._rss_kib = rss
    }

    /// --- two tiers ---------------------------------------------------
    ///
    /// With `two_tier` an edit of F is two things. replace_file does the
    /// first: the whole refresh set leaves the build-wide stores (as one
    /// refresh does it), every file of it is queued (`_q`, kept in the
    /// order Sema runs files, an import cycle's members together:
    /// FrontendAction::group_order_of), and F is re-checked AT ONCE, with the queued
    /// files F imports before it. drain() does the second, a slice at a
    /// time: the rest of the queue, in order.
    ///
    /// THE RULE: a file is re-checked only when no file it imports,
    /// however far, is queued. Everything its Sema reads is then either
    /// kept (outside every refresh set) or already re-checked: a queued
    /// file still holds its old tree, which points at the replaced
    /// declarations of what it imports, and nothing reads it until its own
    /// turn. A queued file's diagnostics and rows stay as they were until
    /// then.

    /// The files `fid` imports, however far, that are queued; `fid`
    /// itself first.
    ///
    /// The walk ends at a file that is not queued, which imports no queued
    /// one, however far: a file is queued with every file that imports it
    /// (_plan), and leaves the queue with the queued files it imports
    /// (_tier_redo).
    priv fn _closure(self, fid: u32) -> [u32] {
        var out:  [u32]
        var seen        = llvm::DenseSet<u64>()
        var todo: [u32]
        var t           = unwrap!(self._action)->cost.tick()
        todo.push(fid)
        seen.insert(fid as u64)
        while !todo.is_empty() {
            var f = todo.remove(todo.size() - 1)
            out.push(f)
            for var i: u32 in self._imports_of(f) {
                if self._queued(i) && seen.insert(i as u64).second {
                    todo.push(i)
                }
            }
        }

        unwrap!(self._action)->cost.add(StepPhase::Closure, &t, out.size())
        return out
    }

    /// Whether `path` is in an import cycle: a file it imports imports it,
    /// however far.
    pub fn in_cycle(self, const path: string) -> bool {
        if self._ci == &null {
            return false
        }

        var fid = unwrap!(self._ci)->sm()->find_fid(Path(path))
        if fid == u32::MAX {
            return false
        }

        var rev          = self._importer_table()
        var in_set       = llvm::DenseSet<u64>()
        var set:   [u32]
        var added: [u32]
        self._grow(&rev, fid, &set, &in_set, &added)
        for var t: u32 in self._imports_of(fid) {
            if t != fid && in_set.contains(t as u64) {
                return true
            }
        }

        return false
    }

    priv fn _queued(self, fid: u32) -> bool {
        unwrap!(self._action)->cost.count(StepPhase::Queue, 1)
        return self._in_q.contains(fid as u64)
    }

    /// Re-checks `target` and the queued files it imports, in Sema's
    /// order, and takes them off the queue. `edited`: the file whose text
    /// changed (u32::MAX for a background slice).
    priv fn _tier_redo(self, target: u32, edited: u32) -> string {
        var group  = unwrap!(self._action)->order_of(self._closure(target))
        var before = GroupSnapshot()
        var no     = self._snapshot(group, &before)
        if !no.is_empty() {
            return no
        }

        var names: [string]
        for var f: u32 in group {
            names.push(unwrap!(self._ci)->sm()->get_filename(f))
        }

        // KAIRO_LIVE_DEBUG: a step of more than one file is an import
        // cycle (or an edited file with queued imports), which is what
        // cannot be pre-empted and what a first tier costs.
        if group.size() > 1 && getenv(r"KAIRO_LIVE_DEBUG") != &null {
            var all = ""
            for var n in names {
                all += " " + Path(n).filename()
            }

            io::eprintln(f"[live] one step of {group.size()} files:{all}")
        }

        // The parser watches function bodies for errors they keep to
        // themselves only under the flag (ASTParse::recover_bodies).
        if self.past_syntax {
            unwrap!(self._ci)->invocation()->frontend.check_past_syntax = true
        }

        var n0 = self._forget(names)
        no = self._recheck(group, names, const &before, edited, n0, true)
        if !no.is_empty() {
            return no
        }

        for var f: u32 in group {
            self._in_q.erase(f as u64)
        }

        var rest: [u32]
        for var q: u32 in self._q {
            if self._in_q.contains(q as u64) {
                rest.push(q)
            }
        }

        unwrap!(self._action)->cost.count(StepPhase::Queue, self._q.size())
        self._q = rest
        for var n in names {
            self.rechecked.push(n.copy())
        }

        if !self._q.is_empty() || self.whole_due() {
            return ""
        }

        // The last slice: an overlap can be reported in a file an earlier one
        // re-checked, whose diagnostics changed too then.
        var at = unwrap!(self._fd)->diags.size()
        unwrap!(self._action)->check_spec_overlaps()
        self._own(at)
        for *n in unwrap!(self._action)->overlap_files {
            if !(*n in self.rechecked) {
                self.rechecked.push(n->copy())
            }
        }

        return ""
    }

    /// The first tier of an edit of `path`.
    priv fn _tier_begin(self, const path: string) -> string {
        var fid:   u32      = u32::MAX
        var set:   [u32]
        var names: [string]
        var t               = unwrap!(self._action)->cost.tick()
        var no              = self._plan(path, &fid, &set, &names)
        if !no.is_empty() {
            return no
        }

        unwrap!(self._action)->cost.add(StepPhase::Plan, &t, set.size())
        unwrap!(self._action)->tiered = true
        unwrap!(self._action)->alone  = self.alone
        var rs = unwrap!(self._action)->retract(set)
        unwrap!(self._action)->cost.add(StepPhase::Retract, &t, set.size())
        self.dropped_instances = rs.dropped
        self.rearmed_instances = rs.rearmed
        self.fills_owned       = rs.fills_owned
        if self.strict_cxx && rs.fills_owned > 0 {
            self.detail = f"{rs.fills_owned} such instances"
            return "a C++ template instance was first filled for an edited file"
        }

        var in_set = llvm::DenseSet<u64>()
        for var x: u32 in set {
            in_set.insert(x as u64)
        }

        for var f: u32 in self._q {
            if in_set.insert(f as u64).second {
                set.push(f)
            }
        }

        self._q = unwrap!(self._action)->group_order_of(set)
        self._in_q.clear()
        for var q: u32 in self._q {
            self._in_q.insert(q as u64)
        }

        self._edited.push(fid)
        return self._tier_redo(fid, fid)
    }

    /// With the queue empty, and unless a full check waits already: what one
    /// refresh of the whole set decides at its end, into `_due`
    priv fn _tier_end(self) {
        if !self._q.is_empty() || self.whole_due() {
            return
        }

        if !self.dump_interface.is_empty() {
            unwrap!(self._ci)->invocation()->frontend.dump_interface = self.dump_interface.copy()
        }

        self._due = unwrap!(self._action)->tier_finish()
        self._edited.clear()
        if self.whole_due() {
            self.detail = unwrap!(self._action)->refresh_detail.copy()
        }

        self._self_check()
        if !self.whole_due() {
            self._release_retired()
        }
    }

    /// Whether the next drain() is a full check, which nothing interrupts
    pub fn whole_due(const self) -> bool {
        return !self._due.is_empty()
    }

    /// `pending` and `why` after a step in place
    priv fn _count_pending(self) {
        self.pending = if (self.whole_due()) => self.files else => self._q.size()
        self.why = f"{self.rechecked.size()} of {self.files} files, {self.pending} pending"
        if self.whole_due() {
            self.why += ", the whole check waits"
        }
    }

    /// the second tier: re-checks queued files until `max_files`
    /// more are done (a file's group is never split) or none is
    /// left. `prefer` names files to do first, with what they
    /// import (a tool's open buffers); the rest go in Sema's order.
    ///
    /// ### Returns
    /// true while files are still queued or a full check waits.
    /// `rechecked` is what this call re-checked, `pending` what is
    /// left; `mode` is "full" when this call checked everything
    /// (`why` says which reason)
    pub fn drain(self, max_files: usize, const prefer: [string]) -> bool {
        self.rechecked.clear()
        if self.whole_due() {
            self._full(self._due.copy())
            return false
        }

        self.detail = ""
        if self._ci == &null || self._action == &null || self._q.is_empty() {
            self.pending = 0
            return false
        }

        unwrap!(self._action)->cost.start()
        var why = ""
        while (!self._q.is_empty())
            && self.rechecked.size() < max_files
            && why.is_empty()
            && !self.whole_due() {
            // Towards a preferred file, one step at a time: the first
            // queued file, in Sema's order, of what it imports. That file
            // imports nothing queued, so the step is one file (or one
            // cycle) and the caller gets to look up between steps; the
            // preferred file itself, with everything it imports, would be
            // one step of the whole queue when it is the entry.
            var target = self._q[0]
            for var i: usize = 0; i < prefer.size(); ++i {
                var pf = unwrap!(self._ci)->sm()->find_fid(Path(prefer[i]))
                if pf != u32::MAX && self._queued(pf) {
                    // With the queued files that were first to use an
                    // instance it names: they keep their place before it
                    // (FrontendAction::prefer_first_users). When that
                    // cannot be arranged the queue's own order stands.
                    // KAIRO_LIVE_PREFER_UNORDERED: without that, as the
                    // control of the proof (the same scripts then take a
                    // full check where a first use moved).
                    var tp      = unwrap!(self._action)->cost.tick()
                    var want    = self._closure(pf)
                    var in_want = llvm::DenseSet<u64>()
                    for var w: u32 in want {
                        in_want.insert(w as u64)
                    }

                    var ok = true
                    while ok && getenv(r"KAIRO_LIVE_PREFER_UNORDERED") == &null {
                        var first: [u32]
                        ok = unwrap!(self._action)->prefer_first_users(
                            want.copy(),
                            self._q.copy(),
                            self._edited.copy(),
                            &first,
                        )

                        if first.is_empty() {
                            break
                        }

                        for var x: u32 in first {
                            for var c: u32 in self._closure(x) {
                                if in_want.insert(c as u64).second {
                                    want.push(c)
                                }
                            }
                        }
                    }

                    unwrap!(self._action)->cost.add(StepPhase::Prefer, &tp, want.size())
                    if getenv(r"KAIRO_LIVE_DEBUG") != &null {
                        var how = if (ok) => (f"{want.size()} queued files are its")
                                  else => "an instance it names has no first user yet, the queue's order stands"
                        io::eprintln(
                            f"[live] prefer {Path(prefer[i]).filename()}: {how}; next in order is {Path(unwrap!(self._ci)->sm()->get_filename(self._q[0])).filename()}",
                        )
                    }

                    if !ok {
                        break
                    }

                    for var q: u32 in self._q {
                        if in_want.contains(q as u64) {
                            target = q
                            break
                        }
                    }

                    break
                }
            }

            why = self._tier_redo(target, u32::MAX)
        }

        if why.is_empty() {
            self._tier_end()
        }

        self._cost_line()
        if !why.is_empty() {
            self._full(why)
            return false
        }

        self.mode = "refresh"
        self._count_pending()
        self._count()
        return self.pending > 0
    }

    /// Whether the text `path` is re-checked from (_reread) pins another
    /// module path than `ctx`'s tree: the file is then another module, which
    /// other files import.
    priv fn _pin_moved(self, ctx: *ASTContext, const path: string) -> bool {
        var k             = self._slot(path)
        var now: [string]
        if k != usize::MAX && self._ov[k].next != &null {
            var unsafe *text = self._ov[k].next
            now = read_module_pin_bytes(
                unsafe (text->data() as unsafe *const u8),
                text->size(),
            )
        } else if k == usize::MAX || self._ov[k].gone || self._ov[k].disk {
            now = read_module_pin(path.copy())
        } else {
            return false
        }

        var *was = &unwrap!(ctx->tu)->pin_segments
        if was->size() != now.size() {
            return true
        }

        for var i: usize = 0; i < now.size(); ++i {
            if ctx->get_spelling(*was->get(i)) != now[i] {
                return true
            }
        }

        return false
    }

    priv fn _slot(self, const path: string) -> usize {
        for var i: usize = 0; i < self._ov.size(); ++i {
            if self._ov[i].path == path {
                return i
            }
        }

        return usize::MAX
    }

    /// Detaches `fid` and gives it the text it is re-checked from: the
    /// overlay set since the last step, the disk when the overlay was
    /// cleared (or the file never had one), and for a buffer nothing
    /// changed (an importer of the edited file) the bytes it has.
    priv fn _reread(self, fid: u32, const name: string, edited: bool) -> bool {
        var k                        = self._slot(name)
        var next:     unsafe *string = &null
        var from_disk                = false
        if k != usize::MAX && self._ov[k].next != &null {
            next = self._ov[k].next
        } else if k != usize::MAX && self._ov[k].cur != &null {
            // A buffer, or this object's copy of the disk.
            if self._ov[k].gone || (edited && self._ov[k].disk) {
                var text = ""
                if !LinkFS::read(name, &text) {
                    unwrap!(self._ci)->detach_for_refresh(fid, &null, 0, false, false)
                    return false
                }

                next      = unsafe (@create string(text.copy()) as unsafe *string)
                from_disk = true
            } else {
                return unwrap!(self._ci)->detach_for_refresh(fid, &null, 0, false, false)
            }
        } else {
            // The disk's own mapping.
            return unwrap!(self._ci)->detach_for_refresh(fid, &null, 0, true, false)
        }

        var unsafe *bytes = unsafe ((next->data() as unsafe *const u8) as kairo::std::ConstPtr<u8>)
        var ok = unwrap!(self._ci)->detach_for_refresh(
            fid,
            bytes,
            next->size(),
            false,
            true,
        )

        if !ok {
            if from_disk {
                if next != &null {
                    @destroy unsafe (next as *string)
                }
            }

            return false
        }

        // Only now: the instance viewed the old text until the swap.
        if self._ov[k].cur != &null {
            @destroy unsafe (self._ov[k].cur as *string)
        }

        self._ov[k].cur  = next
        self._ov[k].next = &null
        self._ov[k].gone = false
        self._ov[k].disk = from_disk
        return true
    }

    /// The counts of the result as it stands, from the per-file list.
    priv fn _count(self) {
        self.errors   = 0
        self.warnings = 0
        for var i: usize = 0; i < unwrap!(self._fd)->diags.size(); ++i {
            var sev = unwrap!(self._fd)->diags[i]->code.severity()
            if sev == DiagSeverity::Error || sev == DiagSeverity::Fatal {
                self.errors += 1
            } else if sev == DiagSeverity::Warning {
                self.warnings += 1
            }
        }
    }

    /// The bytes to read wherever `path` would be read, from the next
    /// check() or replace_file() that re-reads it on: a refresh whose set
    /// holds the file, or any full check. Copied.
    pub fn set_overlay(self, const path: string, const text: string) {
        var k = self._slot(path)
        if k == usize::MAX {
            var slot = LiveOverlay()
            slot.path = path.copy()
            self._ov.push(slot)
            k = self._ov.size() - 1
        }

        if self._ov[k].next != &null {
            @destroy unsafe (self._ov[k].next as *string)
        }

        self._ov[k].next = unsafe (@create string(text.copy()) as unsafe *string)
        self._ov[k].gone = false
    }

    /// `path` is read from the disk again, from the next step that
    /// re-reads it on.
    pub fn clear_overlay(self, const path: string) {
        var k = self._slot(path)
        if k == usize::MAX {
            return
        }

        if self._ov[k].next != &null {
            @destroy unsafe (self._ov[k].next as *string)
            self._ov[k].next = &null
        }

        self._ov[k].gone = true
    }

    /// Has `path` an overlay set and not yet read, or one cleared and not
    /// yet dropped?
    pub fn overlay_pending(self, const path: string) -> bool {
        var k = self._slot(path)
        return k != usize::MAX && (self._ov[k].next != &null || self._ov[k].gone)
    }

    /// Did this instance read `path` with other bytes than `text`? False for
    /// a file it has not read.
    pub fn read_otherwise(self, const path: string, const text: string) -> bool {
        if self._ci == &null {
            return false
        }

        var *sm  = unwrap!(self._ci)->sm()
        var buf? = sm->get_buffer(sm->find_fid(Path(path)))
        if buf == null || !buf.is_valid() {
            return false
        }

        return objcache_hash128_bytes(buf.data(), buf.size()) != objcache_hash128(
            kairo::sref(text),
        )
    }

    /// Every file the checks of this instance read, for an InputSet: a
    /// buffer's hash is of the buffer. Empty before the first check.
    ///
    /// Headers, pins and directories are named, not hashed, and recording
    /// them hashes what the disk holds then. So a caller records once after a
    /// full check and brings that record up to a re-check in place with
    /// InputSet::update.
    pub fn inputs(self) -> InputsRead {
        if self._ci == &null {
            return InputsRead()
        }

        return unwrap!(self._ci)->inputs_read()
    }

    /// Every file of the checked graph, by name, the entry first (as
    /// Tooling::ParsedUnit::fids names them).
    pub fn graph_files(self) -> [string] {
        var out: [string]
        if self._ci == &null || self._action == &null {
            return out
        }

        for var f: u32 in self._action->fids() {
            out.push(self._ci->sm()->get_filename(f))
        }

        // A module.k read for a library's name and a file passed over for its
        // pin are inputs of the result too, though not files of the graph.
        for var f in unwrap!(self._ci->imp())->pin_files() {
            var held = false
            for var g in out {
                held = held || g == f
            }

            if !held {
                out.push(f.copy())
            }
        }

        return out
    }

    /// What the re-checks have replaced and still hold: the old trees of
    /// the files re-checked since the queue was last empty (their AST
    /// arenas' bytes, and how many trees). They are freed when the queue
    /// empties (_release_retired); until then a queued file's old tree may
    /// point into one.
    pub fn retired_bytes(self) -> usize {
        if self._ci == &null {
            return 0
        }

        return self._ci->retired_bytes()
    }

    pub fn retired_files(self) -> usize {
        if self._ci == &null {
            return 0
        }

        return self._ci->retired.size()
    }

    /// The live instance; null before check() and after a refused command.
    pub fn ci(self) -> *CompilerInstance? {
        return self._ci
    }

    /// Every diagnostic of the current result with its owning file. The
    /// objects die with the next check() / replace_file().
    pub fn file_diags(self) -> *FileDiagConsumer? {
        return self._fd
    }

    /// Prints the current result's diagnostics as `kairo` does at its end.
    pub fn flush(self) {
        if self._ci == &null {
            return
        }

        if self.mode == "full" {
            self._ci->flush_errors()
            return
        }

        // After a refresh the console consumer still holds the replaced
        // files' old diagnostics: the per-file list is the result, printed
        // as a run delivers it: what the instance reported while it was
        // set up, the driver's own, then each file's in the order the files
        // were first drained.
        io::eprint(f"{self._ci->incr_diag_text(0, self._pre)}")
        for var i: usize = 0; i < unwrap!(self._fd)->diags.size(); ++i {
            if unwrap!(self._fd)->owners[i].is_empty() {
                io::eprint(
                    f"{self._ci->incr_render(unwrap!(self._fd)->diags[i])}",
                )
            }
        }

        for var k: usize = 0; k < unwrap!(self._fd)->order.size(); ++k {
            for var i: usize = 0; i < unwrap!(self._fd)->diags.size(); ++i {
                if unwrap!(self._fd)->owners[i] == unwrap!(self._fd)->order[k] {
                    io::eprint(
                        f"{self._ci->incr_render(unwrap!(self._fd)->diags[i])}",
                    )
                }
            }
        }

        fflush(kairo::std_err())
    }

    priv fn _drop(self) {
        if self._ci == &null {
            return
        }

        if self._fd != &null {
            self._ci->diag()->remove_consumer(self._fd)
        }

        if self._action != &null {
            @destroy self._action
            self._action = &null
        }

        // A check that stops at Sema never reaches the driver's header
        // release (FrontendAction::run does it before codegen), and the
        // instance's end does not free the sets' clang ASTs.
        if self._ci->headers() != &null {
            unwrap!(self._ci->headers())->release_all()
        }

        // Every tree, token run and buffer the check made: nothing else
        // reclaims them before the instance dies, and its end leaves some.
        // `ending`: freed outright, no retraction per file.
        self._ci->ending = true
        release_all(self._ci, TUStage::Lexing)
        // The trees re-checks replaced and kept (a re-check that turned
        // into this full check): nothing of the instance outlives it.
        self._ci->release_retired(false)
        self._ci->diag()->clear_retained()
        if self._ci != &null {
            @destroy self._ci
        }

        self._ci = &null
        if self._fd != &null {
            @destroy self._fd
            self._fd = &null
        }
    }

    priv fn _full(self, const why: string) -> bool {
        var dbg = getenv(r"KAIRO_LIVE_DEBUG") != &null
        if getenv(r"KAIRO_LIVE_POISON") != &null {
            // Before the first arena: see GlobalRecycler::scrub.
            GlobalRecycler::scrub.store(true)
        }

        // Where a destroyed instance's memory is: handed back to the
        // arena recycler (and taken again by the next check), still in use
        // in the C heap, or neither (Compiler/Spec/IncrementalSema.md,
        // "What a destroyed instance keeps").
        if dbg {
            var rb: usize = 0
            var rn: usize = 0
            GlobalRecycler::instance()->stats(&rn, &rb)
            io::eprintln(
                f"[live] before the old instance goes: resident {kairo::resident_kib() / 1024} MB, heap in use {kairo::heap_in_use_kib() / 1024} MB, arena blocks recycled {rb / 1048576} MB",
            )
        }

        // Said here and not by _drop, which the end of this object runs too:
        // its observer may be gone by then.
        if self._ci != &null {
            self._drop()
            self._say_freed()
        }

        if dbg {
            var rb: usize = 0
            var rn: usize = 0
            GlobalRecycler::instance()->stats(&rn, &rb)
            io::eprintln(
                f"[live] after it went: resident {kairo::resident_kib() / 1024} MB, heap in use {kairo::heap_in_use_kib() / 1024} MB, arena blocks recycled {rb / 1048576} MB",
            )

            self._ci = &null
            self._mem_report("the old instance destroyed")
        }

        self._q.clear()
        self._in_q.clear()
        self._edited.clear()
        self._due     = ""
        self.pending  = 0
        self.mode     = "full"
        self.why      = why.copy()
        self.errors   = 0
        self.warnings = 0
        self.files    = 0
        var words = copy_strings(self._words)
        self._ci = @create CompilerInstance(words.copy())
        if !self._ci->args_ok() {
            return false
        }

        // The source manager keeps a VIEW of an overlay's bytes: they are
        // this object's, one heap string each, and are not touched while
        // the instance views them. The old instance is gone, so every
        // staged text is the current one from here. Staged before the
        // instance is initialized: the import index reads a module.k's pin
        // from the buffer staged for it.
        for var i: usize = 0; i < self._ov.size(); ++i {
            if self._ov[i].next != &null || self._ov[i].gone || self._ov[i].disk {
                if self._ov[i].cur != &null {
                    @destroy unsafe (self._ov[i].cur as *string)
                }

                self._ov[i].cur  = self._ov[i].next
                self._ov[i].next = &null
                self._ov[i].gone = false
                self._ov[i].disk = false
            }

            if self._ov[i].cur == &null {
                continue
            }

            var unsafe *bytes = unsafe ((self._ov[i].cur->data() as unsafe *const u8) as kairo::std::ConstPtr<u8>)
            unwrap!(self._ci)->sm()->stage_overlay(
                Path(self._ov[i].path),
                bytes,
                self._ov[i].cur->size(),
            )
        }

        unwrap!(self._ci)->initialize(Path::cwd())
        var inputs = copy_strings(unwrap!(self._ci)->invocation()->input_files)
        if inputs.is_empty() {
            return false
        }

        // What the instance reported while it was set up (a note about the
        // toolchain) is before the per-file list and is printed before it.
        self._pre = unwrap!(self._ci)->incr_diag_count()
        self._fd = @create FileDiagConsumer()
        unwrap!(self._ci)->diag()->add_consumer(self._fd)
        unwrap!(self._ci)->invocation()->frontend.file_diags = unsafe (self._fd as unsafe *void)
        if !self.dump_interface.is_empty() {
            unwrap!(self._ci)->invocation()->frontend.dump_interface = self.dump_interface.copy()
        }

        unwrap!(self._ci)->invocation()->frontend.sema_observer = self.observer

        // parse_file's steps, with the action kept: a refresh runs Sema
        // again through it.
        unwrap!(self._ci)->invocation()->frontend.live_check = true
        // The interface facts of every file: a refresh compares a re-read
        // record's layout with the one it had (FrontendAction::refresh).
        unwrap!(self._ci)->invocation()->frontend.incremental_sema = true
        _apply_stop_at(unwrap!(self._ci), TUStage::Sema)
        var mp = entry_module_path(unwrap!(self._ci), Path(inputs[0]), self.as_module)

        self._action = @create FrontendAction(
            Path(inputs[0]),
            mp,
            &*unwrap!(self._ci)->global_scope(),
            unwrap!(self._ci->imp()),
            self._ci,
        )

        unwrap!(self._action)->cost.on = dbg
        unwrap!(self._action)->run()
        self._owned.clear()
        self._own(0)
        self.errors   = unwrap!(self._ci)->diag()->error_count()
        self.warnings = unwrap!(self._ci)->diag()->warn_count()
        self.files    = unwrap!(self._action)->fids().size()
        return true
    }
}
