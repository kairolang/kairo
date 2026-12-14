/// --- The Kairo Project ------------------- Interop/Clang/CodegenPCH.k --- ///
///
///   CodegenPCH, the one PCH over a TU's header sets, and its writer action.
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
ffi "c++" import "clang/AST/ASTConsumer.h"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/CompilerInvocation.h"
ffi "c++" import "clang/Frontend/FrontendAction.h"
ffi "c++" import "clang/Frontend/FrontendOptions.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "clang/Serialization/ASTWriter.h"
ffi "c++" import "clang/Serialization/PCHContainerOperations.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/VirtualFileSystem.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "Native/ClangCNoUnwind.hh"
ffi "c++" import "memory"
ffi "c++" import "vector"

import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::ClangDiagAdapter::ClangDiagAdapter
import Interop::Clang::ClangBackend::ClangBackend
import Interop::Clang::ClangInstance::{
    add_feature_words,
    begin_and_execute,
    setup_diagnostics,
    setup_target,
    watch_time_macros,
}
import Interop::Clang::HeaderSet::HeaderSet
import Support::TimeReport::TimeRegion

/// Writes CodegenPCH's bytes. A plain prefix parse: nothing walks the
/// AST afterwards, and no instance is kept alive.
pub class CodegenPCHAction derives clang::ASTFrontendAction {
    priv var _buf:  cxx::std::shared_ptr<clang::PCHBuffer>
    priv var _time: *[string]?                             = null ///< CodegenPCH::time_files

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer>
    override fn getTranslationUnitKind(self) -> clang::TranslationUnitKind
}

/// Phase B's one implicit PCH: every header set a TU's emission
/// needs, in one parse.
///
/// clang loads one implicit PCH per TU, so with a PCH per set every set but
/// the first was `#include`d as text by every TU. The first was the TU's
/// own set (for builtin's TUs, the small rt/fmt.h one), so libc++'s
/// <coroutine> (153 files, concept-heavy) was re-parsed by 22 of a
/// hello-sized program's 23 TUs: about 28 of each TU's 30 ms of backend time
/// (measured). A PCH of all of them loads in about 1.5 ms.
///
/// Built from the same text phase B's textual wrappers replay, so it parses
/// what the TUs' textual wrappers parse; a failed build leaves `ok` false and
/// the TUs fall back to the wrappers.
pub class CodegenPCH {
    pub var pch:  cxx::std::shared_ptr<clang::PCHBuffer>
    pub var ok:   bool                                   = false
    pub var path: string
    /// The backend's VFS holds the bytes at `path`. Driver thread only.
    pub var mounted: bool = false
    /// The files a __DATE__, __TIME__ or __TIMESTAMP__ expansion of the
    /// merged parse was spelled or sits in (HeaderSet::time_files): the
    /// sets meet each other's macros here, which no set's own parse saw.
    pub var time_files: [string]
    /// The failed parse's errors, warnings dropped (each set's own parse
    /// reported those). Kept only while `ok` is false: the one report of a
    /// clash between sets that each parsed alone (HeaderSetCache::report_view).
    pub var  diag:  BufferedDiagSink
    priv var _text: string           ///< the injected buffer; must outlive the parse.

    fn CodegenPCH(self) {
        self.pch = cxx::std::make_shared<clang::PCHBuffer>()
    }

    fn op finally (self) {
        self.diag.discard() // nobody asked for the report; dropping it is the answer.
    }

    /// `words`: the feature words the TUs that load it compile with
    /// (HeaderSetCache::codegen_pch), "" for the compile line's level.
    fn build(self, be: *ClangBackend, sets: [const unsafe *HeaderSet;], const words: string) {
        var _t = TimeRegion("CodegenPCHBuild")
        self.ok = false
        if !be->ready() {
            return
        }

        // A failed set already reported its errors; the fallback replays it.
        for var i: usize = 0; i < sets.size(); ++i {
            if !sets[i]->ok {
                return
            }
        }

        var fp_open:  [string]
        var fp_close: [string]
        be->header_fp_pragmas(&fp_open, &fp_close)
        var text = ""
        for *l in fp_open {
            text += *l
            text += "\n"
        }

        text += CodegenPCH::llvm_dump_prologue()
        for var i: usize = 0; i < sets.size(); ++i {
            text += sets[i]->replay_lines()
        }

        for *l in fp_close {
            text += *l
            text += "\n"
        }

        self._text = text

        // A COPY of the backend's invocation, as for every phase-A set: the
        // PCH reader rejects one whose options differ from the TU's.
        var inv = cxx::std::make_shared<clang::CompilerInvocation>(
            *be->invocation(),
        )

        add_feature_words(inv.get(), words)
        var buf = llvm::MemoryBuffer::getMemBuffer(
            kairo::sref(self._text),
            kairo::sref(r"<kairo-codegen-hdrs>"),
            false,
        )

        var *fe = &inv->getFrontendOpts()
        fe->Inputs.clear()
        fe->Inputs.push_back(
            clang::FrontendInputFile(
                buf->getMemBufferRef(),
                clang::InputKind(clang::Language::CXX),
            ),
        )

        fe->DisableFree = 0                         // nothing outlives the parse.
        inv->getPreprocessorOpts().Includes.clear() // the buffer IS the includes.
        // -fpch-instantiate-templates: perform the headers' pending implicit
        // instantiations HERE, once, and store them in the PCH. Without it
        // every TU loading the PCH performed them all again at its end
        // (PerformPendingInstantiations): std::format, clang's DenseMaps,
        // and so on: 659 s of the 794 s clang frontend time over the self-host
        // graph's 316 TUs. A Benign LangOpt: the TUs' own invocations
        // need not match it for the PCH to load.
        inv->getLangOpts().PCHInstantiateTemplates = 1

        // No fid table: the merged parse mints its own clang FileIDs, so the
        // adapter maps each header by path (ClangDiagAdapter::_kfid_of).
        var unsafe *a = kairo::std::create<ClangDiagAdapter>()
        a->sink = &self.diag
        a->ksm  = be->ksm()
        a->BeginSourceFile(be->invocation()->getLangOpts(), &null)

        var unsafe *ci = @cxx::new clang::CompilerInstance(inv)
        var        ok  = self._parse(ci, be, a, fe->Inputs[0])
        @cxx::delete ci
        a->EndSourceFile()
        a->finish()
        kairo::std::destroy(a)
        if ok {
            self.diag.discard()
        }

        self.ok = ok
        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"CodegenPCH: {sets.size()} set(s), level '{words}', {self.pch->Data.size()} bytes, ok={self.ok}",
        )
    }

    /// Without NDEBUG, LLVM's Compiler.h makes LLVM_DUMP_METHOD `noinline
    /// used retain`, and `used` puts every dump() that clang's headers
    /// define inline into this PCH's always-emitted set: ASTReader hands
    /// them to every TU's CodeGen, which IRGens and retains a copy in each
    /// object (12.4 s of the debug self-build's codegen CPU). A build
    /// that defines the C++ macro KAIRO_LLVM_DUMP_UNUSED (build.py's debug
    /// profile) gets plain `noinline` instead, NDEBUG's spelling, without
    /// NDEBUG itself: clang's inline asserts stay on. Compiler.h's include
    /// guard keeps the headers below from restoring the macro, and a -D
    /// could not do it, as Compiler.h defines it unconditionally. The cost
    /// is that a dump() is emitted only where something calls it, so a
    /// debugger may not find it. Any other build gets nothing here.
    static fn llvm_dump_prologue() -> string {
        return "#if defined(KAIRO_LLVM_DUMP_UNUSED) && __has_include(<llvm/Support/Compiler.h>)\n" + "#include <llvm/Support/Compiler.h>\n" + "#undef LLVM_DUMP_METHOD\n" + "#define LLVM_DUMP_METHOD LLVM_ATTRIBUTE_NOINLINE\n" + "#endif\n"
    }

    /// An error a set's own parse also hits is that set's to report, and it
    /// has: `diag` matters only when every set parsed alone and the merged
    /// text still fails, which is a clash between sets.
    priv fn _parse(self,
                   ci:    unsafe *clang::CompilerInstance,
                   be:    *ClangBackend,
                   a:     unsafe *ClangDiagAdapter,
                   input: clang::FrontendInputFile) -> bool {
        if !setup_diagnostics(ci, be->vfs(), a, false) {
            return false
        }

        ci->getDiagnostics().setIgnoreAllWarnings(true)

        if !setup_target(ci) {
            return false
        }

        var act = CodegenPCHAction()
        act._buf  = self.pch
        act._time = &self.time_files
        var began = false
        var ran   = begin_and_execute(&act, ci, input, &began)
        if !began {
            return false
        }

        var errors = ci->getDiagnostics().getNumErrors()
        act.EndSourceFile()
        return ran && errors == 0 && self.pch->IsComplete
    }
}

override fn CodegenPCHAction::CreateASTConsumer(self,
                                                @inout ci: clang::CompilerInstance,
                                                in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
    // before the parse: the consumer is made inside BeginSourceFile
    watch_time_macros(&ci, null, self._time)
    // Same generator and arguments as HeaderSetAction's (ASTWriter.h:1015),
    // behind the marker that makes the headers' C functions nounwind: the
    // attribute is written into the PCH every codegen TU loads.
    var gen = cxx::std::unique_ptr<clang::ASTConsumer>(
        cxx::std::make_unique<clang::PCHGenerator>(
            ci.getPreprocessor(),
            ci.getModuleCache(),
            llvm::StringRef(r"<kairo-codegen-hdrs>.pch"),
            llvm::StringRef(r""),
            self._buf,
            ci.getCodeGenOpts(),
            ci.getFrontendOpts().ModuleFileExtensions,
            false,
            false,
        ),
    )

    return kairo::header_c_nounwind_wrap(gen)
}

override fn CodegenPCHAction::getTranslationUnitKind(self) -> clang::TranslationUnitKind {
    return clang::TU_Prefix
}
