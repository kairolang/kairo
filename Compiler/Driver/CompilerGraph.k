/// --- The Kairo Project ----------------------- Driver/CompilerGraph.k --- ///
///
///   CompilerInstance, part: the input and import graph. The order inputs
///   run in (_kairo_order), the .k files C++ inputs include
///   (_discover_includes), and the incremental API tools drive per file
///   (release, invalidate, evict, parse_one, the importer queries). An
///   `extend` of the class in CompilerInstance.k (Driver/module.k).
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
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"

import API::Text::LinkText
import AST::Context::ASTContext::ASTContext
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import Driver::CompilerInstance::CompilerInstance
import Driver::InputKinds::{
    InputClass,
    InputKind,
    classify_input,
    copy_inputs,
}
import Driver::TUStage::TUStage
import Interop::Clang::KairoIncludeScan::KairoIncludeScan
import Parser::ASTParse::ASTParse
import Resolution::ModulePath::ModulePath
import Sema::Incremental::Retract::retract_files
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

extend CompilerInstance {
    /// adds every .k a C++ or Objective-C++ input includes, and the
    /// command line does not name, as a Kairo input after the named
    /// ones (KairoIncludeScan). After _plan_outputs: a discovered
    /// file is no output -o can name, and before _kairo_order, which
    /// loads the inputs.
    prot fn _discover_includes(self) {
        var scan = KairoIncludeScan(self._quote_dirs(), self._angle_dirs())
        var any  = false
        for *k in self._inputs {
            if k->cls != InputClass::Source && k->cls != InputClass::Header {
                continue
            }

            if !clang::driver::types::isCXX(k->ty) {
                continue
            }

            scan.scan(k->path)
            any = true
        }

        if !any {
            return
        }

        self._includes_kairo = scan.found.size() > 0
        for *f in scan.found {
            var named = false
            for *k in self._inputs {
                if k->cls != InputClass::Kairo {
                    continue
                }

                if Path::absolute_if_exists(k->path.copy()) == *f {
                    named = true
                    break
                }
            }

            if named {
                continue
            }

            var nk = classify_input(*f, "")
            nk.discovered = true
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"CompilerInstance: {(*f)} is included by a C++ input; building it",
            )

            self._inputs.push(nk)
        }
    }

    /// The host's angled search path (-I): _quote_dirs without -iquote.
    priv fn _angle_dirs(self) -> [string] {
        var out = self.invocation()->clang_include_dirs()
        var *fl = &self.invocation()->codegen.cxx_flags
        for var i: usize = 0; i < fl->size(); ++i {
            var w = (*fl)[i].copy()
            if w == "-iquote" {
                i += 1
                continue
            }

            if w == "-I" {
                if i + 1 < fl->size() {
                    out.push((*fl)[i + 1].copy())
                }

                i += 1
                continue
            }

            if LinkText::starts_with(w.copy(), "-I") {
                out.push(
                    string(
                        unsafe (((w.data() as unsafe *const u8) + 2) as *const u8),
                        w.size() - 2,
                    ),
                )
            }
        }

        return out
    }

    /// The host's quoted search path after the includer's own directory:
    /// -iquote, then -I, as clang orders them. The -I come in the order
    /// FlagTranslator::to_driver writes them for a C/C++ input:
    /// clang_include_dirs (-I, --ffi-include, --cxx-include), then the words
    /// in --cxx-flags.
    priv fn _quote_dirs(self) -> [string] {
        var quote: [string]
        var angle           = self.invocation()->clang_include_dirs()
        var *fl             = &self.invocation()->codegen.cxx_flags
        for var i: usize = 0; i < fl->size(); ++i {
            var w = (*fl)[i].copy()
            var next = if (i + 1 < fl->size()) => ((*fl)[i + 1].copy()) else => ""
            if w == "-iquote" {
                quote.push(next)
                i += 1
                continue
            }

            if w == "-I" {
                angle.push(next)
                i += 1
                continue
            }

            if LinkText::starts_with(w.copy(), "-iquote") {
                quote.push(
                    string(
                        unsafe (((w.data() as unsafe *const u8) + 7) as *const u8),
                        w.size() - 7,
                    ),
                )

                continue
            }

            if LinkText::starts_with(w.copy(), "-I") {
                angle.push(
                    string(
                        unsafe (((w.data() as unsafe *const u8) + 2) as *const u8),
                        w.size() - 2,
                    ),
                )

                continue
            }
        }

        for *d in angle {
            quote.push(d->copy())
        }

        return quote
    }

    /// _inputs, with every Kairo input another one imports moved
    /// after the rest (stable otherwise).
    ///
    /// An input takes the path an import gives it
    /// (_input_module_path), so this order does not decide a file's
    /// identity; the importer claims the file it reaches first
    /// (claim_fid). The fid-0 placeholder below is needed either way.
    priv fn _kairo_order(self) -> [InputKind] {
        var nk: usize = 0
        for *k in self._inputs {
            if k->cls == InputClass::LinkInput
                || k->cls == InputClass::Source
                || k->cls == InputClass::Header {
                continue
            }

            nk += 1
        }

        if nk < 2 || self._pp == &null {
            return copy_inputs(self._inputs)
        }

        // Fid 0 is "unresolved" to the import chain (FileImportIndex::record,
        // ImportDecl::resolved_fid, the TU's import edges). One input is never
        // imported, so it can hold fid 0; of several, the first loaded may be
        // the one another imports, whose import would then resolve to
        // nothing. A placeholder takes fid 0 instead. It relies on nothing
        // loading a Kairo input before this runs (_plan_outputs does not);
        // inputs found any other way (M3's include discovery) must be added
        // to _inputs ahead of this, not loaded.
        if self._sm->file_count() == 0 {
            self._sm->load_virtual(
                Path(r"<kairo-batch>"),
                unsafe (self._fid0_text.data() as kairo::std::ConstPtr<u8>),
                self._fid0_text.size(),
            )
        }

        var kfids: [u32]
        for *k in self._inputs {
            if k->cls == InputClass::LinkInput
                || k->cls == InputClass::Source
                || k->cls == InputClass::Header {
                continue
            }

            kfids.push(self._sm->load_file(Path(k->path)))
        }

        // An input reached from ANOTHER input (not from itself).
        var reached = llvm::DenseSet<u64>()
        for var i: usize = 0; i < kfids.size(); ++i {
            if kfids[i] == u32::MAX {
                continue
            }

            var r = self._pp->reach(kfids[i])
            for var j: usize = 0; j < kfids.size(); ++j {
                if j != i && kfids[j] != kfids[i] && kfids[j] in r {
                    reached.insert(kfids[j] as u64)
                }
            }
        }

        if reached.empty() {
            return copy_inputs(self._inputs)
        }

        var first: [InputKind]
        var last:  [InputKind]
        var n:     usize       = 0
        for *k in self._inputs {
            if k->cls == InputClass::LinkInput
                || k->cls == InputClass::Source
                || k->cls == InputClass::Header {
                first.push(k->copy())
                continue
            }

            var f = kfids[n]
            n += 1
            if f != u32::MAX && reached.contains(f) {
                last.push(k->copy())
            } else {
                first.push(k->copy())
            }
        }

        for *k in last {
            first.push(k->copy())
        }

        return first
    }

    /// frees everything `fid` produced at `from` and every LATER stage.
    ///
    /// The one entry point tools should use to reclaim a file. Batch
    /// compilation never needs it: the process exits, but anything
    /// that walks many files (kfmt over a tree) or re-processes one
    /// (LSP on edit) does, because nothing is otherwise reclaimed
    /// until the CompilerInstance dies.
    ///
    /// ORDERING. Artifacts are torn down newest-stage-first, because every
    /// stage's output points into the stages before it:
    ///
    ///   Codegen/Sema/Parsing  -> ASTContext arenas   (via GlobalDisambigTable)
    ///   Preprocessing         -> the ASTContext itself
    ///   Lexing                -> TokenCacheManager slot (tokens + imm table)
    ///   Loading               -> SourceManager file buffer
    ///
    /// The cascade is mandatory, not a convenience: AST nodes address
    /// identifiers by `imm` index into the fid's ImmediateTable, so an AST that
    /// outlived its tokens has unresolvable names. Releasing at Lexing
    /// therefore MUST take the AST with it, and this ordering is what
    /// guarantees it.
    ///
    /// ### Returns
    /// false if nothing was released: unknown fid, or the guard below
    /// refused.
    ///
    /// **Note:** REFUSES while another loaded file still imports `fid`.
    /// TranslationUnit::import_edges holds a *Decl into the imported
    /// file's arena, so releasing it out from under a live importer
    /// dangles those edges. Release leaves of the import graph first, or
    /// release the whole batch.
    ///
    /// **Note:** a tree the build-wide stores may name (_stores_name) is
    /// not reset or destroyed by a release at Parsing or below: it is
    /// taken out of the stores a later check reads and KEPT until the
    /// instance ends (_retire). Its tokens, walked mark and macros go
    /// whatever `from` says, so the file is lexed and preprocessed again
    /// by the next parse, under the module path it had (module_path_of).
    ///
    /// **Warning:** that retraction covers the instantiation registry,
    /// the foreign registry and the conformance rows, and nothing else.
    /// What a released file wrote into a KEPT file's tree, or into a
    /// table the retraction does not walk, stays (valid memory, the
    /// tree being kept, but a declaration of a file that is gone):
    ///   - a specialization it declares: the registry's specialization
    ///     tables hold the declaration and match every later use,
    ///   - a member of another file's class it defines out of line: the
    ///     definition is spliced into that class's redeclaration ring,
    ///     which a later check of the class walks,
    ///   - an extension of a record another file declares: it is
    ///     visible in the record's own file with or without an import,
    ///     so that file's checked tree may name its members. A later
    ///     check's member lookup does not index it.
    /// A live check asks first (FrontendAction::refresh_blocker refuses
    /// the first two, refresh_extends re-checks the record's file for
    /// the third); release() does not ask. A tool that re-checks an
    /// edited file uses Tooling::LiveCheck.
    pub fn release(self, fid: u32, from: TUStage) -> bool {
        var why = self._release_refusal(fid)
        if !why.is_empty() {
            kairo::Logger::warn(
                kairo::Logger::Stage::Driver,
                f"CompilerInstance::release: fid={fid} {why}; refusing",
            )

            return false
        }

        return self._release(fid, from, false)
    }

    /// Why release() refuses `fid` as the table stands, "" when it does
    /// not.
    priv fn _release_refusal(self, fid: u32) -> string {
        // A header TU is nobody's to reclaim alone: its decls are shared by
        // every importer through the ForeignRegistry, and tearing down its
        // context would dangle all of them. It lives as long as the build.
        if self.is_foreign_fid(fid) {
            return "is an imported C++ header"
        }

        if self._has_inbound_edges(fid) {
            return "still imported by a live TU"
        }

        return ""
    }

    /// release() of each file of `fids`; the count released.
    ///
    /// release() refuses a file another loaded file imports, so the
    /// files go in passes: a pass takes those nothing imports any more
    /// and exposes the next layer, until a pass frees nothing. A file
    /// is released once: a release above Preprocessing keeps the
    /// context in the table and reports it released every time it is
    /// asked, so a loop that asked again would not end.
    ///
    /// The files of a pass that the stores may name are retracted
    /// together, in one retract_files call. A retraction walks the
    /// whole instantiation registry, the whole foreign registry and the
    /// canonical table whatever the size of its set, so one per file
    /// costs files x stores; one per pass costs import depth x stores.
    pub fn release_set(self, const fids: [u32], from: TUStage) -> usize {
        var freed:   usize = 0
        var progress       = true
        var done           = llvm::DenseSet<u64>()

        while progress {
            progress = false
            // No file of a pass imports another of it (that one would be
            // refused), so releasing one gets no other refused: every
            // file retracted here is released below.
            var wave:  [u32]
            var named: [u32]
            for var f: u32 in fids {
                if done.contains(f as u64) || !self._release_refusal(f).is_empty() {
                    continue
                }

                wave.push(f)
                if self._retires(f, from) {
                    named.push(f)
                }
            }

            if !named.is_empty() {
                retract_files(
                    self._g_scope,
                    self._sm,
                    self.foreign_registry(),
                    named,
                )
            }

            for var f: u32 in wave {
                if self._release(f, from, true) {
                    done.insert(f as u64)
                    freed += 1
                    progress = true
                }
            }
        }

        return freed
    }

    /// release() past its refusals.
    ///
    /// ### Parameters
    /// - `retracted`: the caller has taken `fid` out of the stores
    ///   (release_set, for a whole pass); read only for a tree that is
    ///   kept (_retires).
    priv fn _release(self, fid: u32, from: TUStage, retracted: bool) -> bool {
        if self._retires(fid, from) {
            return self._retire(fid, from, retracted)
        }

        var did = self._g_scope->release_from(fid, from)

        // The PP's walked-set has to die with the context, not with the fid.
        // Preprocessing is what CREATES the ASTContext and TranslationUnit, so
        // a fid still marked walked after its context is gone never gets them
        // back: the next parse returns a null ctx. PreProcessor::forget resets it.
        if (from as u8) <= (TUStage::Preprocessing as u8) {
            if self._pp != &null {
                did = self._pp->forget(fid) || did
            }
        }

        if (from as u8) <= (TUStage::Lexing as u8) {
            if !is_null_addr(self._tcm) {
                did = self._tcm->release(fid) || did
            }
        }

        if (from as u8) <= (TUStage::Loading as u8) {
            if !is_null_addr(self._sm) {
                did = self._sm->release(fid) || did
            }
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"CompilerInstance::release: fid={fid} released={did}",
        )

        return did
    }

    /// Whether a build-wide store may hold an address of `fid`'s tree.
    ///
    /// Sema fills them, keyed by declaration addresses (a canonical
    /// record type by its declaration, an instance by its primary and
    /// the records in its arguments, a conformance row by its `impl`),
    /// and with the declarations of every file a check reads, not only
    /// the checked file's own. So once a check has run in this instance,
    /// every parsed tree counts. Before one (a tool that only parses)
    /// the stores are empty and none does.
    ///
    /// False once `ending` is set: the stores die with the instance, and
    /// nothing reads them again.
    priv fn _stores_name(self, fid: u32) -> bool {
        if self.ending || !self._g_scope->types()->is_ready() {
            return false
        }

        var *ctx? = self._g_scope->get_context(fid)
        if ctx == &null {
            return false
        }

        var *tu? = ctx->tu
        return tu != &null && (tu->stage() as u8) >= (TUStage::Parsing as u8)
    }

    /// Whether a release of `fid` at `from` keeps its tree (_retire)
    /// instead of resetting or destroying it.
    priv fn _retires(self, fid: u32, from: TUStage) -> bool {
        return (from as u8) <= (TUStage::Parsing as u8) && self._stores_name(fid)
    }

    /// release() of a tree the build-wide stores may name.
    ///
    /// Resetting its arena in place (a Parsing release) or freeing it
    /// hands its addresses out again: the next parse puts a new
    /// declaration on the key of an old canonical type or instance, and
    /// the registry's walks read the old tree. So the tree leaves the
    /// stores a later check reads (retract_files, unless the caller
    /// has: `retracted`) and is then taken out of the table and kept
    /// (_take): what is still keyed by an address of it stays
    /// unreachable. The instance's end frees it (release_retired).
    ///
    /// retract_files is the retraction a live check runs before a
    /// re-read, but a live check runs it only over a set its plan has
    /// approved (FrontendAction::refresh_blocker, refresh_extends).
    /// Nothing approves `fid` here: release()'s warning lists what
    /// such a file leaves reachable.
    ///
    /// The context goes whatever `from` is, and the preprocessor made
    /// it: the walked mark and the tokens go with it (_take), the
    /// buffer only when `from` says so.
    priv fn _retire(self, fid: u32, from: TUStage, retracted: bool) -> bool {
        if !retracted {
            var set: [u32]
            set.push(fid)
            retract_files(self._g_scope, self._sm, self.foreign_registry(), set)
        }

        if !self._take(fid) {
            return false
        }

        if (from as u8) <= (TUStage::Loading as u8) {
            if !is_null_addr(self._sm) {
                self._sm->release(fid)
            }
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"CompilerInstance::release: fid={fid} checked, its tree kept until the instance ends",
        )

        return true
    }

    /// takes `fid`'s context out of the table and keeps it (`retired`);
    /// its walked mark, macros and tokens are dropped. False for a fid
    /// with no context.
    ///
    /// Kept, not destroyed: the build-wide stores are keyed by addresses
    /// of its declarations, and a freed arena is handed out again
    /// (GlobalDisambigTable::detach). release_retired ends it.
    priv fn _take(self, fid: u32) -> bool {
        var *old? = self._g_scope->detach(fid)
        if old == &null {
            return false
        }

        self.retired.push(unsafe (old as unsafe *void))
        if self._pp != &null {
            self._pp->forget(fid)
        }

        if !is_null_addr(self._tcm) {
            self._tcm->release(fid)
        }

        return true
    }

    /// The module path `fid` is preprocessed under: its context's, or,
    /// for a file whose tree a release kept (_take), the kept
    /// context's, the newest first. Empty for a file with neither.
    ///
    /// The path is the file's place in the import graph, not a property
    /// of one tree, so it outlives the context that left the table: a
    /// re-parse of a released file is preprocessed under it again
    /// (Tooling::reparse).
    pub fn module_path_of(self, fid: u32) -> ModulePath {
        var *ctx? = self._g_scope->get_context(fid)
        if ctx != &null {
            return ctx->module_base.copy()
        }

        for var i: usize = self.retired.size(); i > 0; --i {
            var unsafe *c = unsafe (self.retired[i - 1] as unsafe *ASTContext)
            if c != &null && c->fid == fid {
                return c->module_base.copy()
            }
        }

        return ModulePath()
    }

    /// re-reads `fid` from disk and drops everything derived from it.
    ///
    /// The edit path. Releases this fid's artifacts (AST, context,
    /// tokens, imm table, walked mark, macros), then re-maps the file
    /// so the next parse sees the new bytes.
    ///
    ///          Identity is KEPT: the fid, and every index keyed on it, is the
    ///          same afterwards. That is what makes an edit cheap: the rest of
    ///          the import graph keeps its mappings, line indices and (unless
    ///          separately released) its parsed state.
    ///
    ///          Releases at Lexing rather than Loading on purpose: Loading
    ///          would drop the SourceManager entry, and the file would come
    ///          back under a new fid on the next load, which is the churn this
    ///          whole path exists to avoid.
    ///
    /// ### Returns
    /// false if `fid` is unknown, virtual, or could not be re-read.
    pub fn invalidate(self, fid: u32) -> bool {
        // Dependents FIRST, and this is not an optimization.
        //
        // Two independent reasons, either one fatal on its own:
        //
        //   1. release() REFUSES while another live TU imports this fid, because
        //      TranslationUnit::import_edges holds a *Decl into this file's
        //      arena. Releasing the importers is what clears that refusal.
        //   2. An importer's AST is DERIVED from this file: import edges point
        //      into its arena, and the parser resolved that file's generics and
        //      types through this file's hoisted DisambigTable. Once these bytes
        //      change, those ASTs describe text that no longer exists.
        //
        // Get this wrong and the failure is silent: the fid is stable, so the
        // buffer swaps underneath artifacts that still index into it by offset,
        // and every SourceRange into this file silently addresses different
        // text. Stale-but-coherent is recoverable; this is not.
        var dependents = self.transitive_importers(fid)

        // Importers can import each other, so one sweep can hit a file whose
        // own importer has not gone yet and be refused: release_set goes in
        // passes, and releases each file once.
        self.release_set(dependents, TUStage::Lexing)

        // Only a REFUSAL aborts. release() returning false is ambiguous: it also
        // means "nothing to release", which is the normal state for a file whose
        // artifacts an earlier cascade already dropped, so reparsing it again must
        // still work. Ask the guard directly instead of reading it off the
        // return value.
        if self._has_inbound_edges(fid) {
            // An importer we could not clear. Leave the bytes ALONE: a stale
            // parse is correct-if-old, whereas re-mapping now would leave live
            // artifacts describing replaced text.
            var ndep = dependents.size()
            kairo::Logger::warn(
                kairo::Logger::Stage::Driver,
                f"CompilerInstance::invalidate: fid={fid} still imported after releasing {ndep} dependent(s); not re-mapping",
            )

            return false
        }

        self.release(fid, TUStage::Lexing)

        if is_null_addr(self._sm) {
            return false
        }

        return self._sm->invalidate(fid)
    }

    /// invalidate() for a live check: `fid`'s context is taken out
    /// of the table and KEPT (`retired`), its tokens, walked mark and
    /// macros are dropped, and its bytes re-read. The fid stays.
    ///
    /// The caller has already done this for every file that
    /// imports `fid` (the refresh set), or `fid` has none: no kept
    /// tree may point into a file that is re-read. Not destroyed
    /// here: a queued file's old tree may still point into it, and
    /// address-keyed stores would meet its addresses again
    /// (GlobalDisambigTable::detach). release_retired ends it,
    /// once the queue is empty and those stores are swept.
    ///
    /// ### Parameters
    /// - `bytes`: with `given`, the file's new text: a tool's buffer
    ///   (kept alive by the caller, not copied; null when it
    ///   is empty).
    /// - `reread`: when `bytes` is null: re-read the disk (a mapped
    ///   file); false keeps the bytes the file has (a buffer
    ///   whose text did not change).
    pub fn detach_for_refresh(self,
                              fid:    u32,
                              bytes:  kairo::std::ConstPtr<u8>,
                              size:   usize,
                              reread: bool,
                              given:  bool) -> bool {
        if self.is_foreign_fid(fid) {
            return false
        }

        if !self._take(fid) {
            return false
        }

        if is_null_addr(self._sm) {
            return false
        }

        if given {
            return self._sm->replace_bytes(fid, bytes, size)
        }

        if !reread {
            return true
        }

        return self._sm->invalidate(fid)
    }

    /// The bytes of the AST arenas of the contexts detach_for_refresh
    /// kept: what a live check has replaced and cannot free yet (the trees;
    /// their tokens and buffers went when they were detached).
    pub fn retired_bytes(self) -> usize {
        var total: usize = 0
        for var i: usize = 0; i < self.retired.size(); ++i {
            var unsafe *c = unsafe (self.retired[i] as unsafe *ASTContext)
            if c != &null {
                total += c->ast_alloc.profile().bytes_allocated
            }
        }

        return total
    }

    /// The arena blocks of the kept contexts, into `out`: one label per
    /// file when `named` (a debug line's), else all under label 0.
    pub fn retired_ranges(self,
                          out:   *kairo::AddrRanges,
                          own:   unsafe *kairo::AddrRanges,
                          named: bool) {
        var all = out->label(kairo::std::to_std_string("a replaced tree"))
        for var i: usize = 0; i < self.retired.size(); ++i {
            var unsafe *c = unsafe (self.retired[i] as unsafe *ASTContext)
            if c == &null {
                continue
            }

            var l = all
            if named && !is_null_addr(self._sm) {
                l = out->label(
                    kairo::std::to_std_string(self._sm->get_filename(c->fid)),
                )
            }

            c->ranges_into(out, l)
            if own != &null {
                c->records_into(own, 0)
            }
        }

        out->seal()
        if own != &null {
            own->seal()
        }
    }

    /// ends the contexts detach_for_refresh and release kept. The
    /// caller has taken every address of theirs out of the build-wide
    /// stores (FrontendAction::sweep_retired) and no file still to be
    /// re-checked holds a tree that points into one; or the instance is
    /// ending, and the stores with it.
    ///
    /// ### Parameters
    /// - `quarantine`: overwrite and keep them instead of freeing
    ///   (ASTContext::quarantine): the use-after-free
    ///   check's mode.
    ///
    /// ### Returns
    /// the bytes of their arena blocks.
    pub fn release_retired(self, quarantine: bool) -> usize {
        var total: usize = 0
        for var i: usize = 0; i < self.retired.size(); ++i {
            var unsafe *c = unsafe (self.retired[i] as unsafe *ASTContext)
            if c == &null {
                continue
            }

            total += c->arena_capacity()
            if quarantine {
                c->quarantine()
            } else {
                if c != &null {
                    @destroy unsafe (c as *ASTContext)
                }
            }
        }

        self.retired.clear()
        return total
    }

    /// The same, arena by arena, as text (KAIRO_LIVE_DEBUG).
    pub fn retired_profile(self) -> string {
        var pp:  usize = 0
        var ix:  usize = 0
        var ast: usize = 0
        var sem: usize = 0
        var scr: usize = 0
        var st:  usize = 0
        var cg:  usize = 0
        for var i: usize = 0; i < self.retired.size(); ++i {
            var unsafe *c = unsafe (self.retired[i] as unsafe *ASTContext)
            if c == &null {
                continue
            }

            pp += c->pp_alloc.profile().bytes_allocated
            ix += c->index_alloc.profile().bytes_allocated
            ast += c->ast_alloc.profile().bytes_allocated
            sem += c->sema_alloc.profile().bytes_allocated
            scr += c->scratch_alloc.profile().bytes_allocated
            st += c->string_alloc.profile().bytes_allocated
            cg += c->codegen_alloc.profile().bytes_allocated
        }

        return f"ast {ast / 1024} KB, sema {sem / 1024} KB, pp {pp / 1024} KB, index {ix / 1024} KB, strings {st / 1024} KB, scratch {scr / 1024} KB, codegen {cg / 1024} KB"
    }

    /// fids whose TU holds a resolved import edge directly into `fid`.
    fn importers_of(self, fid: u32) -> [u32] {
        var out: [u32]

        for var other: u32 in self._g_scope->all_fids() {
            if other == fid {
                continue
            }

            var *octx? = self._g_scope->get_context(other)
            if octx == &null {
                continue
            }

            var *otu? = octx->tu
            if otu == &null {
                continue
            }

            for var i: usize = 0; i < otu->import_edges.size(); ++i {
                var *e = otu->import_edges.get(i)
                if is_null_addr(e) {
                    continue
                }

                if e->target_fid == fid {
                    out.push(other)
                    break
                }
            }
        }

        return out
    }

    /// every fid that transitively imports `fid`, nearest first.
    ///
    /// The blast radius of changing `fid`'s bytes. Transitive because
    /// the dependency is transitive: if C imports B and B imports A,
    /// C's AST was built against A's symbols through B.
    ///
    ///          Excludes `fid` itself. Cycle-safe   a fid already queued is
    ///          not queued again, so an import cycle terminates.
    pub fn transitive_importers(self, fid: u32) -> [u32] {
        var out: [u32]
        var seen       = llvm::DenseSet<u64>() // membership only; `as u64` keeps clear of the reserved keys
        seen.insert(fid as u64)

        var frontier: [u32]
        frontier.push(fid)

        while !frontier.is_empty() {
            var next: [u32]

            for var f: u32 in frontier {
                for var imp: u32 in self.importers_of(f) {
                    if !seen.insert(imp as u64).second {
                        continue
                    }

                    out.push(imp)
                    next.push(imp)
                }
            }

            frontier = next
        }

        return out
    }

    /// drops `fid` completely, identity included. See SourceManager::evict.
    ///
    /// For a deleted file or to reclaim memory, NOT for an edit. The
    /// fid is retired; loading the same path afterwards mints a new one.
    fn evict(self, fid: u32) -> bool {
        self.release(fid, TUStage::Lexing)

        if is_null_addr(self._sm) {
            return false
        }

        return self._sm->evict(fid)
    }

    /// index-parses then full-parses a single `fid`, on this thread.
    ///
    /// The per-fid body of FrontendAction::_parse, without the fan-out.
    /// The batch path spreads these across the pool and runs an ordered
    /// diagnostic flusher behind them so a multi-file build reports in
    /// fid order; with one file there is nothing to order or overlap,
    /// and the caller drains the sink itself.
    ///
    /// ### Returns
    /// false if `fid` has no context (not preprocessed).
    pub fn parse_one(self, fid: u32) -> bool {
        var *ctx? = self._g_scope->get_context(fid)
        if ctx == &null {
            return false
        }

        var *gs = self._g_scope

        // Index first: the full parse disambiguates against the hoisted
        // table this builds. begin_index returns null if it is already
        // indexed, which is the case a reparse must NOT hit   release
        // cleared ctx->hoisted, so this rebuilds it.
        var *ictx? = gs->begin_index(fid)
        if ictx != &null {
            var indexer = ASTParse(ictx, &null, gs, ASTParse::ParseMode::Index)
            indexer.index()
            gs->finish_index(fid)
        }

        var parser     = ASTParse(ctx, &null, gs, ASTParse::ParseMode::Full)
        var *parsed_tu = parser.parse()
        ctx->tu = parsed_tu

        return true
    }

    /// the Index half of parse_one alone: `fid`'s hoisted table,
    /// which the full parse of every file that imports it reads. A
    /// caller re-parsing several files indexes all of them first.
    pub fn index_one(self, fid: u32) -> bool {
        var *gs    = self._g_scope
        var *ictx? = gs->begin_index(fid)
        if ictx == &null {
            return false
        }

        var indexer = ASTParse(ictx, &null, gs, ASTParse::ParseMode::Index)
        indexer.index()
        gs->finish_index(fid)
        return true
    }

    /// import edges of `fid` whose target has no live context.
    ///
    /// After a single-file reparse this counts imports the edit ADDED:
    /// preprocess_one does not resolve them, so their targets were
    /// never loaded. Non-zero means the unit is only partially
    /// resolved and a full parse_file() is needed to make it whole.
    pub fn unresolved_import_count(self, fid: u32) -> usize {
        var *ctx? = self._g_scope->get_context(fid)
        if ctx == &null {
            return 0
        }

        var *tu? = ctx->tu
        if tu == &null {
            return 0
        }

        var n: usize = 0
        for var i: usize = 0; i < tu->import_edges.size(); ++i {
            var *e = tu->import_edges.get(i)
            if is_null_addr(e) {
                continue
            }

            if e->target_fid == u32::MAX {
                n += 1
                continue
            }

            if self._g_scope->get_context(e->target_fid) == &null {
                n += 1
            }
        }

        return n
    }

    /// true if any OTHER live context holds a resolved import edge into
    /// `fid`.
    ///
    /// Lives here rather than on GlobalDisambigTable because walking
    /// import_edges needs TranslationUnit, which that module cannot
    /// import without a cycle.
    priv fn _has_inbound_edges(self, fid: u32) -> bool {
        var fids = self._g_scope->all_fids()

        for var other: u32 in fids {
            if other == fid {
                continue
            }

            var *octx? = self._g_scope->get_context(other)
            if octx == &null {
                continue
            }

            var *otu? = octx->tu
            if otu == &null {
                continue
            }

            for var i: usize = 0; i < otu->import_edges.size(); ++i {
                var *e = otu->import_edges.get(i)
                if is_null_addr(e) {
                    continue
                }

                if e->target_fid == fid {
                    return true
                }
            }
        }

        return false
    }
}
