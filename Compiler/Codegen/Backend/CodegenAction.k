/// --- The Kairo Project -------------- Codegen/Backend/CodegenAction.k --- ///
///
/// The clang FrontendAction subclasses that inject the token
/// stream, one per backend output (EmitKind). Owns the phase-2
/// sequence, in order:
///
///            1. base BeginSourceFileAction (sets up PP, sema plumbing)
///            2. locmap->rebind               EVERY Kairo fid registered as
///                                              one contiguous FileID block.
///                                              The only registration site in
///                                              the compiler; it lives here
///                                              because clearIDTables killed
///                                              anything minted earlier.
///            3. construct TokenSink against the LIVE Preprocessor
///            4. filler->fill(sink)          tokens emitted (phase 1)
///            5. sink->finish                the literal arena becomes a
///                                             buffer; divergent tokens get
///                                             real ExpansionLocs
///            6. drain_into_pp               EnterTokenStream
///
///          Clang's parser then consumes the injected stream instead of
///          lexing the (garbage-as-C++) .k buffer.
///
///   Why the filler indirection: the Preprocessor exists only inside
///   ExecuteAction, but emitters must never import clang. Backend
///   implements TokenFiller and drives emitters against the sink; this
///   file is the only place the PP lifetime is visible.
///
///   Import law: clang-touching file #3 of 3 (Backend, TokenSink, this).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "clang/CodeGen/CodeGenAction.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "clang/Lex/PreprocessorOptions.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/ClangSemaAgree.hh"
ffi "c++" import "Native/ClangFloat128.hh"
ffi "c++" import "Native/ClangHeaderDefs.hh"
ffi "c++" import "Native/ClangCNoUnwind.hh"
ffi "c++" import "Native/ClangLineScan.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "utility"

import AST::Context::ASTContext::ASTContext
import Codegen::Backend::SemaAgreeReport::{
    AgreeFinding,
    AgreeNote,
    agree_repaired_outcome,
}
import Codegen::Sink::TokenSink::{
    AgreeSite,
    TokenSink,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Interop::Clang::ClangInstance::watch_time_macros
import Interop::Clang::ClangLocMap::ClangLocMap
import Location::SourceLocation::SourceLocation
import Location::SourceManager::FileID
import Location::SourceRange::SourceRange
import Memory::ArenaAllocator::ArenaAllocator
import Native::ClangTime::{
    ktime_clang_mark_fill_begin,
    ktime_clang_mark_fill_end,
}
import Support::NullAddr::unset_ptr
import Support::TimeReport::TimeRegion

pub class TokenFiller {
    fn TokenFiller(self) = default

    // Polymorphic base whose destructor owns nothing; moving it is memberwise.
    @move fn TokenFiller(self, other: Self) = default

    virtual fn op finally(self) { }
    virtual fn fill(self, sink: *TokenSink) -> bool {
        return false // abstract; Backend overrides
    }

    /// Whether the TU may define the strong external definitions written in
    /// Kairo file `kfid` (a header file, or u32::MAX for a file Kairo does
    /// not know): false for a file of a header set the TU does not import
    /// (Native/ClangHeaderDefs.hh).
    virtual fn defines_from(self, kfid: FileID) -> bool {
        return true
    }
}

/// What one codegen run writes: clang's backend action, picked by which
/// CodeGenAction subclass runs. `--emit` asks for any set of these; each is
/// one ExecuteAction over the same injected stream.
pub enum EmitKind derives u8 {
    Obj = 0, ///< `.o`  (EmitObjAction)
    Asm,     ///< `.s`  (EmitAssemblyAction)
    LLVMIR,  ///< `.ll` (EmitLLVMAction)
    LLVMBC,  ///< `.bc` (EmitBCAction)
}

/// What the Sema agreement pass compares and where it walks, as words for
/// the object key: an object stored with no findings says so only for the
/// checks of the compiler that stored it, and a release build's key holds
/// nothing else that tells two compilers of one version apart. A check
/// that is added, or a parse that starts being walked, adds a word.
pub fn sema_agree_checks() -> string {
    return "callee adl pch ident"
}

/// Whether the Sema agreement pass reports what it finds (I012W) under
/// -fsema-agreement's value `want` (1 on, 0 off, -1 not given) and
/// --test-sema-agreement-quiet's `quiet`: asked for it reports; not
/// asked, it reports when the compiler's build does so unasked
/// (kairo::sema_agree_reports_unasked) and `quiet` does not say otherwise.
pub fn sema_agree_reports(want: i32, quiet: bool) -> bool {
    return want == 1 || want != 0 && !quiet && kairo::sema_agree_reports_unasked()
}

/// Adds `sink`'s records (EmitSink::agree_call, agree_alt, agree_ident) to `t` in
/// order, as the walk reads them. After the sink's finish(), when a
/// token's location is final, and before clang lexes it. A parse of
/// several sinks (the interface PCH's) adds each in turn: record
/// `t->call_count()` before the call is the sink's first.
pub fn agree_fill_from(t: unsafe *kairo::SemaAgreeTable, sink: *TokenSink) {
    var base = t->call_count() as u32
    for var i: usize = 0; i < sink->agree_sites.size(); ++i {
        var s        = sink->agree_sites[i]
        var len: u32 = 0
        if s.decl.is_valid() {
            len = s.decl.size() as u32
        }

        t->add(
            sink->token_raw_loc(s.tok as usize),
            sink->clang_raw_loc(s.name.start),
            sink->clang_raw_loc(s.decl.start),
            len,
            s.adl,
        )
    }

    for var i: usize = 0; i < sink->agree_alts.size(); ++i {
        var a = sink->agree_alts[i]
        t->add_alt(base + a.site, sink->clang_raw_loc(a.name.start))
    }

    for var i: usize = 0; i < sink->agree_ids.size(); ++i {
        t->add_ident(
            base + sink->agree_ids[i].site,
            kairo::std::to_std_string(sink->agree_ids[i].name),
            sink->agree_ids[i].ord,
            sink->agree_ids[i].n,
        )
    }
}

/// The INFO line that gives the counts of `t`'s walk over `what` (a
/// TU's file, or the interface PCH).
pub fn agree_log_counts(t: unsafe *kairo::SemaAgreeTable, const what: string) {
    kairo::Logger::info(
        kairo::Logger::Stage::Driver,
        f"sema agreement: {t->call_count()} calls recorded, {t->seen} joined, {t->agreed} agreed ({t->agreed_inside} by range), {t->dependent} dependent, {t->by_instance} chosen per instance, {t->unchecked} unchecked, {t->unrecorded} unrecorded, {t->adl_clang} found by ADL ({t->adl_sema} by Sema too), {t->finding_count()} disagreed in {what}",
    )
}

/// Finding `i` of `t`'s walk as it is reported, `s` being the record
/// of its call. `ctx` spells the name of the declaration Sema chose;
/// `locmap` is the parse's, for where clang's callee is written.
pub fn agree_finding(t:       unsafe *kairo::SemaAgreeTable,
                     i:       usize,
                     const s: AgreeSite,
                     ctx:     *ASTContext,
                     locmap:  unsafe *ClangLocMap) -> AgreeFinding {
    var cn = kairo::std::from_std_string<string>(t->finding_clang_name(i))
    // A macro-made function's name token spells the whole invocation; the
    // record's identity has the function's own name.
    var kn = kairo::std::from_std_string<string>(
        t->ident_name(t->finding_call(i)),
    )

    if kn.is_empty() && s.name.is_valid() {
        kn = ctx->get_spelling(s.name)
    } else if kn.is_empty() {
        kn = "<unnamed>"
    }

    var how = "found by argument-dependent lookup; "
    if !t->finding_adl(i) {
        how = ""
    }

    var why     = t->finding_why(i)
    var outcome = agree_repaired_outcome()
    if why == 1 {
        outcome = "left as clang resolved it (-fno-sema-agreement-repair)"
    } else if why == 2 {
        outcome = "left as clang resolved it: the declaration Kairo chose has no counterpart clang can call here"
    } else if why == 3 {
        outcome = "left as clang resolved it: the two declarations have different types, so the argument conversions would change"
    } else if why == 4 {
        outcome = "left as clang resolved it: the two declarations are of different kinds"
    } else if why == 5 {
        outcome = "left as clang resolved it: the call does not name its callee in a form that can be re-pointed"
    } else if why == 7 {
        outcome = "left as clang resolved it: Kairo's declaration is searched for at most 8 times per file"
    }

    var f = AgreeFinding{}
    f.at = s.at
    f.msg = f"internal: clang resolved this call to '{cn}', but Kairo's Sema chose '{kn}'; this is a compiler bug, please report it with the source that triggered it"
    f.label = how + outcome
    if t->finding_lookup(i) {
        // The two reached one declaration, by different lookups.
        f.kind = "adl"
        f.msg = f"internal: clang found '{cn}' for this call by argument-dependent lookup, but Kairo's Sema found '{kn}' by its name alone; this is a compiler bug, please report it with the source that triggered it"
        f.label = "the call is written unqualified, so the function it reaches follows the namespaces of its arguments' types"
        if s.name.is_valid() {
            f.notes.push(
                AgreeNote { at: s.name, labelled: true, text: "both reached this declaration" },
            )
        }

        return f
    }

    if s.name.is_valid() {
        f.notes.push(
            AgreeNote { at: s.name, labelled: true, text: "Kairo's Sema chose this declaration" },
        )
    } else if s.decl.is_valid() {
        f.notes.push(
            AgreeNote {
                at:       SourceRange::single(s.decl.start),
                labelled: false,
                text:     "Kairo's Sema chose this declaration",
            },
        )
    }

    var cl = locmap->to_kairo(
        clang::SourceLocation::getFromRawEncoding(t->finding_clang_at(i)),
    )

    if cl.is_valid() {
        f.notes.push(
            AgreeNote {
                at:       SourceRange::from_bounds(cl, t->finding_clang_len(i)),
                labelled: true,
                text:     "clang resolved the call to this declaration",
            },
        )
    }

    return f
}

/// The token injection every Kairo codegen action runs after its
/// base BeginSourceFileAction (steps 2-6 above). Separate from the
/// actions because clang picks the backend output by SUBCLASS
/// (CodeGenAction's constructor takes it, and Kairo cannot pass a base
/// constructor argument), so there is one action per EmitKind and
/// this is what they share.
pub class KairoInject {
    pub var filler: *TokenFiller        = unset_ptr<TokenFiller>() ///< wired by Backend pre-ExecuteAction
    pub var locmap: unsafe *ClangLocMap ///< rebound in-action; THE registration point
    pub var kfid:   FileID ///< Kairo fid of the TU being emitted
    pub var ksize:  u32                 = 0 ///< byte size of the Kairo file
    pub var arena:  *ArenaAllocator     = unset_ptr<ArenaAllocator>() ///< donor for the sink's lists (TU node arena)
    pub var sink:   *TokenSink?         = null ///< owned; alive past ExecuteAction (arena text!)
    pub var filled: bool                = false ///< fill() result, readable post-run
    /// The Sema agreement pass's table for this run (Native/ClangSemaAgree.hh),
    /// or null when the pass is off. Owned. The fill's records go into it
    /// once the sink's locations are final; the walk reads it as clang
    /// parses; agree_report reads what the walk found.
    pub var agree: unsafe *kairo::SemaAgreeTable = &null
    /// The TU's own preprocessor expanded __DATE__, __TIME__ or
    /// __TIMESTAMP__ (TimeMacroWatch): a header it includes as text, an
    /// -include file. Readable post-run.
    pub var saw_time: bool = false
    /// A line object's record of the header code it would run at load
    /// (Native/ClangLineScan.hh), or null for every other TU. Not owned.
    pub var line_scan: unsafe *kairo::LineLoadFindings = &null

    fn begin(self, @inout ci: clang::CompilerInstance) -> bool {
        watch_time_macros(&ci, &self.saw_time, null)
        // The fill's bounds, for --time-passes: what clang spends before it
        // is the TU's setup, what it spends after it up to ParseAST is the
        // PCH load (Native/ClangTime.k). No-ops with timing off.
        ktime_clang_mark_fill_begin()
        var *pp  = &ci.getPreprocessor()
        var *csm = &ci.getSourceManager()

        // THE registration point: the only one in the compiler.
        //
        // FileIDs minted before ExecuteAction are DEAD: FrontendAction::
        // BeginSourceFile calls SourceManager::clearIDTables() on the SM-reuse
        // path, which resets NextLocalOffset and re-seeds the SLoc tables. So
        // every Kairo fid is registered HERE, inside the action window, as one
        // contiguous FileID block. FileManager::FileInfos survives
        // clearIDTables, so this is ContentCache hits, not re-reads.
        //
        // rebind() maps ALL fids, not just this TU's. Kairo loads fids during
        // index and parse (imports, and C++ headers it needs to query), so the
        // set is only final after preprocess, and clang must be able to
        // translate a loc in any of them, not just the one being emitted.
        // Correctness here rests on the contiguity ICE inside rebind(), which
        // is O(1) per fid and always on. The exhaustive round-trip lives in
        // ClangLocMap's Test block, where the adversarial cases (clearIDTables
        // mid-flight, post-block FileIDs, virtual fids) can actually be
        // constructed: a user's source files will never produce them.
        if self.locmap == &null {
            kairo::std::ice_fail("KairoInject: no ClangLocMap wired")
        }

        {
            var _tr = TimeRegion("Rebind")
            if !self.locmap->rebind(unsafe &ci) {
                return false
            }
        }

        // This TU's fid is the block base plus its Kairo fid. Nothing here
        // caches the clang FileID beyond this action   the map owns it.
        var live_cfid = self.locmap->clang_fid_of(self.kfid)
        if !live_cfid.isValid() {
            return false
        }

        // The sink translates every location through the map, not a per-file
        // delta: preamble tokens borrow spans from OTHER registered fids.
        self.sink = @create TokenSink(
            unsafe &*pp,
            unsafe &*csm,
            self.locmap,
            live_cfid,
            self.kfid,
            self.ksize,
            self.arena,
        )

        self.sink->agree_on = self.agree != &null
        self.sink->keep_lines(unsafe &ci)
        // fill() runs on whichever worker runs this TU, beside other TUs'
        // fills: it reads the shared AST and writes only this TU's own
        // state (Compiler/Spec/Codegen.md, "Parallel codegen").
        self.filled = self.filler->fill(self.sink)
        if !self.filled {
            return false
        }

        // Handing the filled stream to the preprocessor: its own row, so the
        // TU's time between the fill and the PCH load is not untraced.
        var _td = TimeRegion("TokenDrain")

        // The system headers the stream needs (TokenSink::system_header),
        // entered ahead of it as a header set's textual includes are. Both
        // routes, because clang reads only one: without a PCH the predefines
        // buffer was built from PreprocessorOptions::Includes before this
        // action began, so the line is appended to it; with one, the PCH
        // reader rebuilds the predefines from Includes after this point and
        // drops an append. Backend::run restores Includes after the run.
        var *ppo = &ci.getPreprocessorOpts()
        for var i: usize = 0; i < self.sink->system_headers.size(); ++i {
            var h = self.sink->system_headers[i].copy()
            ppo->Includes.push_back(kairo::std::to_std_string(h))
            var pre  = kairo::std::to_std_string(pp->getPredefines())
            var line = "#include <" + h + ">\n"
            pre.append(kairo::std::to_std_string(line))
            pp->setPredefines(pre)
        }

        self.sink->finish()
        self._agree_fill()
        unwrap!(self.sink)->drain_into_pp()
        ktime_clang_mark_fill_end()
        return true
    }

    /// Turns the Sema agreement pass on for this run unless `want` is 0
    /// (-fno-sema-agreement). Whether its findings are reported is the
    /// driver's call (sema_agree_reports), made over every TU's findings.
    /// Before ExecuteAction: the action's consumer takes the table when
    /// clang creates it.
    fn agree_start(self, want: i32, repair: bool, count_unrecorded: bool) {
        if want == 0 {
            return
        }

        if self.agree == &null {
            self.agree = @cxx::new kairo::SemaAgreeTable()
        }

        self.agree->repair           = repair
        self.agree->count_unrecorded = count_unrecorded
    }

    /// The sink's records as the walk reads them: a token's location is
    /// final now that finish() has run, and before clang lexes it.
    priv fn _agree_fill(self) {
        if self.agree == &null {
            return
        }

        self.agree->block_base = self.locmap->block_base()
        self.agree->block_n    = self.locmap->mapped_count() as u32
        agree_fill_from(self.agree, unwrap!(self.sink))
    }

    /// What the walk found, as `out`: one AgreeFinding per disagreement,
    /// reported (I012W) by the driver once every TU has run. `path` names
    /// the TU in the INFO line that gives the walk's counts.
    fn agree_report(self, ctx: *ASTContext, const path: string, @inout out: [AgreeFinding]) {
        if self.agree == &null || self.sink == &null {
            return
        }

        var unsafe *t = self.agree
        agree_log_counts(t, path)
        var n = t->finding_count()
        for var i: usize = 0; i < n; ++i {
            var ci = t->finding_call(i) as usize
            if ci >= self.sink->agree_sites.size() {
                continue
            }

            out.push(
                agree_finding(
                    t,
                    i,
                    self.sink->agree_sites[ci],
                    ctx,
                    self.locmap,
                ),
            )
        }
    }

    fn KairoInject(self) = default

    // Move-only: the destructor destroys `sink`, so a copy would destroy it
    // twice. The source is left with no sink.
    @move fn KairoInject(self, other: Self) {
        self.filler    = other.filler
        self.locmap    = other.locmap
        self.kfid      = other.kfid
        self.ksize     = other.ksize
        self.arena     = other.arena
        self.sink      = other.sink
        self.filled    = other.filled
        self.agree     = other.agree
        self.line_scan = other.line_scan
        other.sink     = &null
        other.agree    = &null
    }

    fn op finally (self) {
        if self.sink != &null {
            @destroy self.sink
            self.sink = &null
        }

        if self.agree != &null {
            @cxx::delete self.agree
            self.agree = &null
        }
    }
}

/// header_defs_wrap's oracle for one run: whether the TU defines what clang
/// file `fid` defines, answered by the filler for the Kairo fid the run's map
/// gives that file. The consumer owns it; the action, which owns `inj`,
/// outlives the consumer.
pub class HeaderDefKeep derives kairo::HeaderDefOracle {
    pub var inj: *KairoInject = unset_ptr<KairoInject>()

    override fn keeps(self, fid: clang::FileID) -> bool {
        return self.inj->filler->defines_from(self.inj->locmap->kairo_fid(fid))
    }
}

/// The oracle for `inj`'s run, as header_defs_wrap takes it.
fn header_defs_keep(inj: *KairoInject) -> cxx::std::unique_ptr<kairo::HeaderDefOracle> {
    var k = cxx::std::make_unique<HeaderDefKeep>()
    k->inj = inj
    return cxx::std::unique_ptr<kairo::HeaderDefOracle>(k.release())
}

/// Clang's CodeGen consumer `inner` for `inj`'s run, behind the filter that
/// keeps another TU's header definitions out of this object
/// (Native/ClangHeaderDefs.hh), the Sema agreement walk, which sees each
/// declaration first (Native/ClangSemaAgree.hh), and in front of both the
/// marker that makes a header's C functions nounwind before any call to
/// them is parsed (Native/ClangCNoUnwind.hh). A line object's scan for
/// header code run at load sees what reaches CodeGen (Native/ClangLineScan.hh).
fn codegen_consumer(inner: cxx::std::unique_ptr<clang::ASTConsumer>,
                    inj:   *KairoInject) -> cxx::std::unique_ptr<clang::ASTConsumer> {
    return kairo::header_c_nounwind_wrap(
        kairo::sema_agree_wrap(
            kairo::header_defs_wrap(
                kairo::line_load_scan_wrap(inner, inj->line_scan),
                header_defs_keep(inj),
            ),
            inj->agree,
        ),
    )
}

/// One action per EmitKind, each a clang CodeGenAction subclass that swaps
/// clang's lexer output for the injected stream. One instance per TU run,
/// stack-scoped in Backend.
pub class KairoEmitObj derives kairo::Float128Action<clang::EmitObjAction> {
    pub var inj: KairoInject
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitObjAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        return self.inj.begin(&ci)
    }

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        return codegen_consumer(
            clang::EmitObjAction::CreateASTConsumer(self, &ci, in_file),
            &self.inj,
        )
    }
}

pub class KairoEmitAsm derives kairo::Float128Action<clang::EmitAssemblyAction> {
    pub var inj: KairoInject
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitAssemblyAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        return self.inj.begin(&ci)
    }

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        return codegen_consumer(
            clang::EmitAssemblyAction::CreateASTConsumer(self, &ci, in_file),
            &self.inj,
        )
    }
}

pub class KairoEmitLLVMIR derives kairo::Float128Action<clang::EmitLLVMAction> {
    pub var inj: KairoInject
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitLLVMAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        return self.inj.begin(&ci)
    }

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        return codegen_consumer(
            clang::EmitLLVMAction::CreateASTConsumer(self, &ci, in_file),
            &self.inj,
        )
    }
}

pub class KairoEmitLLVMBC derives kairo::Float128Action<clang::EmitBCAction> {
    pub var inj: KairoInject
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitBCAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        return self.inj.begin(&ci)
    }

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        return codegen_consumer(
            clang::EmitBCAction::CreateASTConsumer(self, &ci, in_file),
            &self.inj,
        )
    }
}
