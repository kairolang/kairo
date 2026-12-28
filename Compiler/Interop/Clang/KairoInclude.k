/// --- The Kairo Project ----------------- Interop/Clang/KairoInclude.k --- ///
///
///   Serves `#include "foo.k"` in C++ inputs by handing clang its tokens.
///
///   Clang's preprocessor enters foo.k like any header; the fork's
///   FileTokenizer hook (Preprocessor::setFileTokenizer, PPLexerChange.cpp)
///   asks this file for the tokens instead of letting clang lex Kairo source as
///   C++. The tokens are foo.k's interface, emitted by Kairo's own
///   InterfaceEmitter into a TokenSink bound to the HOST's preprocessor, so
///   every identifier is the host's IdentifierInfo and every location is a span
///   in foo.k.
///
///     main.cc --clang cc1 (ClangJobs)--> main.o
///        #include "foo.k" -> hook -> KairoIncludeSource::tokens_for
///     foo.k   --Kairo pipeline-----------> foo.o
///     main.o + foo.o --Link--> app
///
///   The prebuilt-token lexer hands each token to the parser as it is: no macro
///   expansion (a host `#define add` cannot rewrite a Kairo name) and no
///   re-kinding (TokenSink sets keyword kinds itself), and the include pops
///   when the array runs out. An engaged EMPTY array means "no hook" to the
///   fork (Lexer::isPrebuiltTokenLexer), so an include with nothing to declare,
///   or one that failed, yields the sentinel `static_assert(true);` (lexed from
///   a buffer of that text), valid at namespace, class and block scope, and
///   silent under -Wextra-semi and -pedantic (a C host, always an error, gets
///   `;`). A trailing tok::eof would end the WHOLE host TU, so a stream never
///   carries one.
///
///   Where the hook is installed: clang's actions pick their output by
///   SUBCLASS, and Kairo cannot pass a base constructor argument (the same
///   reason as Codegen/Backend/CodegenAction.k), so there is one host action
///   per cc1 action a C/C++ input runs: object, assembly, IR, bitcode,
///   -fsyntax-only, -E and a header's PCH. Each installs the hook in
///   BeginSourceFileAction, after its base made the preprocessor and before any
///   file is entered. Anything else, and every wrapped action
///   (CreateFrontendAction's HLSL, fix-it, symbol-graph and AST-merge
///   adaptors), runs through ExecuteCompilerInvocation without the hook.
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
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticIDs.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "clang/CodeGen/CodeGenAction.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/FrontendActions.h"
ffi "c++" import "clang/Frontend/FrontendOptions.h"
ffi "c++" import "clang/FrontendTool/Utils.h"
ffi "c++" import "clang/Lex/HeaderSearch.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "clang/Lex/PPCallbacks.h"
ffi "c++" import "clang/Lex/Token.h"
ffi "c++" import "clang/AST/ASTConsumer.h"
ffi "c++" import "Native/ClangFloat128.hh"
ffi "c++" import "Native/ClangHostFlags.hh"
ffi "c++" import "Native/ClangSemaAgree.hh"
ffi "c++" import "memory"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "vector"
ffi "c++" import "optional"
ffi "c++" import "Optimize/PassBridge.hh"

import Interop::Clang::ClangInstance::parse_llvm_args
import Interop::Clang::HostInclude::{
    HostIncludeCallbacks,
    HostIncludeCheck,
    kairo_include_buffer,
}
import Optimize::DebugContext::DebugPassContext
import Optimize::EagerBind::eager_bind
import Optimize::KairoPass::PassPoint
import Optimize::PassRegistry::{
    debug_names_pass,
    kairo_pass_runs,
}
import Optimize::SoftFloatCheck::soft_float_check
import Support::Ascii::string_from_ref
import std

/// Where a hook gets a .k file's tokens: the driver, which owns the
/// Kairo build the file is part of (Driver/KairoIncludes.k). Here so
/// Interop never imports Driver or Codegen.
pub class KairoIncludeSource {
    fn KairoIncludeSource(self) = default

    // Polymorphic base whose destructor owns nothing; moving it is memberwise.
    @move fn KairoIncludeSource(self, other: Self) = default

    virtual fn op finally(self) { }
    /// Why the last tokens_for failed, for the error at the include.
    pub var error: string
    /// The Sema agreement pass's table for the host TU being compiled
    /// (Native/ClangSemaAgree.hh), or null: no walk. The source owns it and
    /// adds each stream's records as tokens_for writes the stream; the host
    /// action's consumer walks with it.
    pub var agree: unsafe *kairo::SemaAgreeTable = &null
    /// The `#include` lines the last tokens_for's stream needs (`<new>`,
    /// the modules' ffi headers), which the hook enters ahead of it.
    pub var include_lines: [string]

    /// appends to `out` the interface of the Kairo file at `path`,
    /// which clang entered as `cfid` in `ci`, located in that file.
    /// Called once per file per host TU (the hook marks it
    /// include-once).
    ///
    /// ### Returns
    /// false with `error` set.
    virtual fn tokens_for(self,
                          ci:         unsafe *clang::CompilerInstance,
                          cfid:       clang::FileID,
                          const path: string,
                          out:        unsafe *[clang::Token]) -> bool {
        self.error = "no Kairo build to take it from"
        return false
    }

    /// The host TU is done: everything kept alive for its tokens may go.
    virtual fn end_tu(self) { }

    /// Fills what the debug-info pass renames from (`names` and `ast` of
    /// `ctx`) for a host TU compiled with debug info. A source with no
    /// analysed Kairo build behind it leaves them null.
    virtual fn debug_names(self, ctx: *DebugPassContext) { }
}

/// The table the consumer of a host action walks with, null for none.
fn host_agree_table(source: *KairoIncludeSource?) -> unsafe *kairo::SemaAgreeTable {
    if source == &null {
        return &null
    }

    return source->agree
}

/// One host TU's hook: answers the preprocessor for each .k it enters
/// and owns the token arrays, which the lexer reads through an
/// ArrayRef until the include pops.
pub class KairoIncludeHook {
    pub var source: *KairoIncludeSource? = null
    /// Serve no .k at all: every one entered is the sentinel, with no error
    /// here. For a header set's parse (Interop/Clang/HeaderSet.k), where a
    /// header that includes a .k is a Kairo error the set reports itself
    /// (R070): clang must not read the Kairo text as C++, and an error in
    /// clang's own engine would fail the set and lose the rest of the header.
    pub var refuse: bool = false
    /// Records the includes a host dir supplied in place of a named root
    /// (HostInclude.k), when set and active; the caller reports them.
    pub var  host:     *HostIncludeCheck?              = null
    priv var _ci:      unsafe *clang::CompilerInstance = &null
    priv var _streams: [unsafe *[clang::Token]]                ///< owned
    /// Streams made on a file's first entry and held for its second, from
    /// the header buffer (_enter_headers); by FileEntry UID, parallel. A
    /// taken slot's stream goes null.
    priv var _held_uids: [u32]
    priv var _held:      [unsafe *[clang::Token]]

    fn install(self, @inout ci: clang::CompilerInstance) {
        // An LLVM IR input (.ll/.bc) runs the same codegen actions with no
        // preprocessor at all, and so nothing it could #include.
        if !ci.hasPreprocessor() {
            return
        }

        self._ci = unsafe &ci
        var *me = &self
        ci.getPreprocessor().setFileTokenizer(
            llvm::unique_function<fn (clang::FileID) -> cxx::std::optional<llvm::ArrayRef<clang::Token>>>(
                fn (fid: clang::FileID) |me| -> cxx::std::optional<llvm::ArrayRef<clang::Token>> {
                    return me->tokens(fid)
                },
            ),
        )

        if self.host != &null && self.host->active() {
            var cb = cxx::std::make_unique<HostIncludeCallbacks>()
            cb->check = self.host
            cb->csm   = unsafe &ci.getSourceManager()
            ci.getPreprocessor().addPPCallbacks(
                cxx::std::unique_ptr<clang::PPCallbacks>(cb.release()),
            )
        }
    }

    fn tokens(self, fid: clang::FileID) -> cxx::std::optional<llvm::ArrayRef<clang::Token>> {
        var *csm = &self._ci->getSourceManager()
        // The main file is never ours: `kairo x.k` is a Kairo TU, and a
        // .k given to clang as its input (-x c++ x.k) is the user's call.
        if fid == csm->getMainFileID() {
            return cxx::std::optional<llvm::ArrayRef<clang::Token>>()
        }

        var fe = csm->getFileEntryRefForID(fid)
        if !fe.has_value() {
            return cxx::std::optional<llvm::ArrayRef<clang::Token>>()
        }

        var name = fe->getName()
        if !name.ends_with(kairo::sref(r".k")) {
            return cxx::std::optional<llvm::ArrayRef<clang::Token>>()
        }

        if self.refuse {
            // Once per TU, as below: a header without a guard that includes
            // it twice needs no second stand-in.
            self._ci->getPreprocessor().getHeaderSearchInfo().MarkFileIncludeOnce(
                *fe,
            )

            var unsafe *skip = unsafe (@create Vector<clang::Token>() as unsafe *[clang::Token])
            self._streams.push(skip)
            self._sentinel(skip, fid)
            return KairoIncludeHook::_stream(skip)
        }

        var path = string(
            unsafe ((name.data() as unsafe *const u8) as *const u8),
            name.size(),
        )

        // The second entry, from the header buffer: the stream is ready.
        var uid = (fe->getUID())
        for var i: usize = 0; i < self._held_uids.size(); ++i {
            if self._held_uids[i] != uid || self._held[i] == &null {
                continue
            }

            var unsafe *held = self._held[i]
            self._held[i] = &null
            self._ci->getPreprocessor().getHeaderSearchInfo().MarkFileIncludeOnce(
                *fe,
            )

            return KairoIncludeHook::_stream(held)
        }

        var unsafe *toks = unsafe (@create Vector<clang::Token>() as unsafe *[clang::Token])
        self._streams.push(toks)

        var why    = ""
        var layout = self._layout_flag()
        var c_only = self._c_only_flag()
        if self._ci->getLangOpts().CPlusPlus == 0 {
            why = "a Kairo file can only be included from C++ or Objective-C++"
        } else if self._ci->getLangOpts().CPlusPlus20 == 0 {
            why = "including a Kairo file needs C++20 or later (kairo defaults to --cxx-std=c++23)"
        } else if !layout.is_empty() {
            why = f"the translation unit is compiled with {layout}, which changes the layout of types a Kairo file shares with it; build the C++ files that include a Kairo file without it"
        } else if !c_only.is_empty() {
            why = f"the translation unit is compiled with {c_only}, which applies to C only and has no effect on a C++ file or a Kairo file; build the C++ files that include a Kairo file without it"
        } else if self.source == &null {
            why = "no Kairo build to take it from"
        } else if !self.source->tokens_for(self._ci, fid, path, toks) {
            why = self.source->error.copy()
            toks->clear()
        }

        if !why.is_empty() {
            self._error_at(
                csm->getIncludeLoc(fid),
                f"cannot include '{path}': {why}",
            )
        }

        // A stream that needs headers cannot carry them (a token stream has
        // no line for an #include), so this entry stands down to the
        // sentinel and the headers come from a buffer entered beneath it,
        // which includes them and then this file again.
        if why.is_empty() && !unwrap!(self.source)->include_lines.is_empty() {
            self._held_uids.push(uid)
            self._held.push(toks)
            // Absolute: a quoted include from a buffer has no directory of
            // its own to be relative to.
            var real = fe->getFileEntry().tryGetRealPathName()
            var again = if (!real.empty()) => (string(
                            unsafe ((real.data() as unsafe *const u8) as *const u8),
                            real.size(),
                        ))
                        else => path
            self._enter_headers(fid, again, unwrap!(self.source)->include_lines)
            var unsafe *stand_in = unsafe (@create Vector<clang::Token>() as unsafe *[clang::Token])
            self._streams.push(stand_in)
            self._sentinel(stand_in, fid)
            return KairoIncludeHook::_stream(stand_in)
        }

        // Entered once per TU however often it is included: the stream is
        // declarations and the helpers, which C++ rejects twice.
        self._ci->getPreprocessor().getHeaderSearchInfo().MarkFileIncludeOnce(
            *fe,
        )

        if toks->is_empty() {
            self._sentinel(toks, fid)
        }

        return KairoIncludeHook::_stream(toks)
    }

    /// The driver flag of the host TU that changes how its types are laid
    /// out (clang keeps each as a language option), or "" when it has none.
    /// A Kairo file's types are laid out without it, so the two sides would
    /// disagree on a struct's size or an enum's width.
    priv fn _layout_flag(self) -> string {
        if self._ci->getLangOpts().RTTI == 0 {
            return "-fno-rtti"
        }

        if self._ci->getLangOpts().ShortEnums != 0 {
            return "-fshort-enums"
        }

        if self._ci->getLangOpts().PackStruct != 0 {
            return "-fpack-struct"
        }

        return ""
    }

    /// A flag of the host TU that clang accepts only for C: it does nothing
    /// to this C++ file and nothing to the Kairo file included from it.
    /// Warnings are the one kind clang takes silently for the wrong language.
    priv fn _c_only_flag(self) -> string {
        for var name in ["strict-prototypes", "c++-compat"] {
            if kairo::host_has_warning(self._ci, kairo::sref(name)) {
                return f"-W{name}"
            }
        }

        return ""
    }

    /// `toks` as clang reads it: an empty stream is still ours, so an empty
    /// ArrayRef, never no value.
    priv static fn _stream(toks: unsafe *[clang::Token]) -> cxx::std::optional<llvm::ArrayRef<clang::Token>> {
        if toks->is_empty() {
            return cxx::std::optional<llvm::ArrayRef<clang::Token>>(
                llvm::ArrayRef<clang::Token>(),
            )
        }

        return cxx::std::optional<llvm::ArrayRef<clang::Token>>(
            llvm::ArrayRef<clang::Token>(
                unsafe (unwrap!(toks->data()) as unsafe *const clang::Token),
                toks->size(),
            ),
        )
    }

    /// enters each of `lines`, then `#include "<path>"`, as a
    /// buffer included where `fid` was.
    ///
    /// The hook runs inside EnterSourceFile before `fid`'s lexer is
    /// pushed, so a buffer entered here sits UNDER it: the sentinel this
    /// entry returns is lexed first, then the buffer, whose last include is
    /// this file's second entry. The include-once mark waits for that one.
    priv fn _enter_headers(self, fid: clang::FileID, const path: string, const lines: [string]) {
        var *csm = &self._ci->getSourceManager()
        var text = ""
        for var i: usize = 0; i < lines.size(); ++i {
            text += (lines)[i]
            text += "\n"
        }

        text += "#include \"" + path + "\"\n"
        var buf = llvm::MemoryBuffer::getMemBufferCopy(
            kairo::sref(text),
            llvm::Twine(kairo_include_buffer()),
        )

        var at = csm->getIncludeLoc(fid)
        var bfid = csm->createFileID(
            std::move(buf),
            clang::SrcMgr::C_User,
            0,
            0,
            at,
        )

        self._ci->getPreprocessor().EnterSourceFile(
            bfid,
            clang::ConstSearchDirIterator(&null),
            at,
        )
    }

    /// `static_assert(true);`: see the file header. Lexed from a buffer of
    /// its own text, included where `fid` was, so each token has the bytes
    /// it spells: `-E` prints a token's bytes, and a zero-length one printed
    /// as nothing (`static_asserttrue`).
    priv fn _sentinel(self, toks: unsafe *[clang::Token], fid: clang::FileID) {
        // A C or ObjC host only gets here with the include already an
        // error, and before C23 `static_assert(true)` parses there as an
        // implicit-int declaration, burying that error under two bogus
        // ones. An empty declaration is valid C at every scope it can be.
        var cxx_v = self._ci->getLangOpts().CPlusPlus
        var text  = if (cxx_v != 0) => (" static_assert(true);") else => " ;"
        var *csm  = &self._ci->getSourceManager()
        var buf = llvm::MemoryBuffer::getMemBufferCopy(
            kairo::sref(text),
            llvm::Twine(kairo_include_buffer()),
        )

        var sfid = csm->createFileID(
            std::move(buf),
            clang::SrcMgr::C_User,
            0,
            0,
            csm->getIncludeLoc(fid),
        )

        var at = csm->getLocForStartOfFile(sfid)
        if cxx_v == 0 {
            self._push_punct(
                &*toks,
                clang::tok::semi,
                at.getLocWithOffset(1),
                1,
            )

            return
        }

        var unsafe *pp = unsafe &self._ci->getPreprocessor()
        self._push_kw(&*toks, pp, r"static_assert", at.getLocWithOffset(1), 13)
        self._push_punct(
            &*toks,
            clang::tok::l_paren,
            at.getLocWithOffset(14),
            1,
        )

        self._push_kw(&*toks, pp, r"true", at.getLocWithOffset(15), 4)
        self._push_punct(
            &*toks,
            clang::tok::r_paren,
            at.getLocWithOffset(19),
            1,
        )

        self._push_punct(&*toks, clang::tok::semi, at.getLocWithOffset(20), 1)
    }

    priv fn _push_kw(self,
                     @inout toks:    [clang::Token],
                     pp:             unsafe *clang::Preprocessor,
                     const spelling: string,
                     at:             clang::SourceLocation,
                     len:            u32) {
        var t: clang::Token
        t.startToken()
        var unsafe *ii = pp->getIdentifierInfo(kairo::sref(spelling))
        t.setIdentifierInfo(ii)
        t.setKind(ii->getTokenID())
        t.setLocation(at)
        t.setLength(len)
        t.setFlag(clang::Token::LeadingSpace)
        toks.push(t)
    }

    priv fn _push_punct(self,
                        @inout toks: [clang::Token],
                        k:           clang::tok::TokenKind,
                        at:          clang::SourceLocation,
                        len:         u32) {
        var t: clang::Token
        t.startToken()
        t.setKind(k)
        t.setLocation(at)
        t.setLength(len)
        toks.push(t)
    }

    /// An error in the HOST's engine, so the cc1 fails by its own count.
    priv fn _error_at(self, loc: clang::SourceLocation, const msg: string) {
        var *de = &self._ci->getDiagnostics()
        var id = de->getDiagnosticIDs()->getCustomDiagID(
            clang::DiagnosticIDs::Level::Error,
            kairo::sref(r"%0"),
        )

        var db = de->Report(loc, id)
        db.AddString(kairo::sref(msg))
    }

    fn KairoIncludeHook(self) = default

    // Not transferable: the token-source callback installed in clang captures its address, and a copy would free the same streams twice.
    @copy fn KairoIncludeHook(self, const other: Self) = delete

    fn op finally (self) {
        for var i: usize = 0; i < self._streams.size(); ++i {
            @destroy unsafe (self._streams[i] as *[clang::Token])
        }

        self._streams.clear()
    }
}

/// The name a C/C++ input's LLVM module gets: its path under the
/// -fmacro-prefix-map entries (--remap-path-prefix, -ffile-prefix-map). Clang
/// writes the path as given, and thin LTO names a promoted local after a hash
/// that covers it, so one source in two directories gave other symbol names.
/// As given when the run names no output: clang derives the output's path
/// from it.
fn host_module_name(@inout ci: clang::CompilerInstance, in_file: llvm::StringRef) -> string {
    if ci.getFrontendOpts().OutputFile.empty() {
        return string_from_ref(in_file)
    }

    var buf = llvm::SmallString<256>(in_file)
    ci.getLangOpts().remapPathPrefix(&buf)
    return string_from_ref(buf.str())
}

/// # Host actions: one per cc1 action a C/C++ input runs (see header)

pub class KairoHostObj derives kairo::Float128Action<clang::EmitObjAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitObjAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }

    /// The action's consumer behind the Sema agreement walk of the Kairo
    /// streams this host TU includes (KairoIncludeSource::agree).
    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        var name = host_module_name(&ci, in_file)
        return kairo::sema_agree_wrap(
            clang::EmitObjAction::CreateASTConsumer(
                self,
                &ci,
                kairo::sref(name),
            ),
            host_agree_table(self.hook.source),
        )
    }
}

pub class KairoHostAsm derives kairo::Float128Action<clang::EmitAssemblyAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitAssemblyAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }

    /// The action's consumer behind the Sema agreement walk of the Kairo
    /// streams this host TU includes (KairoIncludeSource::agree).
    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        var name = host_module_name(&ci, in_file)
        return kairo::sema_agree_wrap(
            clang::EmitAssemblyAction::CreateASTConsumer(
                self,
                &ci,
                kairo::sref(name),
            ),
            host_agree_table(self.hook.source),
        )
    }
}

pub class KairoHostLLVM derives kairo::Float128Action<clang::EmitLLVMAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitLLVMAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }

    /// The action's consumer behind the Sema agreement walk of the Kairo
    /// streams this host TU includes (KairoIncludeSource::agree).
    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        var name = host_module_name(&ci, in_file)
        return kairo::sema_agree_wrap(
            clang::EmitLLVMAction::CreateASTConsumer(
                self,
                &ci,
                kairo::sref(name),
            ),
            host_agree_table(self.hook.source),
        )
    }
}

pub class KairoHostBC derives kairo::Float128Action<clang::EmitBCAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::EmitBCAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }

    /// The action's consumer behind the Sema agreement walk of the Kairo
    /// streams this host TU includes (KairoIncludeSource::agree).
    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        var name = host_module_name(&ci, in_file)
        return kairo::sema_agree_wrap(
            clang::EmitBCAction::CreateASTConsumer(self, &ci, kairo::sref(name)),
            host_agree_table(self.hook.source),
        )
    }
}

pub class KairoHostSyntax derives kairo::Float128Action<clang::SyntaxOnlyAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::SyntaxOnlyAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }

    /// The action's consumer behind the Sema agreement walk of the Kairo
    /// streams this host TU includes (KairoIncludeSource::agree).
    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        return kairo::sema_agree_wrap(
            clang::SyntaxOnlyAction::CreateASTConsumer(self, &ci, in_file),
            host_agree_table(self.hook.source),
        )
    }
}

pub class KairoHostPreprocess derives kairo::Float128Action<clang::PrintPreprocessedAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::PrintPreprocessedAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }
}

/// -M and -MM: the hook hands the dependency collector what a .k imports
pub class KairoHostDependencies derives kairo::Float128Action<clang::PreprocessOnlyAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::PreprocessOnlyAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }
}

pub class KairoHostPCH derives kairo::Float128Action<clang::GeneratePCHAction> {
    pub var hook: KairoIncludeHook
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool {
        if !clang::GeneratePCHAction::BeginSourceFileAction(self, &ci) {
            return false
        }

        self.hook.install(&ci)
        return true
    }

    /// The action's consumer behind the Sema agreement walk of the Kairo
    /// streams this host TU includes (KairoIncludeSource::agree).
    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
        return kairo::sema_agree_wrap(
            clang::GeneratePCHAction::CreateASTConsumer(self, &ci, in_file),
            host_agree_table(self.hook.source),
        )
    }
}

/// runs one cc1 job like clang::ExecuteCompilerInvocation, with the
/// include hook installed when its action is one of the above; `host`,
/// when not null, records the includes a host dir supplied in place of
/// a named root.
///
/// The prologue is ExecuteCompilerInvocation's, minus what a
/// driver-planned job never carries (-help, -version, the
/// analyzer's listings): plugins, then -mllvm, which the driver
/// puts on this line and nowhere else (-masm=intel becomes
/// `-mllvm -x86-asm-syntax=intel`).
///
/// A job that makes code from a host with a Kairo build behind it
/// runs the debug-info pass (Optimize/DebugNames.k) in its foreign
/// mode: the unit stays C++, the nodes of the .k files it includes
/// are Kairo's. `pass_off` is --disable-kairo-pass.
pub fn execute_with_kairo_includes(ci:             unsafe *clang::CompilerInstance,
                                   source:         *KairoIncludeSource?,
                                   host:           *HostIncludeCheck? = null,
                                   const pass_off: [string]       = []) -> bool {
    var *fo = &ci->getFrontendOpts()
    var wrapped = ci->getLangOpts().HLSL != 0
        || fo->FixAndRecompile != 0
        || fo->EmitSymbolGraph != 0
        || !fo->ASTMergeFiles.empty()
        || fo->ShowHelp != 0
        || fo->ShowVersion != 0
    var pa = fo->ProgramAction
    var hooked = pa == clang::frontend::EmitObj
        || pa == clang::frontend::EmitAssembly
        || pa == clang::frontend::EmitLLVM
        || pa == clang::frontend::EmitBC
        || pa == clang::frontend::ParseSyntaxOnly
        || pa == clang::frontend::PrintPreprocessedInput
        || pa == clang::frontend::RunPreprocessorOnly
        || pa == clang::frontend::GeneratePCH
    if wrapped || !hooked {
        return clang::ExecuteCompilerInvocation(ci)
    }

    var errs_before = ci->getDiagnostics().getNumErrors()
    ci->LoadRequestedPlugins()
    // No error stream: a rejected word exits, as under cc1.
    parse_llvm_args(
        fo->LLVMArgs,
        "clang (LLVM option parsing)",
        kairo::sref(r""),
        &null,
        unsafe &ci->getVirtualFileSystem(),
    )

    if ci->getDiagnostics().getNumErrors() != errs_before {
        return false
    }

    var ok = false
    finally {
        if source != &null {
            var src: *KairoIncludeSource = unwrap!(source)
            src->end_tu()
        }
    }

    // Read by the pass inside ExecuteAction below, which it outlives.
    var dbg_ctx = DebugPassContext { foreign: true }
    var emits = pa == clang::frontend::EmitObj
        || pa == clang::frontend::EmitAssembly
        || pa == clang::frontend::EmitLLVM
        || pa == clang::frontend::EmitBC
    if source != &null && emits {
        var *cgo = &ci->getCodeGenOpts()
        var dbg  = debug_names_pass()
        if kairo_pass_runs(
            dbg,
            cgo->OptimizationLevel as i32,
            cgo->OptimizeSize as i32,
            pass_off,
        ) {
            var src: *KairoIncludeSource = unwrap!(source)
            dbg_ctx.owner = unsafe (src as unsafe *void)
            if cgo->getDebugInfo() != llvm::codegenoptions::NoDebugInfo {
                src->debug_names(&dbg_ctx)
            }

            kairo_register_pass(
                &*cgo,
                dbg.point as u8,
                dbg.run,
                unsafe (&dbg_ctx as unsafe *void),
            )
        }
    }

    if emits {
        kairo_register_pass(
            &ci->getCodeGenOpts(),
            PassPoint::PipelineStart as u8,
            eager_bind,
            unsafe (ci as unsafe *void), // not a Kairo file
        )
    }

    if emits && ci->getCodeGenOpts().SoftFloat != 0 {
        kairo_register_pass(
            &ci->getCodeGenOpts(),
            PassPoint::PipelineStart as u8,
            soft_float_check,
            &null,
        )
    }

    if pa == clang::frontend::EmitObj {
        var act = KairoHostObj()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else if pa == clang::frontend::EmitAssembly {
        var act = KairoHostAsm()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else if pa == clang::frontend::EmitLLVM {
        var act = KairoHostLLVM()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else if pa == clang::frontend::EmitBC {
        var act = KairoHostBC()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else if pa == clang::frontend::ParseSyntaxOnly {
        var act = KairoHostSyntax()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else if pa == clang::frontend::PrintPreprocessedInput {
        var act = KairoHostPreprocess()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else if pa == clang::frontend::RunPreprocessorOnly {
        var act = KairoHostDependencies()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    } else {
        var act = KairoHostPCH()
        act.hook.source = source
        act.hook.host   = host
        ok              = ci->ExecuteAction(&act)
    }

    return ok
}
