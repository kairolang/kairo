/// --- The Kairo Project ------------------------ Driver/CompilerLink.k --- ///
///
///   CompilerInstance, part: outputs and the link. _plan_outputs decides
///   once per batch what -o names and where objects go; the checks that
///   only a link makes (one script, one global allocator); then the link
///   itself through API::Link. An `extend` of the class in
///   CompilerInstance.k (Driver/module.k).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/TargetParser/Host.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::LinkFS
import API::Link::{
    Link,
    LinkResult,
}
import API::LinkABI::{
    InputFacts,
    InputNames,
    LinkABI,
    LinkedNames,
}
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::LinkJob::LinkJob
import API::Text::LinkText
import API::Toolchain::Toolchain
import AST::LangItems::{
    GlobalAllocFn,
    HandlerKind,
    LangAttrs,
    LowerTargets,
}
import Command::FlagTranslator::FlagTranslator
import Config::ResourceLayout::ResourceLayout
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Driver::BatchResult::BatchResult
import Driver::CompilerCache
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerNative
import Driver::CompilerSetup
import Driver::InputKinds::{
    InputClass,
    classify_input,
}
import Driver::Progress::{
    PROGRESS_LINK,
    progress_begin,
    progress_end,
    progress_finish,
}
import Support::Ascii::find
import Support::FileIO::AtomicFile::{
    is_leftover_temp,
    now_ns,
    rename_path,
    unique_suffix,
}
import Support::FileIO::Path::Path
import Support::TimeReport::TimeRegion
import Support::Tuning::CACHE_PARTIAL_MAX_AGE_NS
import Token::Token::Token
import Token::TokenKind::TokenKind
import std::env
import std::io

/// A file of the runtime an object can call for by itself
/// (CompilerInstance::_runtime_calls).
struct RuntimePart {
    var stem:  string
    var calls: [string] ///< the functions that ask for it, as C names
    var more:  [string] ///< its others: it defines them, and a call of one brings no file
}

/// A run's own directory in a shared --cache-dir (CompilerInstance::_run_dir);
/// is_leftover_temp knows the name.
const RUN_DIR_PREFIX: string = "run.tmp-"

extend CompilerInstance {
    /// # Linking

    /// decides once per batch what -o names and where objects go.
    ///
    /// -o is always ONE output file: the executable or library when
    /// this run links, the single object under -c. Objects go to
    /// --cache-dir (kept; by way of _run_dir); without it, a linking run uses a temp dir
    /// it removes afterwards (`<output>.kobj` under --save-temps).
    /// A run that does not link leaves the objects of the Kairo files
    /// the command line names, in the working directory (-o names the
    /// one object); the library's, the runtime's and an import's that
    /// the command line does not name go to spill_dir() and are removed
    /// (`<output>.kobj`, kept, under --save-temps).
    /// -o naming a directory is an error: that is --cache-dir's job.
    ///
    /// ### Returns
    /// false on a fatal planning error; nothing may compile.
    priv fn _plan_outputs(self) -> bool {
        var *lk = &self.invocation()->linker
        var out = self.invocation()->frontend.output.copy()
        self._link_out    = ""
        self._obj_dir     = lk->cache_dir.copy()
        self._obj_tmp     = false
        self._run_dir     = ""
        self._scratch_ok  = false
        self._emit_beside = false
        self._obj_listed  = true
        if !self._obj_dir.is_empty() {
            self._run_dir = f"{self._obj_dir}/{RUN_DIR_PREFIX}{unique_suffix()}"
        }

        // Classified and counted here, before any TU runs: -o under -c names
        // the one USER translation unit, and codegen of the first input must
        // already know whether a second one is coming. An input nothing can
        // build stops the run before anything compiles, every one reported.
        self._kairo_inputs = 0
        self._inputs.clear()
        var bad  = false
        var n_in = self.invocation()->input_files.size()
        for var i: usize = 0; i < n_in; ++i {
            var path_str = self.invocation()->input_files[i].copy()
            var k = classify_input(path_str, self.invocation()->input_lang(i))
            if k.cls == InputClass::Unsupported
                || k.cls == InputClass::Unknown
                || k.cls == InputClass::BadLanguage {
                self._diag->report(DiagID::U011E, f"{path_str}: {k.why}").emit()
                bad = true
            }

            if k.cls == InputClass::Kairo {
                self._kairo_inputs += 1
            }

            if k.cls == InputClass::Source {
                self._source_inputs += 1
            }

            if k.cls == InputClass::Header {
                self._header_inputs += 1
            }

            self._inputs.push(k)
        }

        if bad {
            return false
        }

        // A C/C++ input's outputs are named <dir>/<stem>.<ext>, and a
        // header's <dir>/<file>.pch. Two inputs that name one output would
        // write one file; clang silently overwrites, this says so (a
        // deliberate deviation). A Kairo entry TU of the same stem is no
        // clash: it writes <stem>.k.<ext> instead (kairo_object_stem), which
        // is the common case of a foo.cc that includes foo.k. Only for runs that write
        // files: --preprocess goes to stdout, the check-only runs write none.
        var *fe_plan = &self.invocation()->frontend
        if !fe_plan->stops_before_codegen() {
            for var a: usize = 0; a < self._inputs.size(); ++a {
                var *ka   = &self._inputs[a]
                var a_hdr = ka->cls == InputClass::Header
                if ka->cls != InputClass::Source && !a_hdr {
                    continue
                }

                var na = if (a_hdr) => (Path(ka->path).filename()) else => Path(ka->path).stem()
                for var b: usize = 0; b < self._inputs.size(); ++b {
                    if b == a {
                        continue
                    }

                    var *kb   = &self._inputs[b]
                    var b_hdr = kb->cls == InputClass::Header
                    var nb    = ""
                    if a_hdr {
                        if !b_hdr {
                            continue
                        }

                        nb = Path(kb->path).filename()
                    } else {
                        if kb->cls != InputClass::Source {
                            continue
                        }

                        nb = Path(kb->path).stem()
                    }

                    if nb != na {
                        continue
                    }

                    if b < a { // reported once
                        continue
                    }

                    self._diag->report(
                        DiagID::U013E,
                        f"{ka->path} and {kb->path} both write '{na}' outputs; rename one, or compile them in separate runs",
                    ).emit()
                    bad = true
                }
            }
        }

        if bad {
            return false
        }

        if !out.is_empty() && (LinkText::ends_with(out.copy(), "/") || LinkFS::is_dir(out)) {
            self._diag->report(
                DiagID::I960F,
                f"-o {out} is a directory; -o names the output file, and object files go to --cache-dir <dir>",
            ).emit()
            return false
        }

        if lk->emit_scope != "graph" && lk->emit_scope != "inputs" {
            self._diag->report(
                DiagID::U003E,
                f"invalid --emit-scope value '{lk->emit_scope}'; accepted: graph, inputs",
            ).emit()
            return false
        }

        // A sanitizer runtime defines malloc, free and operator new itself, so
        // the runtime's heap leaves them to it (_rt_heap_keeps_libc) whatever
        // --heaplib says; an explicit kairo is told it has no effect.
        if lk->heaplib == "kairo" && lk->sanitizers.size() > 0 {
            var which = if "address" in lk->sanitizers => ("-fsanitize-address")
                        else => ("-fsanitize-thread")
            self._diag->report(
                DiagID::U034W,
                f"--heaplib=kairo has no effect with {which}: the sanitizer's runtime provides malloc, free and operator new, and Kairo's own allocations stay on mimalloc",
            ).emit()
        }

        // An explicit --lto where the link takes no bitcode (lto_supported)
        // builds as if it were not given.
        var *cg = &self.invocation()->codegen
        if cg->lto_set && cg->lto != "off" && !self.invocation()->lto_supported() {
            self._diag->report(
                DiagID::U035W,
                f"--lto={cg->lto} has no effect for {self.invocation()->target.describe()}: link-time optimization is built only for ELF targets with an operating system and its C library",
            ).emit()
        }

        // --emit: an item that is no kind at all is an error naming the set;
        // one the flag accepts but codegen does not produce yet is an error
        // too, rather than a run that silently writes nothing for it.
        var *fe = &self.invocation()->frontend
        for *it in fe->emit_unknown {
            self._diag->report(
                DiagID::U003E,
                f"invalid --emit value '{(*it)}'; accepted: obj, asm, llvm-ir, llvm-bc",
            ).emit()
        }

        for *it in fe->emit_unsupported {
            self._diag->report(
                DiagID::U003E,
                f"--emit={(*it)} is not implemented yet; implemented: obj, asm, llvm-ir, llvm-bc",
            ).emit()
        }

        if fe->emit_unknown.size() > 0 || fe->emit_unsupported.size() > 0 {
            return false
        }

        // Nothing to link unless an input makes an object or is one: a build
        // of headers alone writes their .pch files and stops, as under clang,
        // and its -o names that one output.
        var linkable = false
        for *k in self._inputs {
            if k->cls == InputClass::Kairo
                || k->cls == InputClass::Source
                || k->cls == InputClass::LinkInput {
                linkable = true
            }
        }

        var links = self.invocation()->plans_link() && linkable
        if !links {
            // Without --cache-dir only what the command line names is left
            // behind; builtin, std, the runtime and an import it does not name
            // are link inputs nobody can use (a link takes the library from
            // --kairo-lib, an import from its own run), so spill_dir() holds
            // them. Nothing to spill when no TU is written, or only the
            // command line's own is (inputs scope).
            if self._obj_dir.is_empty() {
                self._scratch_ok = !lk->save_temps
                    && !lk->inputs_only()
                    && !fe->stops_before_codegen()
                    && (self._kairo_inputs > 0 || self._source_inputs > 0)
                self._obj_dir = if (lk->save_temps && !out.is_empty()) => (out.copy() + ".kobj")
                                else => "."
            }

            // -o names this run's one output. Checked here, once, with every
            // count known: a check inside codegen would already have written
            // the first TU's object to -o before a later input proved there
            // were two. A header writes one .pch whatever --emit says.
            if !out.is_empty() && !fe->stops_before_codegen() {
                var n_kinds: usize = 0
                if fe->emit_obj {
                    n_kinds += 1
                }

                if fe->emit_asm {
                    n_kinds += 1
                }

                if fe->emit_llvm_ir {
                    n_kinds += 1
                }

                if fe->emit_llvm_bc {
                    n_kinds += 1
                }

                var n_out = (self._kairo_inputs + self._source_inputs) * n_kinds + self._header_inputs
                if n_out > 1 {
                    self._diag->report(
                        DiagID::I959F,
                        f"-o {out} names one output, but this build emits {n_out}; use --cache-dir <dir> for them",
                    ).emit()
                    return false
                }
            }

            return true
        }

        self._link_out = self._link_output()
        // `--emit obj,asm -o app` (EmitKinds::links): the link needs
        // objects whether or not obj was listed, and the listed kinds are
        // outputs. Under --cache-dir they are kept there with everything
        // else; otherwise the object dir may be a temp one, and the entry
        // TUs write beside the executable instead (emit_beside).
        if fe->emit_asm || fe->emit_llvm_ir || fe->emit_llvm_bc {
            self._obj_listed  = fe->emit_obj
            fe->emit_obj      = true
            self._emit_beside = self._obj_dir.is_empty()
        }

        if !self._obj_dir.is_empty() {
            return true
        }

        if lk->save_temps {
            self._obj_dir = self._link_out.copy() + ".kobj"
            return true
        }

        self._obj_dir = Path::make_temp_dir("kairo-obj", self._link_out)
        self._obj_tmp = true
        if self._obj_dir.is_empty() {
            var tried = Path::temp_dirs_text(self._link_out)
            self._diag->report(
                DiagID::L004F,
                f"cannot create a temporary directory for object files (tried {tried})",
            ).emit()
            return false
        }

        return true
    }

    /// What a link writes: -o, else a.out, as clang names it (a.efi for
    /// a UEFI image, which firmware loads by that extension).
    prot fn _link_output(self) -> string {
        var out = self.invocation()->frontend.output.copy()
        if out.is_empty() && self.invocation()->target.is_uefi() {
            return "a.efi"
        }

        return if (!out.is_empty()) => (out) else => "a.out"
    }

    /// kcc's link of linker words alone (`kcc -Wl,--version`): nothing to
    /// compile, so the link runs with the target's defaults and those words
    /// only, as clang's does. lld answers --version and -v itself, and its
    /// stderr prints as lld wrote it: meson's `-Wl,-v` probe picks the
    /// Mach-O linker class by the "ld64.lld" prefix on it.
    ///
    /// ### Returns
    /// false when the link reported an error.
    fn link_without_inputs(self) -> bool {
        self._link_out      = self._link_output()
        self._link_verbatim = true
        var result = BatchResult()
        self._link(&result)
        return self._diag->error_count() == 0 && self._diag->fatal_count() == 0
    }

    /// Where objects go. Always a directory, always set after _plan_outputs.
    fn object_dir(self) -> string {
        return self._obj_dir.copy()
    }

    /// Where this run writes the outputs of Kairo files that belong in
    /// object_dir(): that directory, or this run's own under --cache-dir
    /// (_run_dir).
    fn work_dir(self) -> string {
        return if (self._run_dir.is_empty()) => (self.object_dir()) else => f"{self._run_dir}/tu"
    }

    /// The place in object_dir() of a file written under _run_dir; "" for
    /// any other path.
    fn kept_path(self, const p: string) -> string {
        if self._run_dir.is_empty() || !p.starts_with(f"{self._run_dir}/") {
            return ""
        }

        // past "/tu/" (work_dir) or "/rt/" (spill_dir)
        return self._obj_dir.copy() + "/" + p[self._run_dir.size() + 4..]
    }

    /// The path of an output as a message names it: where it is kept.
    fn final_path(self, const p: string) -> string {
        var to = self.kept_path(p)
        return if (to.is_empty()) => (p.copy()) else => to
    }

    /// Takes the lock of the shared object directory and keeps it until
    /// _unlock_objects. Runs that share a --cache-dir compile side by side
    /// and link one after the other: a module's object has one path for all
    /// of them, and a link must read the ones its own run wrote. Without the
    /// lock (a file system that has none) the files stay private and the
    /// link reads them there.
    prot fn _lock_objects(self) {
        if self._run_dir.is_empty() || self._obj_held {
            return
        }

        self._obj_held = self._obj_lock.acquire(
            f"{self._obj_dir}/.kairo-objects.lock",
        )
    }

    prot fn _unlock_objects(self) {
        if self._obj_held {
            self._obj_lock.release()
            self._obj_held = false
        }
    }

    /// Moves each file of `paths` this run wrote under _run_dir to its place
    /// in object_dir() and names it there. Under the lock only.
    prot fn _keep_all(self, @inout paths: [string]) {
        if !self._obj_held {
            return
        }

        for var i: usize = 0; i < paths.size(); ++i {
            paths[i] = self._keep(paths[i])
        }
    }

    /// The place `p` was moved to, or `p` when it is none of this run's
    /// private files or cannot be moved.
    priv fn _keep(self, const p: string) -> string {
        var to = self.final_path(p)
        if to == p || p in self._kept {
            return to
        }

        Path::make_parent_dirs(to)
        if !LinkFS::is_file(p) || !rename_path(p, to) {
            return p.copy()
        }

        self._kept.push(p.copy())
        return to
    }

    /// Moves what is left under _run_dir to its place and removes the
    /// directory: the objects of a run that does not link, and every output
    /// no list names. Drops the lock.
    prot fn _end_run_dir(self) {
        if !self._run_dir.is_empty() && LinkFS::is_dir(self._run_dir) {
            self._lock_objects()
            self._keep_tree(f"{self._run_dir}/tu")
            self._keep_tree(f"{self._run_dir}/rt")
            LinkFS::remove_tree(self._run_dir)
            CompilerInstance::_sweep_stale(self._obj_dir, RUN_DIR_PREFIX)
        }

        self._unlock_objects()
        self._kept.clear()
    }

    priv fn _keep_tree(self, const dir: string) {
        for *name in LinkFS::list_dir(dir) {
            var p = f"{dir}/{*name}"
            // A link is not followed: the address sanitizer's points at the
            // compiler's own headers.
            if is_leftover_temp(*name) || !LinkFS::read_link(p).is_empty() {
                continue
            }

            if LinkFS::is_dir(p) {
                self._keep_tree(p)
            } else {
                self._keep(p)
            }
        }
    }

    /// Where the objects this run does not leave are written: a temp dir made at
    /// first use and removed when execute ends (_remove_scratch), for a run
    /// that does not link and has no --cache-dir (_plan_outputs); else
    /// object_dir(), or its private directory under --cache-dir. Called on
    /// the driver thread only.
    fn spill_dir(self) -> string {
        if !self._run_dir.is_empty() {
            return f"{self._run_dir}/rt"
        }

        if !self._scratch_ok {
            return self.object_dir()
        }

        if self._scratch.is_empty() {
            // Stale directories are swept in the temporary directories only:
            // beside the output, a name with this prefix may be the user's
            self._scratch = Path::make_temp_dir("kairo-obj")
            if !self._scratch.is_empty() {
                CompilerInstance::_sweep_stale(
                    Path::parent_of(self._scratch),
                    "kairo-obj-",
                )
            } else {
                var out = self._link_output()
                self._scratch = Path::make_temp_dir("kairo-obj", out)
                if self._scratch.is_empty() {
                    // The objects stay in object_dir()
                    self._scratch_ok = false
                    var tried = Path::temp_dirs_text(out)
                    self._diag->report(
                        DiagID::L004F,
                        f"cannot create a temporary directory for object files (tried {tried})",
                    ).emit()
                    return self.object_dir()
                }
            }
        }

        return self._scratch.copy()
    }

    /// A run killed before execute ended (a signal, an abort) leaves its
    /// private directory in `base`, named `prefix`...: the next run that
    /// makes one removes those a day old, as the cache sweeps do a partial
    /// store.
    priv static fn _sweep_stale(const base: string, const prefix: string) {
        var now = now_ns()
        for *name in LinkFS::list_dir(base) {
            if !name->starts_with(prefix) {
                continue
            }

            var p    = base.copy() + "/" + *name
            var last = LinkFS::mtime(p)
            if last != 0 && now > last && now - last > CACHE_PARTIAL_MAX_AGE_NS {
                LinkFS::remove_tree(p)
            }
        }
    }

    /// True when this run leaves the object of the Kairo file `path` in
    /// object_dir(): every file of a run with no spill_dir(), else the
    /// Kairo files the command line names (not one found through an
    /// include), told apart by identity, not spelling.
    fn keeps_object_of(self, const path: string) -> bool {
        if !self._scratch_ok {
            return true
        }

        var real = Path::real_path_of(path.copy())
        for *k in self._inputs {
            if k->cls == InputClass::Kairo
                && !k->discovered
                && Path::real_path_of(k->path.copy()) == real {
                return true
            }
        }

        return false
    }

    priv fn _remove_scratch(self) {
        if self._obj_tmp {
            LinkFS::remove_tree(self._obj_dir)
            self._obj_tmp = false
        }

        if !self._scratch.is_empty() {
            LinkFS::remove_tree(self._scratch)
            self._scratch = ""
        }
    }

    /// Where the object cache keeps its store: --cache-dir, else
    /// $KAIRO_OBJECT_STORE, else the per-user cache root the library and
    /// runtime caches share, so a plain build reuses the library objects of
    /// earlier ones. "" (no store) under --no-cache / KAIRO_NO_CACHE or
    /// with no root.
    fn object_store_dir(self) -> string {
        var dir = self.invocation()->linker.cache_dir.copy()
        if dir.is_empty() {
            dir = LinkFS::env(EnvNames::kairo_object_store())
            if !dir.is_empty() {
                // absolute, as cache_root(): a relative value is taken from this run's cwd
                dir = LinkFS::absolute(dir)
            }
        }

        if dir.is_empty() {
            dir = CompilerInstance::_cache_root()
        }

        return dir
    }

    /// The file -o names when it names an object: a -c run with -o. "" when
    /// this run links (-o is the executable then) or there is no -o. Valid
    /// only if the build emits exactly one object; each emitter checks.
    fn kairo_input_count(self) -> usize {
        return self._kairo_inputs + self._source_inputs
    }

    fn kairo_only_input_count(self) -> usize {
        return self._kairo_inputs
    }

    /// the path, minus its extension, an entry TU of input stem
    /// `stem` writes its --emit outputs to in a linking run that
    /// listed more kinds than the object, or "" to use the object dir.
    ///
    /// `kairo app.k --emit obj,asm -o out/app` writes out/app.o and
    /// out/app.s, named after the executable; with several Kairo
    /// inputs each is named after its own stem, in -o's directory.
    /// Imported modules and the prelude stay in the object dir:
    /// they are link inputs, not what the user asked to see.
    fn emit_beside(self, const stem: string) -> string {
        if !self._emit_beside || self._link_out.is_empty() {
            return ""
        }

        var dir = Path::parent_of(self._link_out)
        var name = if (self._kairo_inputs == 1) => (Path::stem_of(
                       self._link_out,
                   ))
                   else => self.kairo_object_stem(stem.copy())
        if dir.is_empty() {
            return name
        }

        return dir + "/" + name
    }

    /// False when the objects of an emit_beside run are only link inputs:
    /// --emit did not list obj, so they stay in the object dir, unprinted.
    fn obj_listed(self) -> bool {
        return self._obj_listed
    }

    /// True when this run links and --emit listed kinds beyond the object.
    fn emits_beside_link(self) -> bool {
        var *fe = &self.invocation()->frontend
        return !self._link_out.is_empty() && (fe->emit_asm || fe->emit_llvm_ir || fe->emit_llvm_bc)
    }

    fn single_object(self) -> string {
        if !self._link_out.is_empty() {
            return ""
        }

        return self.invocation()->frontend.output.copy()
    }

    /// kld beside this binary: the out-of-process fallback, used only after
    /// the in-process linker poisons itself or for an -mllvm link.
    priv fn _kld_path(self) -> string {
        var dir = Path::parent_of(env::exe_path())
        var exe = "kld"
        if llvm::Triple(llvm::sys::getProcessTriple()).isOSWindows() {
            exe = "kld.exe"
        }

        return dir + "/" + exe
    }

    /// The second entry of a link (a script, TUResult::script_at, or a file
    /// that writes `fn main`, TUResult::main_at) is an error at its first
    /// statement or its `main`, with a note at the first one's. One error
    /// per extra entry; the first one found in input order is the one the
    /// others are measured against. Only a command-line input counts: an
    /// imported file's `main` is a function (TranslationUnit::root_input).
    priv fn _reject_second_entry(self, const result: BatchResult) {
        var first: isize = -1
        for var i: usize = 0; i < result.tu_results.size(); ++i {
            var *r = &result.tu_results[i]
            if !r->script_at.is_valid() && !r->main_at.is_valid() {
                continue
            }

            if first < 0 {
                first = (i as isize)
                continue
            }

            var *p = &result.tu_results[first as usize]
            var a  = Path(p->path).filename()
            var b  = Path(r->path).filename()
            var at = if (r->script_at.is_valid()) => (r->script_at) else => r->main_at
            var pat = if (p->script_at.is_valid()) => (p->script_at) else => p->main_at
            if p->script_at.is_valid() && r->script_at.is_valid() {
                var d = self._diag->report(
                    DiagID::SC142E,
                    at.start,
                    f"two script files in one program: '{b}' and '{a}' each run top-level statements as 'main'",
                )

                d.first(at)
                d.note(
                    DiagCode(DiagID::SC142N),
                    pat.start,
                    f"'{a}' is a script: its first top-level statement is here",
                )->child_first(pat)
                d.emit()
                continue
            }

            var wb = if (r->script_at.is_valid()) => ("runs top-level statements as 'main'")
                     else => "defines 'main'"
            var wa = if (p->script_at.is_valid()) => ("runs top-level statements as 'main'")
                     else => "defines 'main'"
            var d = self._diag->report(
                DiagID::SC499E,
                at.start,
                f"two entry points in one program: '{b}' {wb} and '{a}' {wa}",
            )

            var here = if (p->script_at.is_valid()) => (f"'{a}' is a script: its first top-level statement is here")
                       else => f"'{a}' defines 'main' here"
            d.first(at)
            d.note(DiagCode(DiagID::SC499N), pat.start, here)->child_first(pat)
            d.emit()
        }
    }

    /// True when the link holds Kairo code and so needs builtin, std and the
    /// runtime (--kairo-lib): a Kairo input, a C/C++ input that includes a .k
    /// (_discover_includes), or an object or archive carrying the ABI note
    /// (LinkABI::facts). kcc passes --kairo-lib on every link, so
    /// without this test a pure C or C++ program got the whole library, and
    /// on ELF and wasm mimalloc in place of malloc and operator new:
    /// a clang drop-in must leave such a program's heap, size and behaviour
    /// alone. A static library `-l` finds, or a file a raw linker word names,
    /// counts as an input (_name_files).
    prot fn _link_has_kairo(self) -> bool {
        if self._compiles_kairo() {
            return true
        }

        for *k in self._inputs {
            if k->cls == InputClass::LinkInput && self._facts(k->path).note {
                return true
            }
        }

        for const *p in self._named.files {
            // a shared library is no Kairo code of this link
            var f = self._facts(*p)
            if f.note && !f.image {
                return true
            }
        }

        return false
    }

    /// Lists the files the link names beside its inputs, for the questions
    /// the driver asks of an input: whether it is Kairo code, sets the global
    /// allocator, defines a handler or calls the runtime.
    prot fn _name_files(self) {
        var *inv             = self.invocation()
        var inputs: [string]
        for *k in self._inputs {
            if k->cls == InputClass::LinkInput {
                inputs.push(k->path.copy())
            }
        }

        self._named = Link::named_files(&inv->target, &inv->linker, inputs)

        // a library that one of them asks for can ask for another
        var asked: usize = 0
        while true {
            for const *p in inputs {
                self._facts(*p)
            }

            for var i: usize = 0; i < self._named.files.size(); ++i {
                self._facts(self._named.files[i])
            }

            if self._libraries.size() == asked {
                break
            }

            asked = self._libraries.size()
            Link::add_libraries(
                &inv->target,
                &inv->linker,
                self._libraries,
                &self._named,
            )
        }

        self._files_named = true
    }

    /// What the file `path` of this link says, read once. A Mach-O library that
    /// re-exports others defines what they do.
    prot fn _facts(self, const path: string) -> InputFacts {
        if path in self._file_facts {
            return self._file_facts[path]
        }

        var *inv  = self.invocation()
        var named = LinkedNames{}
        var out = LinkABI::facts(
            path,
            *self._asked_names(),
            path in self._named.lazy,
            &named,
        )

        // stored before the loop: a library that re-exports itself comes back here
        self._file_facts[path.copy()] = out
        var all = true
        for const *p in Link::reexports(&inv->target, &inv->linker, path, named, &all) {
            var f = self._facts(*p)
            out.lib_attrs |= f.lib_attrs
            out.lib_gives |= f.lib_gives
            out.opens = out.opens || f.opens
        }

        // _name_files has listed those of every file but the run's own objects
        out.opens = out.opens || !all || (self._files_named && !named.libraries.is_empty())
        for const *l in named.libraries {
            if !(*l in self._libraries) {
                self._libraries.push(l->copy())
            }
        }

        // the link may lack it, so no check can end in its handler
        if path in self._named.asked {
            out.lib_attrs = 0
        }

        self._file_facts[path.copy()] = out
        return out
    }

    /// What the object or archive `path` settles for the whole program, as
    /// _settle_global_allocator's bits: the global allocator, by its ABI note,
    /// and a handler, by its symbol table. The oom handler only from an object
    /// with Kairo code in it (a C handler joined to that code counts): a C
    /// object's own handler, or an archive member's, leaves oom_retry never
    /// returning. LinkABI::check then refuses the Kairo code compiled without
    /// the define that calls it.
    priv fn _object_attrs(self, const path: string) -> u8 {
        var f = self._facts(path)
        return if (f.note && !f.archive) => (f.attrs)
               else => f.attrs & ~((2 as u8) << (HandlerKind::Oom as u8))
    }

    /// The names _facts looks for: every handler's, and _runtime_calls' in
    /// their order, each file's `calls` and then its `more`.
    priv fn _asked_names(self) -> *InputNames {
        var *names = &self._file_names
        if names->calls.is_empty() {
            names->triple   = self._effective_triple()
            names->entry    = LinkABI::c_symbol(names->triple, "main")
            names->handlers = self._handler_symbols()
            names->mark = LinkABI::c_symbol(
                names->triple,
                LowerTargets::library_handler_mark(),
            )

            for const *part in CompilerInstance::_runtime_calls() {
                for const *n in part->calls {
                    names->calls.push(LinkABI::c_symbol(names->triple, *n))
                }

                for const *n in part->more {
                    names->calls.push(LinkABI::c_symbol(names->triple, *n))
                }
            }
        }

        return names
    }

    /// Each handler's symbol as the target's symbol tables spell it, by
    /// HandlerKind.
    priv fn _handler_symbols(self) -> [string] {
        var syms: [string]
        for var k: u8 = 0; k < (HandlerKind::COUNT as u8); ++k {
            syms.push(
                LinkABI::c_symbol(
                    self._effective_triple(),
                    LowerTargets::handler_symbol(k as HandlerKind),
                ),
            )
        }

        return syms
    }

    /// The runtime files an object can call for by itself, each by its stem
    /// with the functions that ask for it. stack_limit.c calls check_fail.c,
    /// which ends in crash.c, so each stands before what it calls.
    priv static fn _runtime_calls() -> [RuntimePart] {
        return [
            RuntimePart {
                stem:  ResourceLayout::stack_limit_stem(),
                calls: [
                    LowerTargets::stack_low(),
                    LowerTargets::stack_slow(),
                    LowerTargets::stack_set(),
                ],
            },
            RuntimePart {
                stem:  ResourceLayout::check_fail_stem(),
                calls: [
                    LowerTargets::index_fail(),
                    LowerTargets::array_fail(),
                    LowerTargets::rta_bytes(),
                    LowerTargets::assert_fail(),
                ],
            },
            RuntimePart {
                stem:  ResourceLayout::panic_sites_stem(),
                calls: [
                    LowerTargets::rt_sites_register(),
                    LowerTargets::rt_sites_unregister(),
                    LowerTargets::rt_sites_find(),
                    LowerTargets::rt_sites_text(),
                ],
            },
            RuntimePart {
                stem:  ResourceLayout::crash_stem(),
                calls: [LowerTargets::rt_crash_exit(), ResourceLayout::crash_symbol()],
                more:  [LowerTargets::div_zero_fn(), "kairo_rt_crash"],
            },
        ]
    }

    /// The bits of InputFacts::calls for the functions of the runtime file
    /// `stem`; with `asking`, for those that ask for it only.
    priv static fn _call_bits(const stem: string, asking: bool = false) -> u64 {
        var first: u64 = 0
        for const *part in CompilerInstance::_runtime_calls() {
            var n   = part->calls.size() as u64
            var all = n + (part->more.size() as u64)
            if part->stem == stem {
                return (((1 as u64) << (if (asking) => n else => all)) - 1) << first
            }

            first += all
        }

        return 0
    }

    /// The runtime files, by their stems, that an input of this run calls
    /// (_runtime_calls). `objects` are the run's own; the C and C++ objects,
    /// the inputs and the files _name_files listed are asked with them. The
    /// symbol tables answer, so an object from a cache, one of another run and
    /// C++ that includes an emitted header are alike. A name that another
    /// input defines counts too: the file joins the link lazily, for no
    /// symbol that is defined.
    ///
    /// `offered` gets the rest of the four when lld may read a file that was
    /// not asked: one that an object or a linker script names unread
    /// (InputFacts::opens), or the library a `-l` finds after a flag that
    /// changes the lookup, if a candidate names Kairo's functions. None for a
    /// relocatable output, whose undefined names are its own link's to answer.
    prot fn _named_runtime(self, const objects: [string], @inout offered: [string]) -> [string] {
        var out: [string]
        if self.invocation()->linker.relocatable() {
            return out
        }

        var hits: u64 = 0
        var open      = false
        for const *f in self._run_facts(objects) {
            hits |= f->calls
            open = open || f->opens || (f->names && !f->image && !self._named.known)
        }

        for const *part in CompilerInstance::_runtime_calls() {
            var hit = (hits & CompilerInstance::_call_bits(part->stem, true)) != 0
            var by_stack = part->stem == ResourceLayout::check_fail_stem()
                && ResourceLayout::stack_limit_stem() in out
            var by_check = part->stem == ResourceLayout::crash_stem()
                && !self._has_crash_handler()
                && ResourceLayout::check_fail_stem() in out
            if hit || by_stack || by_check {
                out.push(part->stem.copy())
            } else if open {
                offered.push(part->stem.copy())
            }
        }

        return out
    }

    /// True for a link that takes neither the whole runtime nor the Kairo
    /// library: no Kairo input, and no --kairo-lib, no Kairo code or no cache
    /// to build the library in.
    prot fn _links_alone(self) -> bool {
        return !self._link_out.is_empty()
            && !self.invocation()->linker.prints_subset()
            && (!self._links_kairo_lib() || CompilerInstance::_cache_root().is_empty())
    }

    /// Whether the program has a `@handler(crash)`, as settled before any file
    /// is compiled (_settle_global_allocator). A plan with no Kairo code of its
    /// own does not settle it, so the files of the link are asked too.
    priv fn _has_crash_handler(self) -> bool {
        if (self.invocation()->pp.handlers_set & ((1 as u8) << (HandlerKind::Crash as u8))) != 0 {
            return true
        }

        var crash = (2 as u8) << (HandlerKind::Crash as u8)
        for const *f in self._linked_facts() {
            if (f->attrs & crash) != 0 {
                return true
            }
        }

        return false
    }

    /// Whether a shared library the link names defines a crash handler.
    priv fn _library_handler(self) -> bool {
        var crash = (2 as u8) << (HandlerKind::Crash as u8)
        for const *f in self._linked_facts() {
            if (f->lib_attrs & crash) != 0 {
                return true
            }
        }

        return false
    }

    /// What each file of the link says that this run did not write, in the order
    /// the linker reads them: those of the raw words, the first _named.raw, then
    /// the inputs, each with the files it names as a linker script, then the
    /// rest.
    priv fn _linked_facts(self) -> [InputFacts] {
        var out: [InputFacts]
        for var i: usize = 0; i < self._named.raw; ++i {
            out.push(self._facts(self._named.files[i]))
        }

        for *k in self._inputs {
            if k->cls == InputClass::LinkInput {
                out.append(self._input_facts(k->path))
            }
        }

        for var i = self._named.raw + self._named.scripts.size(); i < self._named.files.size(); ++i {
            out.push(self._facts(self._named.files[i]))
        }

        return out
    }

    /// What the input `path` says, and each file it names when it is a linker
    /// script.
    priv fn _input_facts(self, const path: string) -> [InputFacts] {
        var out: [InputFacts] = [self._facts(path)]
        for var i: usize = 0; i < self._named.scripts.size(); ++i {
            if self._named.scripts[i] == path {
                out.push(self._facts(self._named.files[self._named.raw + i]))
            }
        }

        return out
    }

    /// What each file of the link says: _linked_facts', and those this run
    /// wrote, `objects` and its C and C++ objects. A plan has none of its own,
    /// and takes an input it would compile for a caller of the checks: a C++
    /// source for one that includes a library's header, a Kairo one that writes
    /// `fn main(` for the entry.
    /// shortcut: a plan takes a script beside a C++ input for a file with no
    /// `main`; parse the input when a plan must know scripts.
    priv fn _run_facts(self, const objects: [string]) -> [InputFacts] {
        var out   = self._linked_facts()
        var built = objects.copy()
        for const *o in self._native_objs {
            // the runtime's own are not the program's calls
            if !(*o in self._rt_objs) {
                built.push(o->copy())
            }
        }

        for const *p in built {
            out.push(self._facts(*p))
        }

        if !built.is_empty() {
            return out
        }

        var fns = CompilerInstance::_call_bits(
            ResourceLayout::check_fail_stem(),
        )

        for *k in self._inputs {
            if k->discovered {
                continue
            }

            // not `calls`: a plan names a runtime file only for a known call
            var f = InputFacts{}
            if k->cls == InputClass::Source && !k->is_c_family_c() {
                f.own_calls  = fns
                f.host_calls = fns
            } else if k->cls == InputClass::Kairo {
                f.own_calls   = fns
                f.plain_calls = fns
                f.main        = LinkFS::contains_bytes(k->path, "fn main(")
            }

            out.push(f)
        }

        return out
    }

    /// Whether a check that fails in this program ends in the crash handler of
    /// a shared library: the library has one, the program has none, and C++
    /// code of the link that includes the header of such a library
    /// (LowerTargets::library_handler_mark) calls the checks' functions. The
    /// link then takes rt/check_fail.c built to call it
    /// (_compile_library_checks). Not in a program with a Kairo `main`: its
    /// `crash!` ends in its own runtime, and so does its failed check.
    /// `objects` are the run's own Kairo objects.
    ///
    /// Which members of an archive are linked is lld's to know. So a member
    /// decides only when nothing else in the link calls them, a member that is
    /// not linked included: in doubt the program's own runtime ends the check.
    /// shortcut: a file that includes the headers of two libraries, one of
    /// them with a handler, ends every check it has in the handler; and an
    /// archive that holds rt/check_fail.c gives the program that copy. The
    /// checks need a function for each if a program must tell them apart.
    prot fn _checks_end_in_library(self, const objects: [string]) -> bool {
        if self._has_crash_handler() || !self._library_handler() {
            return false
        }

        var fns = CompilerInstance::_call_bits(
            ResourceLayout::check_fail_stem(),
        )

        var host   = false
        var member = false
        var other  = false
        for const *f in self._run_facts(objects) {
            if f->main {
                return false
            }

            host   = host || (f->own_calls & f->host_calls & fns) != 0
            member = member || (f->host_calls & fns) != 0
            other  = other || (f->plain_calls & fns) != 0
        }

        return host || (member && !other)
    }

    /// Gives `obj`, the object of the runtime file `stem`, its place in `job`,
    /// before any other object and after _settle_runtime: among the lazy objects,
    /// whose place LinkJob::push_inputs decides. There a member the link takes
    /// from an archive has its calls answered, and a program that calls none
    /// leaves a library that keeps its own checks with them.
    ///
    /// An object of the link instead where that order cannot help:
    /// rt/check_fail.c when _own_checks says so, and rt/crash.c when the link asks
    /// for it by name and another file can answer: an archive that has it, a
    /// shared library that has it ahead of the lazy objects, or a file the driver
    /// does not read. The archive's copy may install no fault handlers. The link
    /// then asks for no name: that would take the archive's member beside the
    /// object. Nor does it when an object of the link has the functions already.
    /// shortcut: two archives keep the object lazy (_held), and the name asked
    /// for takes a copy of rt/crash.c built by itself, which installs no fault
    /// handler: one whose member holds that file and more, and one with the file
    /// among the raw words where a member of an archive there calls it. The link
    /// may take those members first, and two copies would clash. To know which
    /// it takes needs lld's own symbol resolution.
    prot fn _place_runtime(self,
                           @inout job:    LinkJob,
                           const stem:    string,
                           const obj:     string,
                           const objects: [string]) {
        var member = false
        var object = stem == ResourceLayout::check_fail_stem() && self._own_checks(objects, &member)
        if stem == ResourceLayout::crash_stem() && !job.undefined.is_empty() {
            var fns   = CompilerInstance::_call_bits(stem)
            var clash = self._held(false) != 0
            var files = self._linked_facts()
            var own   = false
            object = self._unread(objects)
            for var i: usize = 0; i < files.size(); ++i {
                var ahead = clash || i < self._named.raw
                own = own || (files[i].own_gives & fns) != 0
                object = object
                    || (files[i].gives & fns) != 0
                    || (ahead && (files[i].lib_gives & fns) != 0)
            }

            object = object && (self._held(true, true) & fns) == 0
            if object || own {
                job.undefined = []
            }
        }

        if object && stem == ResourceLayout::crash_stem() {
            // ahead of rt/check_fail.c, whose call would take an archive's
            // member among the raw words first
            job.objects.insert(0, obj.copy())
        } else if object {
            job.add_object(obj.copy())
        } else {
            job.lazy_objects.push(obj.copy())
        }
    }

    /// `objs` as the archive `name` of this run, for a linker that takes lazy
    /// objects no other way; "", reported, when it cannot be written.
    priv fn _lazy_archive(self, const name: string, const objs: [string]) -> string {
        var ar = Path::join_str(self.object_dir(), name.copy())
        if LinkFS::write_archive(ar, objs) {
            return ar
        }

        self._diag->report(
            DiagID::L007E,
            f"cannot write the runtime's archive {ar}",
        ).emit()
        return ""
    }

    /// True when the run compiles Kairo code, so the Kairo backend's cc1
    /// runs: a Kairo input, or a .k a C/C++ input includes. Reads _inputs
    /// after _discover_includes. kcc -### prints that cc1 line on this alone,
    /// as clang's -### lists only the jobs that run.
    prot fn _compiles_kairo(self) -> bool {
        if self._includes_kairo {
            return true
        }

        for *k in self._inputs {
            if k->cls == InputClass::Kairo {
                return true
            }
        }

        return false
    }

    /// True when a link's undefined symbols are most likely the ones
    /// --kairo-lib supplies: Kairo objects in the link, no Kairo source (its
    /// compile brings the runtime itself) and no --kairo-lib. kcc always
    /// passes the flag, so only a kairo link of objects reaches this.
    priv fn _misses_kairo_lib(self) -> bool {
        return !self.invocation()->linker.kairo_lib
            && self._kairo_inputs == 0
            && self._link_has_kairo()
    }

    /// True when the link takes the Kairo library: --kairo-lib, a link that
    /// runs (a --print-ir subset scope stops before it), and Kairo code in it.
    /// execute builds the library on this and kcc -### lists it on this, so
    /// the plan shows what the run links.
    prot fn _links_kairo_lib(self) -> bool {
        return self.invocation()->linker.kairo_lib
            && !self.invocation()->linker.prints_subset()
            && self._link_has_kairo()
    }

    /// Whether lld opens a file the driver cannot name or does not read, for this
    /// link with `objects`, the run's own: it may be a shared library with a
    /// runtime.
    priv fn _unread(self, const objects: [string]) -> bool {
        if !self._named.known {
            return true
        }

        for const *f in self._run_facts(objects) {
            if f->opens {
                return true
            }
        }

        return false
    }

    /// The functions of the runtime (InputFacts::calls) that a file of the link
    /// defines where a second definition ahead of it can clash. With `raw`, also
    /// those of an archive that is linked whole, and those of any raw word's when
    /// an object among the raw words calls them: lld takes the member then,
    /// before it reads the inputs.
    /// With `members` a call from an archive's member there counts too, as such
    /// an object can take the member.
    priv fn _held(self, raw: bool, members: bool = false) -> u64 {
        var out:   u64 = 0
        var calls: u64 = 0
        var files      = self._linked_facts()
        var *named     = &self._named
        for var i: usize = 0; i < named->raw; ++i {
            calls |= if (members || named->files[i] in named->whole) => files[i].calls
                     else => files[i].own_calls
        }

        for var i: usize = 0; i < files.size(); ++i {
            out |= files[i].clashes
            if raw && named->all_whole {
                out |= files[i].gives
            } else if raw && i < named->raw {
                out |= if (named->files[i] in named->whole) => files[i].gives
                       else => files[i].gives & calls
            }
        }

        return out
    }

    /// Whether the link must take rt/check_fail.c as an object: the program needs
    /// its own copy, and a shared library that has the functions would answer in
    /// place of a lazy one. An object of the program that calls them needs it, and
    /// a Kairo `main`: a check that fails in the library then ends in the
    /// program's runtime, on ELF, though the program calls none and so takes no
    /// lazy object. Never without the default libraries: the file needs
    /// rt/crash.c, and that the C library.
    ///
    /// `member` is set when an archive's member calls them. The lazy objects
    /// answer it, ahead of the library (LinkJob::runtime_libs), and a program
    /// that does not link the member leaves the library its own checks. Not when
    /// the library comes ahead of that archive, in a raw word or among the
    /// inputs, or when the lazy objects must stay behind it (_held): the member
    /// may not be linked, and in doubt the program's own runtime ends the check.
    /// So does it when the driver does not know every file of the link (_unread):
    /// one of them counts as a library that has the functions. What stays unknown
    /// is what NamedFiles::known and InputFacts::opens name. A file of that kind
    /// that is linked and holds rt/check_fail.c itself clashes with the object.
    /// shortcut: the library's copy answers in two cases. An archive that has a
    /// member with rt/check_fail.c and more keeps the object out, whether the
    /// link takes that member or not: behind the library, that hits a member's
    /// call, an object's own and a Kairo `main` that calls none. And a member of
    /// an archive ahead of the library can be linked for the very function it
    /// calls. A library named by a `-l` that is no raw word, after the archives,
    /// comes behind the lazy objects, which then answer every call; a Kairo
    /// `main` that calls none has no such way out. To know which members are
    /// linked takes lld's own symbol resolution.
    priv fn _own_checks(self, const objects: [string], @inout member: bool) -> bool {
        var *opts = &self.invocation()->linker
        if opts->no_libs() || opts->relocatable() {
            return false
        }

        var fns = CompilerInstance::_call_bits(
            ResourceLayout::check_fail_stem(),
        )

        var files  = self._run_facts(objects)
        var unread = self._unread(objects)
        var lib    = false
        var raw    = false
        for var i: usize = 0; i < files.size(); ++i {
            if (files[i].lib_gives & fns) != 0 {
                lib = true
                raw = raw || i < self._named.raw
            }
        }

        // whether a library has answered before the lazy objects or the file at
        // hand; a file that is not read has no place in the order
        lib = lib || unread
        var behind = raw || unread || (lib && self._held(false) != 0)
        var need   = false
        for const *f in files {
            var called = (f->calls & ~f->own_calls & fns) != 0
            member = member || called
            need   = need || f->main || (f->own_calls & fns) != 0 || (called && behind)
            behind = behind || (f->lib_gives & fns) != 0
        }

        // an input that defines them itself would clash with a second object
        return need && lib && (self._held(true) & fns) == 0
    }

    /// What the link must know of the runtime, once _settle_global_allocator
    /// has run: the shared libraries whose runtime must not serve the program
    /// (LinkJob::runtime_libs), none when the lazy objects can clash with a file
    /// of the runtime that an input holds, and the symbols to ask the linker for
    /// by name (LinkJob::undefined). Under a `@handler(signal)` that is the one
    /// that brings in rt/crash.c's object: its constructor installs the fault
    /// handlers, and a program with a `@handler(crash)` too calls nothing in it.
    ///
    /// Asked when `lazies`, the link's lazy objects, hold that object, until
    /// _place_runtime makes it an object of the link. One linked whole needs no
    /// asking, and ld64.lld and lld-link refuse a name nothing defines. It stays
    /// lazy where it can: a relocatable input may hold a copy already, and
    /// without the handler a link with no C library cannot take it. Never on
    /// wasm, where the object installs nothing.
    prot fn _settle_runtime(self, const lazies: [string], @inout job: LinkJob) {
        var *pp    = &self.invocation()->pp
        var signal = (1 as u8) << (HandlerKind::Signal as u8)
        var triple = self._effective_triple()
        var tt     = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        var member = false
        self._own_checks([], &member)
        if (member || pp->handlers_set != 0 || pp->global_allocator_set) && self._held(false) == 0 {
            for *k in self._inputs {
                if k->cls != InputClass::LinkInput {
                    continue
                }

                var serves = false
                for const *f in self._input_facts(k->path) {
                    serves = serves || f->lib_gives != 0
                }

                if serves {
                    job.runtime_libs.push(k->path.copy())
                }
            }
        }

        if (pp->handlers_set & signal) == 0 || tt.isWasm() {
            return
        }

        var crash = ResourceLayout::rt_object("", ResourceLayout::crash_stem())
        for const *o in lazies {
            if o->ends_with(crash) {
                job.undefined.push(
                    LinkABI::c_symbol(triple, ResourceLayout::crash_symbol()),
                )

                break
            }
        }
    }

    /// True when the runtime's heap leaves malloc, free and operator new to
    /// the C and C++ libraries: --heaplib=libc, or a sanitizer. A sanitizer
    /// runtime defines them itself; mimalloc's definitions beside it are a
    /// duplicate operator new at the ThreadSanitizer link, and an
    /// AddressSanitizer program that crashes in the runtime's start-up
    /// before main.
    prot fn _rt_heap_keeps_libc(self) -> bool {
        return self.invocation()->linker.heaplib == "libc"
            || self.invocation()->linker.sanitizers.size() > 0
    }

    /// The --heaplib a link of no Kairo code asked for: true for kairo,
    /// which gives the program the runtime's heap (_compile_runtime_parts).
    /// A link that holds Kairo code takes the runtime whole whatever the
    /// flag says; under libc its mimalloc is built without the override
    /// (_start_runtime), so C and C++ keep the C library's heap. Under a
    /// sanitizer C and C++ take the sanitizer's heap whatever the flag says
    /// (_rt_heap_keeps_libc; _plan_outputs warns about an explicit kairo), so
    /// the heap object alone would add nothing.
    prot fn _wants_heap_only(self) -> bool {
        return self.invocation()->linker.heaplib == "kairo"
            && !self._rt_heap_keeps_libc()
            && !self._link_has_kairo()
    }

    /// Whether a link with no Kairo input must bring the soft-float helpers
    /// itself (_compile_runtime_parts): neither the whole runtime nor the
    /// Kairo library brings them.
    prot fn _wants_soft_helpers(self) -> bool {
        return self.invocation()->soft_float()
            && !self._links_kairo_lib()
            && !self._bare_object_link()
            && !self.invocation()->linker.inputs_only()
            && !self.invocation()->linker.prints_subset()
    }

    /// Decides, before any file is walked, whether this program's Kairo
    /// files are compiled with __KAIRO_GLOBAL_ALLOCATOR_SET__: the builtin's
    /// Global is System inlined without it, and the kairo_global_* symbols
    /// (whatever file set them) with it. Every TU of one program must agree,
    /// the builtin's too, or the ones that inlined System bypass the
    /// program's allocator; so the answer is one bit for the run, settled
    /// here rather than when the setting file is parsed, which may be after
    /// the builtin and earlier inputs were already compiled.
    ///
    /// On with --global-allocator-set or a -D naming the macro (same
    /// meaning), or when the ABI note of a linked object, one in a static
    /// library `-l` finds included, says its file set it, else when a file
    /// the inputs reach writes `@global_allocator(` at file scope
    /// (_program_attrs).
    ///
    /// The handler macros (LowerTargets::handler_set_macro) are settled by
    /// the same walk and for the same reason: the builtin library calls the
    /// program's `@handler(oom)`, `@handler(crash)` or `@handler(signal)` only
    /// in a build that defines the kind's macro, and every TU must agree. On
    /// with a -D naming the macro, or when a linked object or archive, a static
    /// library `-l` finds too (_name_files), defines the handler's symbol
    /// (_object_attrs: the oom one only from an object), else when a file the
    /// inputs reach writes the attribute at file scope. One inside an `eval
    /// if` is not counted: whether its branch is taken is not known here,
    /// and the macro defined for a handler no file then defines is an
    /// undefined symbol at the link. AttributeCheck reports a handler this walk did not count
    /// (PreprocessorOptions::handlers_scanned), so the two cannot disagree
    /// silently.
    ///
    /// The scan reads the import graph the preprocessor would walk, which is
    /// the whole program under --emit-scope=graph; under inputs (kcc -c) it
    /// is only this run's share, and a file set apart needs the flag (a -D
    /// for a handler): the link reads the objects, a compile cannot. The ABI
    /// note check at the link catches a build that forgot the allocator's or
    /// the oom handler's.
    prot fn _settle_global_allocator(self) {
        var *pp       = &self.invocation()->pp
        var macs      = CompilerInstance::_program_macros()
        var all:   u8 = ((1 as u8) << (macs.size() as u8)) - 1
        var found: u8 = 0
        for var i: usize = 0; i < macs.size(); ++i {
            if self._user_defines(macs[i]) {
                found |= (1 as u8) << (i as u8)
            }
        }

        for const *p in self._named.files {
            // a shared library's allocator and handlers are its own
            if !self._facts(*p).image {
                found |= self._object_attrs(*p)
            }
        }

        if pp->global_allocator_set {
            found |= 1
        }

        if found != all && self._pp != &null {
            var nk: usize = 0
            for *k in self._inputs {
                if k->cls == InputClass::LinkInput
                    || k->cls == InputClass::Source
                    || k->cls == InputClass::Header {
                    continue
                }

                nk += 1
            }

            // _kairo_order's fid-0 placeholder, which it can only add while
            // nothing is loaded: loading the inputs here first must leave
            // fid 0 where it would have been.
            if nk >= 2 && self._sm->file_count() == 0 {
                self._sm->load_virtual(
                    Path(r"<kairo-batch>"),
                    unsafe (self._fid0_text.data() as kairo::std::ConstPtr<u8>),
                    self._fid0_text.size(),
                )
            }

            var checked = llvm::DenseSet<u64>()
            for *k in self._inputs {
                if found == all {
                    break
                }

                // A link of separately built objects needs the library built
                // with the define as much as a graph build does.
                if k->cls == InputClass::LinkInput {
                    found |= self._object_attrs(k->path)

                    continue
                }

                if k->cls == InputClass::Source || k->cls == InputClass::Header {
                    continue
                }

                // A missing input is its action's error to report, once.
                if !LinkFS::is_file(k->path) {
                    continue
                }

                var f = (self._sm->load_file(Path(k->path)))
                if f == u32::MAX {
                    continue
                }

                found |= self._program_attrs(f)
                if found == all {
                    break
                }

                var r = unwrap!(self._pp)->reach(f)
                for g in r {
                    // Each file once: inputs share most of their closures,
                    // and re-reading every file per input was quadratic.
                    if checked.contains(g) {
                        continue
                    }

                    checked.insert(g as u64)
                    found |= self._program_attrs(g)
                    if found == all {
                        break
                    }
                }
            }
        }

        pp->global_allocator_set = (found & 1) != 0
        pp->handlers_set         = found >> 1
        pp->handlers_scanned     = self._pp != &null
        self._define_program_macros()
    }

    /// The macros of _settle_global_allocator, by its bits: bit 0 the
    /// allocator's, bit 1 + k handler k's
    priv static fn _program_macros() -> [string] {
        var macs: [string]
        macs.push(LowerTargets::global_alloc_set_macro())
        for var k: u8 = 0; k < (HandlerKind::COUNT as u8); ++k {
            macs.push(LowerTargets::handler_set_macro(k as HandlerKind))
        }

        return macs
    }

    /// Whether a -D of the command line names the macro `name`
    priv fn _user_defines(self, const name: string) -> bool {
        for *d in self.invocation()->pp.defines {
            if *d == name || d->starts_with(name.copy() + "=") {
                return true
            }
        }

        return false
    }

    /// Turns on, in this session's preprocessor, the macros that
    /// _settle_global_allocator found the program to need. The invocation
    /// holds what it found, but a macro belongs to one preprocessor: every
    /// session that compiles code of the program calls this before it reads a
    /// file, the one of the Kairo library as well (_compile_library). Without
    /// it that library would not call the program's handlers or its allocator
    prot fn _define_program_macros(self) {
        if self._pp == &null {
            return
        }

        var *to   = unwrap!(self._pp)
        var *pp   = &self.invocation()->pp
        var found = pp->handlers_set << 1
        if pp->global_allocator_set {
            found |= 1
        }

        var macs = CompilerInstance::_program_macros()
        // The builtin still tests the allocator's old spelling, so it is on with
        // the new one; drop it here with the last such test
        var legacy = LowerTargets::global_alloc_set_macro_legacy()
        for var i: usize = 0; i < macs.size(); ++i {
            // A -D the user wrote is registered already, by the constructor
            if (found & ((1 as u8) << (i as u8))) != 0 && !self._user_defines(macs[i]) {
                to->define_late(macs[i])
            }
        }

        if pp->global_allocator_set && !self._user_defines(legacy) {
            to->define_late(legacy)
        }
    }

    /// What the file `fid` says of the whole program, as _settle_global_
    /// allocator's bits: bit 0 when it writes `@global_allocator(` at
    /// file scope, the one place ASTParse takes it (outside every brace);
    /// bit 1 + k when it writes handler k's attribute there, where a
    /// handler that is always part of the program stands. A comment or a
    /// string literal naming one does not count. The bytes on disk are
    /// searched first, and only a file that holds a name is lexed. A file
    /// with no bytes on disk (a virtual buffer) says nothing.
    priv fn _program_attrs(self, fid: u32) -> u8 {
        var name   = LangAttrs::global_allocator()
        var file   = self._sm->get_filename(fid)
        var alloc  = LinkFS::contains_bytes(file, name)
        var hooked = LinkFS::contains_bytes(file, LangAttrs::handler_attr())
        if !alloc && !hooked {
            return 0
        }

        var stream = self._tcm->open_scan_stream(fid)
        if stream.lexer == &null {
            return 0
        }

        finally {
            self._tcm->close_scan_stream(&stream)
        }

        // The two tokens before this one, oldest first, comments and line
        // breaks skipped: a spelling the parser may still refuse counts,
        // since a false positive costs only the define (the file then fails
        // to compile, for a handler) and a false negative is SC140E or
        // SC389E. The name is read from the source text, since the scan's
        // own immediate table is not the one TokenText resolves through.
        var out: u8 = 0
        // `@handler (` just read: the next identifier is the kind.
        var kind_next        = false
        var prev2            = TokenKind::TkEof
        var prev1            = TokenKind::TkEof
        var prev1_tok: Token
        var depth:     i64   = 0
        var tok:       Token
        while unwrap!(stream.lexer)->next(&tok) && tok.kind != TokenKind::TkEof {
            var k = tok.kind
            if k == TokenKind::AtComment || k == TokenKind::TkNewLine {
                continue
            }

            if kind_next {
                kind_next = false
                var hk = HandlerKind::COUNT
                if k == TokenKind::LitIdentifier {
                    hk = LangAttrs::handler_from_word(
                        self._sm->get_text(tok.range),
                    )
                }

                if hk != HandlerKind::COUNT {
                    out |= (2 as u8) << (hk as u8)
                }
            }

            if prev2 == TokenKind::OpAt && prev1 == TokenKind::LitIdentifier {
                var word = self._sm->get_text(prev1_tok.range)
                if alloc && k == TokenKind::OpLParen && depth <= 0 && word == name {
                    out |= 1
                }

                if hooked
                    && k == TokenKind::OpLParen
                    && depth <= 0
                    && word == LangAttrs::handler_attr() {
                    kind_next = true
                }
            }

            if k == TokenKind::OpLBrace {
                depth += 1
            } else if k == TokenKind::OpRBrace {
                depth -= 1
            }

            prev2     = prev1
            prev1     = k
            prev1_tok = tok
        }

        return out
    }

    /// A program has one global allocator: a second file of the link that
    /// writes `@global_allocator` is an error at it, with a note at the
    /// first (TUResult::global_alloc_at). kld would refuse the link anyway
    /// (both define the kairo_global_* symbols strongly), but naming the
    /// two lines beats naming two objects. Objects built apart still reach
    /// kld, which _global_alloc_clash words the same way.
    priv fn _reject_second_global_allocator(self, const result: BatchResult) {
        var first: isize = -1
        for var i: usize = 0; i < result.tu_results.size(); ++i {
            var *r = &result.tu_results[i]
            if !r->global_alloc_at.is_valid() {
                continue
            }

            if first < 0 {
                first = (i as isize)
                continue
            }

            var *p = &result.tu_results[first as usize]
            // Two inputs that import one module that sets it: one file.
            if p->global_alloc_file == r->global_alloc_file {
                continue
            }

            var a = Path(p->global_alloc_file).filename()
            var b = Path(r->global_alloc_file).filename()
            var d = self._diag->report(
                DiagID::SC138E,
                r->global_alloc_at.start,
                f"two files set the global allocator: '{b}' and '{a}'; a program has one",
            )

            d.first(r->global_alloc_at)
            d.note(
                DiagCode(DiagID::SC138N),
                p->global_alloc_at.start,
                f"'{a}' sets it here",
            )->child_first(p->global_alloc_at)

            d.emit()
        }
    }

    /// kld's duplicate-symbol errors for the kairo_global_* symbols (one per
    /// symbol, five in all) as ONE error saying what they mean: two of the
    /// linked objects were built from files that set the global allocator.
    /// The objects are named as kld names them (LinkDiag::definers), and
    /// each as its source file when this run compiled it. Every other
    /// message passes through unchanged.
    priv fn _global_alloc_clash(self, const result: BatchResult, @inout msgs: [LinkMessage]) {
        var out: [LinkMessage]
        var said               = false
        var sym                = LowerTargets::global_alloc_symbol_prefix()
        for *m in msgs {
            var hit = m->severity == LinkSeverity::Error
                && LinkText::find(m->text.copy(), "duplicate symbol: ", 0) < m->text.size()
                && LinkText::find(m->text.copy(), sym.copy(), 0) < m->text.size()
            if !hit {
                out.push(std::move(*m))
                continue
            }

            if said {
                continue
            }

            said = true
            var who             = LinkDiag::definers(m->text)
            var names: [string]
            for *o in who {
                names.push(self._object_module(o->copy()))
            }

            var text = "the global allocator is set twice (@global_allocator)"
            if names.size() >= 2 {
                text = text + f": by {names[0]} and by {names[1]}"
            }

            text = text + "; a program has one, so exactly one linked file may set it"
            out.push(LinkDiag::make(LinkSeverity::Error, text))
        }

        msgs = out
    }

    /// An object kld named, as the module it was built from when this run
    /// built it: <object dir>/a/b.o is module `a::b` (each module's object
    /// sits at its path under the object dir). Any other object, as given.
    priv fn _object_module(self, o: string) -> string {
        var dir = self.object_dir()
        if dir.is_empty()
            || !LinkText::starts_with(o.copy(), dir.copy() + "/")
            || !LinkText::ends_with(o.copy(), ".o") {
            return o
        }

        var rel        = LinkText::slice(o, dir.size() + 1, o.size() - 2)
        var m          = ""
        var run: usize = 0
        for var i: usize = 0; i < rel.size(); ++i {
            if rel.data()[i] == ('/' as u8) || rel.data()[i] == ('\\' as u8) {
                m += rel[run..i]
                m += "::"
                run = i + 1
            }
        }

        m += rel[run..]

        return f"module '{m}' ({o})"
    }

    /// True when the link holds the object of the runtime source `stem`,
    /// compiled by this run or taken from the Kairo library. Never ask what
    /// this run compiled: a library read from the cache compiles nothing.
    priv fn _links_runtime_object(self, stem: string) -> bool {
        var name = ResourceLayout::rt_object("", stem)
        for const *o in self._native_objs {
            if o->ends_with(name) {
                return true
            }
        }

        for const *o in self._lib_lazy {
            if o->ends_with(name) {
                return true
            }
        }

        return false
    }

    /// Plans, echoes under -v, runs. The object list is exactly what this
    /// run emitted, never a directory glob: a reused --cache-dir can hold
    /// objects from modules that no longer exist.
    priv fn _link(self, @inout result: BatchResult) {
        var _t = TimeRegion("Link")

        // lld::lldMain is not reentrant and resets process-global state
        // (CommonLinkerContext, cl options, parallel::strategy); it must run
        // with nothing else in the process inside clang/LLVM. Every group is
        // drained here, not just the ones this driver knows it enqueued, so a
        // late pool task (a header build, a clang startup) can never overlap
        // the link, and no object's writer is still open when lld mmaps it.
        self._pool->wait_all()

        // MinGW's pthreads are not in its libc: a program whose Kairo code
        // imports pthread.h links winpthread, as `-l winpthread` written by
        // hand would (`pthread` is MinGW's alias for the same archive, so a
        // hand-written one already covers it). A copy of the options, so
        // the invocation stays what the user asked for.
        var *lk_eff = &self.invocation()->linker
        var mingw   = false
        if self._backend != &null {
            mingw = Toolchain::is_mingw(self._backend->triple())
        }

        if mingw {
            var wants = false
            for *tr in result.tu_results {
                if tr->ffi_pthread {
                    wants = true
                }
            }

            if wants {
                var have = false
                for *l in lk_eff->link_libs {
                    if LinkText::ends_with(l->copy(), "winpthread")
                        || LinkText::ends_with(l->copy(), "pthread") {
                        have = true
                    }
                }

                if !have {
                    lk_eff->link_libs.push("winpthread")
                }
            }
        }

        // No OS, UEFI, or --freestanding: the os layer's start code is the
        // entry when the link takes it (_runtime_sources). It runs main or
        // efi_main once the heap, the fault vectors, the main thread's
        // thread-local storage and the constructors are set up. free_start.c
        // wins: on x86 UEFI it calls uefi_start.c's entry, linked beside it.
        var free_start = self._links_runtime_object("free_start")
        var uefi_start = self._links_runtime_object("uefi_start")
        if !lk_eff->entry_set {
            if free_start {
                lk_eff->entry = "os_free_start"
            } else if uefi_start {
                lk_eff->entry = "os_uefi_start"
            } else if self._links_runtime_object("legacy_start") {
                lk_eff->entry = "os_legacy_start"
            } else if self._links_runtime_object("virt_start") {
                lk_eff->entry = "os_virt_start"
            }
        }

        // On ELF, the TLS template's bounds for the start code that points
        // the thread register at a block (start_tls.h): thread_rt.c, and the
        // --freestanding start code, which also takes the main thread's block
        // from the link. Not on an x86 OS under --freestanding, where the
        // register is the OS's.
        if !self._no_thread_register()
            && self._backend != &null
            && llvm::Triple(
                llvm::Triple::normalize(kairo::sref(self._backend->triple())),
            ).isOSBinFormatELF() {
            var start = free_start || (uefi_start && self._freestanding())
            if start || self._links_runtime_object("thread_rt") {
                lk_eff->tls_bounds = true
            }

            if start {
                lk_eff->tls_block = true
            }
        }

        // -O4 strips the output unless debug info was asked for.
        var *cgo = &self.invocation()->codegen
        if cgo->opt_max && !FlagTranslator::debug_on(*cgo) {
            lk_eff->strip = true
        }

        var *lk = lk_eff
        var job = LinkJob(&self.invocation()->target, lk)
        // A relocatable link's output keeps its records for the link that
        // takes it, and --no-builtins leaves no oom_retry to return.
        var *pp = &self.invocation()->pp
        var oom = (1 as u8) << (HandlerKind::Oom as u8)
        job.oom_define = (pp->handlers_set & oom) != 0 && !pp->no_builtins && !lk->relocatable()
        job.output          = self._link_out.copy()
        job.threads         = (self._pool->get_thread_count() as u32)
        job.kld_path        = self._kld_path()
        job.verbatim_stderr = self._link_verbatim
        // lld's LTO backend defaults to -O2 regardless of how the bitcode was
        // produced; the link must be told the level the objects were built at.
        job.lto       = self.invocation()->lto_mode()
        job.opt_level = self.invocation()->codegen.opt_level
        job.opt_max   = self.invocation()->codegen.opt_max
        job.whole_program_vtables = job.opt_max
            && job.lto == "full"
            && !lk->shared
            && !lk->export_dynamic
            && self.invocation()->frontend.emit_headers.is_empty()
            && self.invocation()->lang.rtti != 0
        {
            // As the runtime cache: a cache root that cannot be made (a read-only home, a sandbox)
            // means no cache, not a failed link: lld errors on a cache dir it cannot create.
            var croot = CompilerInstance::_cache_root()
            if !croot.is_empty() {
                var ldir = croot + "/lto"
                if LinkFS::make_dirs(ldir) {
                    job.lto_cache_dir = ldir.copy()
                }
            }
        }

        self._settle_runtime(self._lib_lazy, &job)
        var kobjs = result.link_objects()
        for *obj in self._lib_lazy {
            var stem = Path::stem_of(*obj)
            if obj->ends_with(ResourceLayout::rt_object("", stem.copy())) {
                self._place_runtime(&job, stem, *obj, kobjs)
            } else {
                job.lazy_objects.push(obj->copy())
            }
        }

        // The argument record first: Mach-O runs initializers in link order,
        // and a global's initializer may read the arguments.
        var start = ResourceLayout::start_record_stem()
        for *obj in self._native_objs {
            if Path::stem_of(*obj) == start {
                job.add_built(*obj)
            }
        }

        // MinGW's CRT runs .ctors from the last entry to the first, so the
        // objects go in reverse for one priority's to run in source order.
        for var i: usize = 0; i < kobjs.size(); ++i {
            var j = if (mingw) => (kobjs.size() - 1 - i) else => i
            job.add_built(kobjs[j])
        }

        for *obj in self._native_objs {
            if Path::stem_of(*obj) != start {
                job.add_built(*obj)
            }
        }

        for *obj in self._link_inputs {
            job.add_object(*obj)
        }

        Link::list_named(&job, self._named)

        // MinGW's driver takes lazy objects only as an archive. The Kairo
        // library comes with one.
        job.lazy_archive = self._lib_archive.copy()
        if mingw && job.lazy_archive.is_empty() && !job.lazy_objects.is_empty() {
            job.lazy_archive = self._lazy_archive(
                "libkairo-lazy.a",
                job.lazy_objects,
            )

            if job.lazy_archive.is_empty() {
                return
            }
        }

        // Emission is synchronous (ExecuteAction closes the output through
        // clearOutputFiles before returning), so a missing object here is a
        // driver bug, not a race. Say so instead of letting lld mmap nothing.
        var missing = false
        for *obj in job.objects {
            if !LinkFS::is_file(*obj) {
                self._diag->report(
                    DiagID::L003E,
                    f"object {(*obj)} was never written; not linking",
                ).emit()
                missing = true
            }
        }

        if missing {
            return
        }

        // The link is the last progress phase; the line is gone before the
        // link's own messages print.
        progress_begin(PROGRESS_LINK, 1)
        finally {
            progress_end(PROGRESS_LINK)
            progress_finish()
        }

        var tc                  = Toolchain()
        var argv: [string]
        var msgs: [LinkMessage]
        finally {
            Link::remove_temps(job)
        }

        var planned = Link::plan(&job, &tc, &argv, &msgs)
        self._report_link(msgs)
        if !planned {
            return
        }

        if lk->print_ld_args {
            io::println(f"{Link::render(argv)}")
            return
        }

        if self.invocation()->frontend.verbose {
            self._diag->report(DiagID::L005V, Link::render(argv)).emit()
        }

        var res = LinkResult{}
        Link::execute(&job, &argv, &res)
        self._global_alloc_clash(result, &res.messages)
        // before kcc's own messages, as clang prints the linker's output
        // before its "linker command failed" line
        if !res.stderr_text.is_empty() {
            io::eprint(res.stderr_text)
        }

        self._report_link(res.messages)
        // verbatim: lld's output already ends its own lines
        if !res.stdout_text.is_empty() {
            io::print(res.stdout_text)
        }

        if res.ok {
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"linked {self._link_out}",
            )
        }
    }

    /// LinkMessage -> the L002 codes, L008 for LinkABI's. Verbose and Debug only
    /// under -v. The first undefined symbol of a link that misses
    /// --kairo-lib (_misses_kairo_lib) names the flag, once per link.
    prot fn _report_link(self, const msgs: [LinkMessage]) {
        var verbose = self.invocation()->frontend.verbose
        var hinted  = false
        for const *m in msgs {
            if m->severity == LinkSeverity::Fatal {
                self._diag->report(DiagID::L002F, m->text.copy()).emit()
            } else if m->severity == LinkSeverity::Error {
                var id = if (m->abi) => DiagID::L008E else => DiagID::L002E
                var b  = self._diag->report(id, m->text.copy())
                if !hinted && m->text.starts_with("undefined symbol") {
                    hinted = true
                    if self._misses_kairo_lib() {
                        b.note(
                            "objects built from Kairo need builtin, std and the runtime: pass --kairo-lib",
                        )
                    }
                }

                b.emit()
            } else if m->severity == LinkSeverity::Warning {
                self._diag->report(DiagID::L002W, m->text.copy()).emit()
            } else if m->severity == LinkSeverity::Note {
                self._diag->report(DiagID::L002N, m->text.copy()).emit()
            } else if m->severity == LinkSeverity::Remark {
                self._diag->report(DiagID::L002R, m->text.copy()).emit()
            } else if m->severity == LinkSeverity::Info {
                self._diag->report(DiagID::L002I, m->text.copy()).emit()
            } else if m->severity == LinkSeverity::Verbose {
                if verbose {
                    self._diag->report(DiagID::L002V, m->text.copy()).emit()
                }
            } else if m->severity == LinkSeverity::Debug {
                if verbose {
                    self._diag->report(DiagID::L002D, m->text.copy()).emit()
                }
            }
        }
    }
}
