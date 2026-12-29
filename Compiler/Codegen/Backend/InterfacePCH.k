/// --- The Kairo Project --------------- Codegen/Backend/InterfacePCH.k --- ///
///
/// The program's interface PCH: every module's declarations and
/// template / inline bodies, parsed once, chained on the merged
/// header PCH. Every TU of the build loads it and emits only what
/// its own object defines.
///
///   Why (Compiler/Spec/Codegen.md#the-interface-pch): a TU's stream was
///   its whole preamble, every declaration it reaches, own and foreign,
///   plus every foreign template and inline body visible to it, and its own
///   bodies last. Over the compiler's own 316 TUs that was 38 M tokens for
///   10 MB of source, 90 % of them interface that clang parsed again in
///   every TU that imports it.
///
///   The stream is the kcc include model (IncludeEmitter) run over every TU
///   of the build: one Preamble plan per TU, each entry and body admitted
///   once (IncludedDecls), so the result is the union of what the TUs used
///   to write, in an order each plan already made valid. A TU then prunes
///   its own plan by the same keys (IncludedDecls::has) and its bodies by
///   the same set (EmitIR::pch_bodies); what is left is its tier 3, the
///   bodies only its object defines, and the dynamically initialized
///   static definitions of its records, which the PCH leaves out
///   (InterfaceEmitter::pch_stream).
///
///   A Backend/ file because it imports emitters (see CodegenBackend.k's
///   import rule).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/CompilerInvocation.h"
ffi "c++" import "clang/Frontend/FrontendAction.h"
ffi "c++" import "clang/Frontend/FrontendOptions.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "clang/Lex/PreprocessorOptions.h"
ffi "c++" import "clang/Lex/Token.h"
ffi "c++" import "clang/Serialization/ASTWriter.h"
ffi "c++" import "clang/Serialization/PCHContainerOperations.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/VirtualFileSystem.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/TokenArray.hh"
ffi "c++" import "Native/ClangSemaAgree.hh"
ffi "c++" import "memory"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::InstantiationRegistry
import Codegen::Backend::CodegenAction::{
    agree_fill_from,
    agree_finding,
    agree_log_counts,
    append_system_headers,
}
import Codegen::Backend::IncludeEmitter::{
    IncludeEmitter,
    IncludedDecls,
}
import Codegen::Backend::SemaAgreeReport::AgreeFinding
import Codegen::Plan::EmitPlan::EmitPlan
import Codegen::Sink::TokenSink::{
    AgreeSite,
    StreamPlaces,
    TokenSink,
}
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::ClangDiagAdapter::ClangDiagAdapter
import Interop::Clang::ClangBackend::{
    ClangBackend,
    CodegenMounts,
}
import Interop::Clang::ClangInstance::{
    begin_and_execute,
    setup_diagnostics,
    setup_target,
}
import Interop::Clang::ClangLocMap::ClangLocMap
import Interop::Clang::CodegenPCH::CodegenPCH
import Location::SourceManager::FileID
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Support::NullAddr::is_null_addr
import Support::TimeReport::TimeRegion
import std

/// Writes InterfacePCH's bytes: a prefix parse of the injected
/// stream (InterfacePCH::inject), as CodegenPCHAction is of the
/// headers' text.
pub class InterfacePCHAction derives clang::ASTFrontendAction {
    priv var _buf:  cxx::std::shared_ptr<clang::PCHBuffer>
    pub var  owner: *InterfacePCH?                         = null

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer>
    override fn getTranslationUnitKind(self) -> clang::TranslationUnitKind
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool
}

/// One build's interface PCH and the keys of what it holds.
///
/// Built on the driver thread after CodegenRun::mount and before the
/// fan-out; read-only from then on, by every worker (`seen` is only ever
/// probed: has(), body_set()). A failed build leaves `ok` false and every TU
/// writes its whole stream as before, so a clang error in Kairo's C++ is
/// still reported by the TU that owns it.
pub class InterfacePCH {
    pub var pch:     cxx::std::shared_ptr<clang::PCHBuffer>
    pub var ok:      bool                                   = false
    pub var path:    string
    pub var mounted: bool                                   = false
    /// What the stream wrote, by IncludedDecls' keys.
    pub var seen: IncludedDecls
    /// The stream's size, for -v.
    pub var tokens: usize = 0
    /// The Sema agreement pass's table for the PCH's parse
    /// (Native/ClangSemaAgree.hh), or null when the pass is off
    /// (agree_start). Owned. A body the PCH holds is parsed here and by no
    /// TU, so this is the one walk of its calls.
    pub var agree: unsafe *kairo::SemaAgreeTable = &null
    /// What that walk found, for a build that is `ok`. The driver hands
    /// each to the TU whose file holds the call.
    pub var agree_found: [AgreeFinding]
    /// The table's records on the Kairo side, in its order, and for each
    /// the index of the TU whose stream wrote it.
    priv var _agree_sites: [AgreeSite]
    priv var _agree_tu:    [u32]
    /// What the build's clang said, in Kairo terms. Drained only on
    /// request (--verbose): the TUs report the same errors.
    pub var diag: BufferedDiagSink

    priv var _ctxs:   [*ASTContext]
    priv var _fids:   [FileID]
    priv var _ksizes: [u32]
    priv var _plans:  [*EmitPlan]
    priv var _psym:   *PreprocessorSymbolTable? = null
    priv var _insts:  *InstantiationRegistry?   = null
    priv var _locmap: unsafe *ClangLocMap       = &null
    /// The sinks own what their tokens' locations and literals point into:
    /// alive until the parse is over.
    priv var _keep:  [*TokenSink]
    priv var _lines: [string]

    pub fn InterfacePCH(self) {
        self.pch = cxx::std::make_shared<clang::PCHBuffer>()
    }

    fn op finally(self) {
        self._free_sinks()
        if self.agree != &null {
            @cxx::delete self.agree
            self.agree = &null
        }
    }

    /// Turns the Sema agreement pass on for the PCH's parse: before
    /// build(). `repair` and `count_unrecorded` as KairoInject::agree_start.
    pub fn agree_start(self, repair: bool, count_unrecorded: bool) {
        if self.agree == &null {
            self.agree = @cxx::new kairo::SemaAgreeTable()
        }

        self.agree->repair           = repair
        self.agree->count_unrecorded = count_unrecorded
    }

    priv fn _free_sinks(self) {
        for var i: usize = 0; i < self._keep.size(); ++i {
            if !is_null_addr(self._keep[i]) {
                // A stream that failed never reached inject()'s copy.
                self._keep[i]->release_tokens()
                @destroy self._keep[i]
            }
        }

        self._keep.clear()
    }

    /// One TU of the build, in the order its stream joins the PCH's, with
    /// its Preamble plan already run (or null to plan in the stream): plans
    /// are most of the stream's own cost and need nothing serial, so the
    /// driver runs them on the pool first and the TU's compile reuses them.
    pub fn add(self, ctx: *ASTContext, fid: FileID, ksize: u32, plan: *EmitPlan?) {
        self._ctxs.push(ctx)
        self._fids.push(fid)
        self._ksizes.push(ksize)
        self._plans.push(unwrap!(plan))
    }

    /// builds the PCH over every add()ed TU.
    ///
    /// ### Parameters
    /// - `header`: the merged header PCH (CodegenPCH), or null: the
    ///   interface PCH chains on it, so a TU still loads one
    ///   implicit PCH.
    /// - `mounts`: what the build's VFS holds (CodegenRun::mount), the
    ///   header PCH among it.
    pub fn build(self,
                 be:     *ClangBackend,
                 header: *CodegenPCH?,
                 mounts: *CodegenMounts,
                 psym:   *PreprocessorSymbolTable,
                 insts:  *InstantiationRegistry) {
        var _t = TimeRegion("InterfacePCHBuild")
        self.ok = false
        if !be->ready() || self._ctxs.size() == 0 {
            return
        }

        self._psym  = psym
        self._insts = insts

        // A COPY of the backend's invocation, as for the header PCH: the
        // PCH reader rejects one whose options differ from the TU's.
        var inv = cxx::std::make_shared<clang::CompilerInvocation>(
            *be->invocation(),
        )

        var empty = llvm::MemoryBuffer::getMemBuffer(
            llvm::StringRef(r"", 0),
            kairo::sref(r"<injected>"),
            false,
        )

        var *fe = &inv->getFrontendOpts()
        fe->Inputs.clear()
        fe->Inputs.push_back(
            clang::FrontendInputFile(
                empty->getMemBufferRef(),
                clang::InputKind(clang::Language::CXX),
            ),
        )

        fe->DisableFree = 0
        var *ppo = &inv->getPreprocessorOpts()
        ppo->Includes.clear()
        if header != &null && header->ok {
            ppo->ImplicitPCHInclude = kairo::std::to_std_string(header->path)
        }

        // The pending implicit instantiations of the modules' inline and
        // template bodies, performed here once (CodegenPCH::build says why).
        inv->getLangOpts().PCHInstantiateTemplates = 1

        var unsafe *ci = @cxx::new clang::CompilerInstance(inv)
        // Destroyed after `ci`, which borrows both.
        var locmap = ClangLocMap(be->ksm())
        self._locmap = unsafe &locmap
        var unsafe *a = kairo::std::create<ClangDiagAdapter>()
        finally {
            kairo::std::destroy(a)
        }

        a->sink      = &self.diag
        a->ksm       = be->ksm()
        a->kfid      = self._fids[0]
        a->locmap    = self._locmap
        a->lib_roots = be->library_dirs()
        a->BeginSourceFile(be->invocation()->getLangOpts(), &null)

        var ok = self._parse(ci, be, mounts, a, fe->Inputs[0])
        // While the map of this parse lives. A build that failed has no
        // findings: every TU then parses, and walks, its whole stream.
        if ok && self.agree != &null {
            var n = self.agree->finding_count()
            for var i: usize = 0; i < n; ++i {
                var site = self.agree->finding_call(i) as usize
                if site >= self._agree_sites.size() {
                    continue
                }

                self.agree_found.push(
                    agree_finding(
                        self.agree,
                        i,
                        self._agree_sites[site],
                        self._ctxs[self._agree_tu[site] as usize],
                        self._locmap,
                    ),
                )
            }
        }

        @cxx::delete ci
        a->EndSourceFile()
        a->finish()
        self._locmap = &null
        self._free_sinks()
        self.ok = ok
    }

    /// Says what was built, and what the agreement walk counted. The driver's
    /// to call, once it has waited: a pool worker's line would stand anywhere
    /// among those of the keys
    pub fn log_built(self) {
        if self.ok && self.agree != &null {
            agree_log_counts(self.agree, f"the interface PCH {self.path}")
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"InterfacePCH: {self._ctxs.size()} TU(s), {self.tokens} tokens, {self.pch->Data.size()} bytes, ok={self.ok}",
        )
    }

    priv fn _parse(self,
                   ci:     unsafe *clang::CompilerInstance,
                   be:     *ClangBackend,
                   mounts: *CodegenMounts,
                   a:      unsafe *ClangDiagAdapter,
                   input:  clang::FrontendInputFile) -> bool {
        if !setup_diagnostics(ci, be->codegen_vfs(mounts), a, false) {
            return false
        }

        ci->setVerboseOutputStream(&llvm::nulls())
        if !setup_target(ci) {
            return false
        }

        var act = InterfacePCHAction()
        act._buf  = self.pch
        act.owner = &self
        var began = false
        var ran   = begin_and_execute(&act, ci, input, &began)
        if !began {
            return false
        }

        var errors = ci->getDiagnostics().getNumErrors()
        act.EndSourceFile()
        return ran && errors == 0 && self.pch->IsComplete
    }

    /// The stream, entered from the action's BeginSourceFileAction: every
    /// Kairo fid registered in this SourceManager (the one rebind of the
    /// build), then each TU's interface through IncludeEmitter in program
    /// mode, one shared `seen`, then eof.
    fn inject(self, @inout ci: clang::CompilerInstance) -> bool {
        var _t = TimeRegion("InterfaceEmit")
        if !self._locmap->rebind(unsafe &ci) {
            return false
        }

        var places = StreamPlaces()
        for var i: usize = 0; i < self._ctxs.size(); ++i {
            var em = IncludeEmitter()
            if self.agree != &null {
                em.agree = &places
            }

            if !em.emit(
                unsafe &ci,
                self._locmap,
                self._ctxs[i],
                self._fids[i],
                self._ksizes[i],
                self._psym,
                self._insts,
                &null, // the sinks' tokens are entered below
                unsafe &self._keep,
                unsafe &self._lines,
                &self.seen,
                true,
                self._plans[i],
            ) {
                kairo::Logger::info(
                    kairo::Logger::Stage::Driver,
                    f"InterfacePCH: stream failed: {em.error}",
                )

                return false
            }
        }

        if self._keep.size() == 0 {
            return false
        }

        // Every sink has finished, so each token's location is final: the
        // records of all of them are one table, in stream order.
        if self.agree != &null {
            self.agree->block_base = self._locmap->block_base()
            self.agree->block_n    = self._locmap->mapped_count() as u32
            for var i: usize = 0; i < self._keep.size(); ++i {
                var *s = self._keep[i]
                agree_fill_from(self.agree, s)
                for var k: usize = 0; k < s->agree_sites.size(); ++k {
                    self._agree_sites.push(s->agree_sites[k])
                    self._agree_tu.push(i as u32)
                }
            }
        }

        // The system headers the streams asked for (TokenSink::system_header),
        // ahead of them, each once.
        var hdrs: [string]
        for var s: *TokenSink in self._keep {
            for const *h in s->system_headers {
                if !(*h in hdrs) {
                    hdrs.push((*h).copy())
                }
            }
        }

        append_system_headers(&ci, hdrs)

        // The stream's end, on the last TU's last byte as a TU's own is.
        var *last = self._keep[self._keep.size() - 1]
        last->eof()
        var n: usize = 0
        for var s: *TokenSink in self._keep {
            n += s->token_count()
        }

        self.tokens = n
        var arr       = cxx::std::make_unique<kairo::TokenArray>(n)
        var at: usize = 0
        for var s: *TokenSink in self._keep {
            for var i: usize = 0; i < s->token_count(); ++i {
                arr[at] = *s->get_token(i)
                at += 1
            }

            s->release_tokens()
        }

        ci.getPreprocessor().EnterTokenStream(
            std::move(arr),
            n as u32,
            true,
            true,
        )

        return true
    }
}

override fn InterfacePCHAction::CreateASTConsumer(self,
                                                  @inout ci: clang::CompilerInstance,
                                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
    // Same generator and arguments as CodegenPCHAction's (ASTWriter.h:1015),
    // behind the Sema agreement walk: a call it repairs is written to the
    // PCH as repaired.
    return kairo::sema_agree_wrap(
        cxx::std::unique_ptr<clang::ASTConsumer>(
            cxx::std::make_unique<clang::PCHGenerator>(
                ci.getPreprocessor(),
                ci.getModuleCache(),
                llvm::StringRef(r"<kairo-interface>.pch"),
                llvm::StringRef(r""),
                self._buf,
                ci.getCodeGenOpts(),
                ci.getFrontendOpts().ModuleFileExtensions,
                false,
                false,
            ),
        ),
        unwrap!(self.owner)->agree,
    )
}

override fn InterfacePCHAction::getTranslationUnitKind(self) -> clang::TranslationUnitKind {
    return clang::TU_Prefix
}

override fn InterfacePCHAction::BeginSourceFileAction(self,
                                                      @inout ci: clang::CompilerInstance) -> bool {
    if !clang::ASTFrontendAction::BeginSourceFileAction(self, &ci) {
        return false
    }

    return unwrap!(self.owner)->inject(&ci)
}
