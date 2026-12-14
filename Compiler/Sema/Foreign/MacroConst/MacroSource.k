/// --- The Kairo Project -------- Sema/Foreign/MacroConst/MacroSource.k --- ///
///
/// The copy-out: everything one file's C macro uses need from its header
/// set, read from the live clang instance under one hold of the set's
/// sema_lock(), into MacroFacts.
///
///   \detail
///     A name's definition is chosen by rule A: the macro history is walked
///     newest to oldest and the first `#define` or `#undef` located in the
///     file's ffi closure decides. Every identifier a chosen object-like
///     body names is walked the same way, transitively, so flattening needs
///     no second hold. Enumerators and type names a body reaches pass the
///     test declarations pass (HeaderSet::home_kfid in the closure; a
///     typedef or enum by any of its redeclarations).
///
///     The predefines buffer (`<built-in>`, `<command line>`) is in no
///     closure, so a predefined macro is never chosen; its facts say it is
///     one, for the note.
///
///     Under the lock nothing is called that takes ForeignInstantiate's
///     `_mu` (no fill, no TypeResolve, no DeclImport, no try_import): that
///     order is `_mu` then the set's lock, and this holds only the second.
///     The set is read through unpinned_instance(), so the copy-out leaves
///     nothing that keeps a released set's AST alive.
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
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclBase.h"
ffi "c++" import "clang/AST/Type.h"
ffi "c++" import "clang/Basic/IdentifierTable.h"
ffi "c++" import "clang/Basic/LangOptions.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Lex/MacroInfo.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "clang/Lex/Token.h"
ffi "c++" import "llvm/ADT/APSInt.h"

import Diagnostic::Engine::DiagEngine
import Interop::Clang::ClangBackend::{
    ClangBackend,
    ClangBackendConfig,
}
import Interop::Clang::HeaderSet::{
    HeaderSet,
    HeaderSetState,
}
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Sema::Foreign::MacroConst::CEval::evaluate_macro
import Sema::Foreign::MacroConst::CToken::{
    CToken,
    CTokenKind,
    c_token,
}
import Sema::Foreign::MacroConst::CTypes::{
    CRank,
    CTarget,
    CValue,
}
import Sema::Foreign::MacroConst::Lookup::{
    CIdentLookup,
    CTypeLookup,
    CTypeLookupKind,
    MacroDef,
}
import Sema::Foreign::MacroConst::MacroFacts::{
    CDeclVisibility,
    CDirective,
    CDirectiveKind,
    CSite,
    IdentFact,
    MacroFact,
    MacroFacts,
    MacroSourceState,
    MacroVisibility,
}
import Sema::Foreign::MacroConst::Outcome::{
    CEvalResult,
    MacroFailReason,
}
import Sema::Foreign::TypeImport::TypeImport
import Support::Ascii::string_from_ref
import Support::FileIO::Path::Path
import Support::FileIO::VirtualFileManager::VirtualFileManager
import Threading::ThreadPool::ThreadPool
import std::io

/// The facts `names` need, for the file whose ffi closure is `closure`
/// (the union of `ffi_closure_fids` over its ffi imports), from `set`, the
/// file's header set or the shared set it is a view of. `ksm` makes the
/// Kairo ranges of the sites.
///
/// A released set answers a name its end-of-parse macro snapshot lacks
/// without a re-parse; one it has revives the set. The snapshot is the
/// state after every header of the set, which is the closure's own state
/// in the per-list mode that releases sets, and a name a later header
/// `#undef`s is missing from it.
pub fn copy_macro_facts(set:           unsafe *HeaderSet,
                        const closure: [u32],
                        const names:   [string],
                        ksm:           *SourceManager) -> MacroFacts {
    var        facts = MacroFacts{}
    var unsafe *hs   = set
    if hs != &null && hs->shared != &null {
        hs = hs->shared
    }

    if hs == &null {
        facts.state = MacroSourceState::Unavailable
        _all_with(&facts, names, MacroVisibility::NotMacro)
        return facts
    }

    // A failed parse keeps no instance, only the names it defined; a set
    // whose header changed under the parse keeps one whose locations no
    // longer match the file Kairo reads.
    if !hs->ok {
        facts.state = MacroSourceState::HeadersFailed
        for var i: usize = 0; i < names.size(); ++i {
            var f = MacroFact{}
            f.name = names[i].copy()
            if hs->macro_defined(names[i]) {
                f.vis = MacroVisibility::HeadersFailed
            }

            facts.macros.push(f)
        }

        return facts
    }

    if hs->state() == HeaderSetState::Unused {
        var hit = false
        for var i: usize = 0; i < names.size(); ++i {
            if hs->macro_defined(names[i]) {
                hit = true
            }
        }

        if !hit {
            _all_with(&facts, names, MacroVisibility::NotMacro)
            return facts
        }
    }

    // _ready() (a revive, for a released set) before the lock, which a
    // revive must not run under.
    var unsafe *ci = hs->unpinned_instance()
    if ci == &null || !ci->hasPreprocessor() {
        facts.state = MacroSourceState::Unavailable
        _all_with(&facts, names, MacroVisibility::NotMacro)
        return facts
    }

    var slock = kairo::std::LockGuard(*hs->sema_lock())
    var src   = MacroSource(hs, ci, closure, ksm, &facts)
    src.run(names)
    return facts
}

priv fn _all_with(facts: *MacroFacts, const names: [string], vis: MacroVisibility) {
    for var i: usize = 0; i < names.size(); ++i {
        var f = MacroFact{}
        f.name = names[i].copy()
        f.vis  = vis
        facts->macros.push(f)
    }
}

/// One copy-out, under the set's lock for its whole life.
class MacroSource {
    var hs:      unsafe *HeaderSet
    var pp:      unsafe *clang::Preprocessor
    var csm:     unsafe *clang::SourceManager
    var cctx:    unsafe *clang::ASTContext        = &null ///< null when the instance has no AST: no declaration facts
    var lo:      unsafe *const clang::LangOptions
    var ksm:     *SourceManager
    var closure: [u32]
    var out:     *MacroFacts
    /// Names whose macro facts are owed, in the order they were reached.
    var macro_q:  [string]
    var macro_in: {string: usize} ///< names in macro_q, for the repeat check
    /// Identifier facts owed: the fact's name, and whether it is an
    /// elaborated `enum E` (only enum tags answer it).
    var id_q:    [string]
    var id_in:   {string: usize} ///< names in id_q, for the repeat check
    var id_enum: [bool]

    fn MacroSource(self,
                   hs:            unsafe *HeaderSet,
                   ci:            unsafe *clang::CompilerInstance,
                   const closure: [u32],
                   ksm:           *SourceManager,
                   out:           *MacroFacts) {
        self.hs      = hs
        self.pp      = unsafe &ci->getPreprocessor()
        self.csm     = unsafe &ci->getSourceManager()
        self.lo      = unsafe &ci->getLangOpts()
        self.ksm     = ksm
        self.closure = closure.copy()
        self.out     = out
        if ci->hasASTContext() {
            self.cctx = unsafe &ci->getASTContext()
        }
    }

    fn run(self, const names: [string]) {
        self._target()
        for var i: usize = 0; i < names.size(); ++i {
            self._want_macro(names[i])
        }

        // A body reached here may queue more names: the queue grows under
        // the loop, and each name is walked once.
        for var i: usize = 0; i < self.macro_q.size(); ++i {
            var name = self.macro_q[i].copy()
            var f    = self._macro(name)
            self.out->macros.push(f)
        }

        for var i: usize = 0; i < self.id_q.size(); ++i {
            var name = self.id_q[i].copy()
            var f    = self._ident(name, self.id_enum[i])
            self.out->idents.push(f)
        }
    }

    priv fn _want_macro(self, const name: string) {
        if self.macro_in.get(name) == null {
            self.macro_in.insert(name.copy(), self.macro_q.size())
            self.macro_q.push(name.copy())
        }
    }

    priv fn _want_ident(self, const word: string, elaborated: bool) {
        var name = if (elaborated) => ("enum " + word) else => (word.copy())
        if self.id_in.get(name) == null {
            self.id_in.insert(name.copy(), self.id_q.size())
            self.id_q.push(name.copy())
            self.id_enum.push(elaborated)
        }
    }

    /// # target

    priv fn _target(self) {
        var unsafe *ti = unsafe &self.pp->getTargetInfo()
        var        t   = CTarget{}
        t.bool_bits      = ti->getBoolWidth()
        t.char_bits      = ti->getCharWidth()
        t.short_bits     = ti->getShortWidth()
        t.int_bits       = ti->getIntWidth()
        t.long_bits      = ti->getLongWidth()
        t.llong_bits     = ti->getLongLongWidth()
        t.char_signed    = self.lo->CharIsSigned != 0
        t.ms_ext         = self.lo->MicrosoftExt != 0
        t.ms_compat      = self.lo->MSVCCompat != 0
        self.out->target = t
        if self.cctx == &null {
            return
        }

        // The alias bit is is_int_alias's answer for the rank's own type,
        // so a macro literal and a header parameter of one C type agree.
        var unsafe *c = self.cctx
        self._alias(
            CRank::Char,
            c->SignedCharTy.getAsOpaquePtr(),
            c->UnsignedCharTy.getAsOpaquePtr(),
        )

        self._alias(
            CRank::Short,
            c->ShortTy.getAsOpaquePtr(),
            c->UnsignedShortTy.getAsOpaquePtr(),
        )

        self._alias(
            CRank::Int,
            c->IntTy.getAsOpaquePtr(),
            c->UnsignedIntTy.getAsOpaquePtr(),
        )

        self._alias(
            CRank::Long,
            c->LongTy.getAsOpaquePtr(),
            c->UnsignedLongTy.getAsOpaquePtr(),
        )

        self._alias(
            CRank::LongLong,
            c->LongLongTy.getAsOpaquePtr(),
            c->UnsignedLongLongTy.getAsOpaquePtr(),
        )
    }

    priv fn _alias(self, r: CRank, s: unsafe *void, u: unsafe *void) {
        var bit = (1 as u8) << (r as u8)
        if TypeImport::int_alias_in(
            self.cctx,
            clang::QualType::getFromOpaquePtr(s),
        ) {
            self.out->alias_signed = self.out->alias_signed | bit
        }

        if TypeImport::int_alias_in(
            self.cctx,
            clang::QualType::getFromOpaquePtr(u),
        ) {
            self.out->alias_unsigned = self.out->alias_unsigned | bit
        }
    }

    /// # sites

    /// The identifier `name`, or null when the set never saw it: find,
    /// never get, which would add it.
    priv fn _ident_info(self, const name: string) -> unsafe *clang::IdentifierInfo {
        var it = self.pp->getIdentifierTable().find(kairo::sref(name))
        if it == self.pp->getIdentifierTable().end() {
            return &null
        }

        return it->second
    }

    /// Where `name` is written at `loc`. A location in no file (a builtin
    /// macro) counts as predefined: it is in no header either.
    priv fn _site(self, loc: clang::SourceLocation, const name: string) -> CSite {
        var s = CSite{}
        if loc.isInvalid() {
            s.predefined = true
            s.range      = SourceRange::invalid()
            return s
        }

        var at = self.csm->getExpansionLoc(loc)
        s.kfid = self.hs->home_kfid(self.csm, loc)
        s.predefined = self.csm->getFileID(
            at,
        ).getHashValue() == self.pp->getPredefinesFileID().getHashValue()
        s.path  = string_from_ref(self.csm->getFilename(at))
        s.range = self.hs->name_range_at(self.csm, self.ksm, self.lo, loc, name)
        return s
    }

    priv fn _in_closure(self, kfid: u32) -> bool {
        return kfid != 0 && kfid in self.closure
    }

    /// Any redeclaration of `d` is in a header of the closure.
    priv fn _any_home_in(self, d: unsafe *const clang::Decl) -> bool {
        for rd in d->redecls() {
            if self._in_closure(self.hs->home_kfid(self.csm, rd->getLocation())) {
                return true
            }
        }

        return false
    }

    /// # macros

    priv fn _info_of(self, d: unsafe *clang::MacroDirective) -> unsafe *const clang::MacroInfo {
        var unsafe *dd = llvm::dyn_cast<clang::DefMacroDirective>(d)
        if dd == &null {
            return &null
        }

        return dd->getInfo()
    }

    /// Rule A for `name`. Directives outside the closure the walk passes
    /// before the chosen one are kept for the redefinition warning.
    priv fn _macro(self, const name: string) -> MacroFact {
        var f = MacroFact{}
        f.name = name.copy()
        var unsafe *ii = self._ident_info(name)
        if ii == &null {
            return f
        }

        var passed_info: [unsafe *const clang::MacroInfo]
        var have_out                                      = false
        var have_pre                                      = false
        var pre                                           = CSite{}
        var unsafe *d = self.pp->getLocalMacroDirectiveHistory(ii)
        while d != &null {
            var k = d->getKind()
            if k == clang::MacroDirective::MD_Visibility {
                d = d->getPrevious()
                continue
            }

            var        site   = self._site(d->getLocation(), name)
            var unsafe *mi    = self._info_of(d)
            var        is_def = k == clang::MacroDirective::MD_Define && mi != &null
            if !site.predefined && self._in_closure(site.kfid) {
                f.def = site
                if !is_def {
                    f.vis = MacroVisibility::Undefined
                    return f
                }

                f.passed = self._not_identical(f.passed, passed_info, mi)
                if mi->isFunctionLike() {
                    f.vis = MacroVisibility::FunctionLike
                    return f
                }

                f.vis  = MacroVisibility::ObjectLike
                f.body = self._body(mi)
                return f
            }

            if is_def && site.predefined && !have_pre {
                have_pre = true
                pre      = site.copy()
            } else if is_def && !site.predefined && !have_out {
                have_out  = true
                f.outside = site.copy()
            }

            var pd = CDirective{}
            pd.kind = if (is_def) => (CDirectiveKind::Define) else => (CDirectiveKind::Undef)
            pd.site = site
            f.passed.push(pd)
            passed_info.push(mi)
            d = d->getPrevious()
        }

        // Nothing chosen: no definition is used, so none is redefined.
        f.passed.clear()
        if have_out {
            f.vis = MacroVisibility::OutsideOnly
        } else if have_pre {
            f.vis     = MacroVisibility::PredefinedOnly
            f.outside = pre
        }

        return f
    }

    /// `passed` without each `#define` token-identical to `chosen` (C11
    /// 6.10.3p2 allows that redefinition, and its value cannot differ).
    priv fn _not_identical(self,
                           const passed: [CDirective],
                           const infos:  [unsafe *const clang::MacroInfo],
                           chosen:       unsafe *const clang::MacroInfo) -> [CDirective] {
        var kept: [CDirective]
        for var i: usize = 0; i < passed.size(); ++i {
            var unsafe *pm = infos[i]
            if pm != &null && pm->isIdenticalTo(*chosen, &*self.pp, false) {
                continue
            }

            kept.push(passed[i].copy())
        }

        return kept
    }

    /// The replacement list as CTokens; queues each name it reaches.
    priv fn _body(self, mi: unsafe *const clang::MacroInfo) -> [CToken] {
        var body: [CToken]
        var n              = mi->getNumTokens()
        for var i: u32 = 0; i < n; ++i {
            var tok = mi->getReplacementToken(i)
            var ct  = self._ctoken(tok)
            if ct.kind == CTokenKind::Ident {
                // A keyword can name a macro too (`#define bool _Bool`);
                // only a plain identifier can name a declaration.
                self._want_macro(ct.text)
                if tok.getKind() == clang::tok::identifier {
                    self._want_ident(ct.text, false)
                }

                if tok.getKind() == clang::tok::kw_enum && i + 1 < n {
                    var next = mi->getReplacementToken(i + 1)
                    if next.getKind() == clang::tok::identifier {
                        self._want_ident(
                            kairo::std::from_std_string<string>(
                                self.pp->getSpelling(next),
                            ),
                            true,
                        )
                    }
                }
            }

            body.push(ct)
        }

        return body
    }

    priv fn _ctoken(self, tok: clang::Token) -> CToken {
        var k = tok.getKind()
        var text = kairo::std::from_std_string<string>(
            self.pp->getSpelling(tok),
        )

        if k == clang::tok::numeric_constant {
            return c_token(CTokenKind::Number, text)
        }

        if k == clang::tok::char_constant
            || k == clang::tok::wide_char_constant
            || k == clang::tok::utf8_char_constant
            || k == clang::tok::utf16_char_constant
            || k == clang::tok::utf32_char_constant {
            return c_token(CTokenKind::Char, text)
        }

        if clang::tok::isStringLiteral(k) {
            return c_token(CTokenKind::String, text)
        }

        // Identifiers and keywords both carry their IdentifierInfo.
        if tok.getIdentifierInfo() != &null {
            return c_token(CTokenKind::Ident, text)
        }

        if clang::tok::getPunctuatorSpelling(k) != &null {
            return c_token(CTokenKind::Punct, text)
        }

        return c_token(CTokenKind::Other, text)
    }

    /// # declarations

    /// `word` at file scope: as an enumerator and as a type name, or, when
    /// `elaborated`, as the enum tag `enum word` only.
    priv fn _ident(self, const name: string, elaborated: bool) -> IdentFact {
        var f = IdentFact{}
        f.name = name.copy()
        if self.cctx == &null {
            return f
        }

        var word = name.copy()
        if elaborated {
            word = name[5..name.size()].copy()
        }

        var unsafe *ii = self._ident_info(word)
        if ii == &null {
            return f
        }

        // Unscoped enumerators and the tags of a C++ parse are in the
        // file-scope lookup beside the ordinary names, through `extern "C"`.
        var unsafe *tu = unsafe (self.cctx->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        var        res = tu->lookup(clang::DeclarationName(ii))
        for r in res {
            var unsafe *ed = llvm::dyn_cast<clang::EnumDecl>(r)
            if elaborated {
                if ed != &null {
                    self._type_fact(&f, r, ed->getIntegerType(), word)
                }

                continue
            }

            var unsafe *ec = llvm::dyn_cast<clang::EnumConstantDecl>(r)
            if ec != &null {
                self._enumerator(&f, ec, word)
                continue
            }

            var unsafe *td = llvm::dyn_cast<clang::TypedefNameDecl>(r)
            if td != &null {
                self._type_fact(&f, r, td->getUnderlyingType(), word)
                continue
            }

            // A bare tag name is a type only in C++, the language every set
            // is parsed in (an `ffi "c"` header too, inside `extern "C"`).
            if self.lo->CPlusPlus != 0 {
                if ed != &null {
                    self._type_fact(&f, r, ed->getIntegerType(), word)
                } else if llvm::isa<clang::RecordDecl>(r) {
                    self._type_fact(&f, r, clang::QualType(), word)
                }
            }
        }

        return f
    }

    /// The enumerator `ec`'s value in its enum's promotion type: the type
    /// the evaluator's arithmetic sees it in (C++ [conv.prom]p3), and in C
    /// the `int` an enumerator has when its value fits one. An enumerator
    /// past 64 bits, or of a type no C rank is, is left out.
    priv fn _enumerator(self,
                        f:          *IdentFact,
                        ec:         unsafe *const clang::EnumConstantDecl,
                        const word: string) {
        if f->value_vis == CDeclVisibility::Visible {
            return
        }

        var site = self._site(ec->getLocation(), word)
        if !self._in_closure(site.kfid) {
            f->value_vis  = CDeclVisibility::Outside
            f->value_site = site
            return
        }

        var        qt  = ec->getType()
        var unsafe *ed = llvm::dyn_cast<clang::EnumDecl>(ec->getDeclContext())
        if ed != &null && !ed->getPromotionType().isNull() {
            qt = ed->getPromotionType()
        }

        var ty = self._int_type(qt)
        var v  = TypeImport::int_const(ec->getInitVal())
        if ty.kind != CTypeLookupKind::Integer || !v.ok {
            return
        }

        f->value_vis  = CDeclVisibility::Visible
        f->value      = CValue::exact(ty.ty, v)
        f->value_site = site
    }

    /// A type name `d` (a typedef or a tag) whose type is `qt`; a null
    /// `qt` is a type that is not an integer (a record).
    priv fn _type_fact(self,
                       f:          *IdentFact,
                       d:          unsafe *const clang::Decl,
                       qt:         clang::QualType,
                       const word: string) {
        if f->type_vis == CDeclVisibility::Visible {
            return
        }

        var site = self._site(d->getLocation(), word)
        if !self._any_home_in(d) {
            if f->type_vis == CDeclVisibility::None {
                f->type_vis  = CDeclVisibility::Outside
                f->type_site = site
            }

            return
        }

        f->type_vis  = CDeclVisibility::Visible
        f->type_     = self._int_type(qt)
        f->type_site = site
    }

    /// `qt` as a C integer type: an enum's through its integer type, then
    /// the standard type of the builtin's rank; NonInteger for anything
    /// else (pointers, floating, records, `wchar_t` and the other
    /// character types, `__int128`).
    priv fn _int_type(self, qt: clang::QualType) -> CTypeLookup {
        var no = CTypeLookup::with_kind(CTypeLookupKind::NonInteger)
        if qt.isNull() {
            return no
        }

        var        c   = qt.getCanonicalType()
        var unsafe *et = c->getAs<clang::EnumType>()
        if et != &null {
            var it = et->getDecl()->getIntegerType()
            if it.isNull() {
                return no
            }

            c = it.getCanonicalType()
        }

        var unsafe *bt = c->getAs<clang::BuiltinType>()
        if bt == &null {
            return no
        }

        var k   = bt->getKind()
        var sgn = bt->isSignedInteger()
        var t   = self.out->target
        if k == clang::BuiltinType::Bool {
            return CTypeLookup::integer(t.of(CRank::Bool, false))
        }

        if k == clang::BuiltinType::Char_S
            || k == clang::BuiltinType::Char_U
            || k == clang::BuiltinType::SChar
            || k == clang::BuiltinType::UChar {
            return CTypeLookup::integer(t.of(CRank::Char, sgn))
        }

        if k == clang::BuiltinType::Short || k == clang::BuiltinType::UShort {
            return CTypeLookup::integer(t.of(CRank::Short, sgn))
        }

        if k == clang::BuiltinType::Int || k == clang::BuiltinType::UInt {
            return CTypeLookup::integer(t.of(CRank::Int, sgn))
        }

        if k == clang::BuiltinType::Long || k == clang::BuiltinType::ULong {
            return CTypeLookup::integer(t.of(CRank::Long, sgn))
        }

        if k == clang::BuiltinType::LongLong || k == clang::BuiltinType::ULongLong {
            return CTypeLookup::integer(t.of(CRank::LongLong, sgn))
        }

        return no
    }
}

/// # Test

priv fn _fail(@inout n: i32, const what: string) {
    io::println(f"MacroSource: {what}")
    n += 1
}

/// `name` evaluated over `facts`, as the resolve stage evaluates it.
priv fn _eval(facts: *MacroFacts, const name: string) -> CEvalResult {
    return evaluate_macro(
        name,
        facts->target,
        fn (n: string)|facts| -> MacroDef = facts->macro_def(n),
        fn (n: string)|facts| -> CIdentLookup = facts->ident(n),
        fn (n: string)|facts| -> CTypeLookup = facts->type_name(n),
    )
}

priv fn _expect_value(@inout n:   i32,
                      facts:      *MacroFacts,
                      const tag:  string,
                      const name: string,
                      const want: string) {
    var r = _eval(facts, name)
    if !r.ok {
        _fail(
            &n,
            f"{tag}: {name} not importable ({r.fail.reason as u8} '{r.fail.detail}'), expected {want}",
        )

        return
    }

    if r.value.str() != want {
        _fail(&n, f"{tag}: {name} is {r.value.str()}, expected {want}")
    }
}

priv fn _expect_vis(@inout n:   i32,
                    facts:      *MacroFacts,
                    const tag:  string,
                    const name: string,
                    want:       MacroVisibility) -> *MacroFact? {
    var *f? = facts->macro_fact(name)
    if f == null {
        _fail(&n, f"{tag}: no fact for {name}")
        return null
    }

    if unwrap!(f)->vis != want {
        _fail(
            &n,
            f"{tag}: {name} is visibility {unwrap!(f)->vis as u8}, expected {want as u8}",
        )
    }

    return f
}

/// The space-separated words of `s`.
priv fn _strings(const s: string) -> [string] {
    var out: [string]
    var w             = ""
    for var i: usize = 0; i < s.size(); ++i {
        if s.data()[i] == (' ' as u8) {
            out.push(w.copy())
            w = ""
        } else {
            w.push(s.data()[i])
        }
    }

    out.push(w.copy())
    return out
}

/// Both closures' ffi edges, as _attach_ffi_edges gathers them.
priv fn _closure_of(hs: unsafe *HeaderSet, const spelled: [string]) -> [u32] {
    var out: [u32]
    for var i: usize = 0; i < spelled.size(); ++i {
        var unsafe *ks = hs->closure_kfids(spelled[i])
        for var j: usize = 0; j < ks->size(); ++j {
            out.push((*ks)[j])
        }
    }

    return out
}

/// One union set over three headers, read by two files: f1 imports a.h
/// and c.h, f2 b.h and c.h. a.h defines MODE 1, b.h undefines it and
/// defines it 2, c.h's MODE_PLUS names it.
pub fn Test() -> i32 {
    var dir = Path::make_temp_dir("kairo-macro-source-test")
    if dir.is_empty() {
        io::println("MacroSource: no temp dir")
        return 1
    }

    finally {
        Path::remove_tree(dir)
    }

    var a_h = "#pragma once\n#define MODE 1\n#define FN(x) ((x) + 1)\nenum { E_IN = 4 };\ntypedef unsigned short u16_t;\n#define USE_IN (E_IN + 1)\n#define USE_OUT (E_OUT + 1)\n#define NARROW ((u16_t)-1)\n#define SAME 7\n"
    var b_h = "#pragma once\n#undef MODE\n#define MODE 2\n#define ONLY_B 1\nenum { E_OUT = 5 };\n#define SAME 7\n"
    var c_h = "#pragma once\n#define MODE_PLUS (MODE + 10)\n"
    if !Path::write_file(dir.copy() + "/a.h", a_h)
        || !Path::write_file(dir.copy() + "/b.h", b_h)
        || !Path::write_file(dir.copy() + "/c.h", c_h) {
        io::println("MacroSource: cannot write the headers")
        return 1
    }

    var *pool = @create ThreadPool(1)
    var diag  = DiagEngine()
    var *vfm  = @create VirtualFileManager(&diag)
    var *sm   = @create SourceManager(pool, vfm, &diag)
    var cfg   = ClangBackendConfig{}
    // LP64 whatever the host, so the widths and alias bits below hold.
    cfg.triple = "x86_64-unknown-linux-gnu"
    cfg.defines.push("CMDLINE_X=7")
    var *be    = @create ClangBackend(sm, cfg)
    var *cache = @create HeaderSetCache(be, pool, false)
    finally {
        @destroy cache
        @destroy be
        @destroy sm
        @destroy vfm
        @destroy pool
    }

    be->startup()
    if !be->ready() {
        io::println("MacroSource: the clang backend did not start")
        return 1
    }

    var headers               = _strings("a.h b.h c.h")
    var c:      [u8]
    var guards: [string]
    var locs:   [SourceRange]
    // One list, parsed on its own: the build runs on the pool, as every
    // set's does.
    var unsafe *hs = cache->request(headers, c, guards, locs, dir, "")
    cache->wait_all()
    if !hs->ok {
        io::println("MacroSource: the headers did not parse")
        return 1
    }

    // HeaderIndex::index's file mapping, which the closures and the sites'
    // ranges read. Kairo fid 0 is the compiled file's, never a header's (0
    // is "no Kairo file" to kfid_for), so a stand-in main file takes it.
    if !Path::write_file(dir.copy() + "/main.k", "\n")
        || sm->fid_of_size(Path(dir.copy() + "/main.k"), 1, true).fid != 0 {
        io::println("MacroSource: the stand-in main file is not Kairo fid 0")
        return 1
    }

    for var i: usize = 0; i < hs->files.size(); ++i {
        var *f    = &hs->files[i]
        var sized = sm->fid_of_size(Path(f->path), f->csize, true)
        if sized.fid == u32::MAX {
            io::println(f"MacroSource: no Kairo fid for {f->path}")
            return 1
        }

        f->kfid = sized.fid
        hs->cfid_to_kfid.try_emplace(f->cfid_hash as u64, sized.fid)
    }

    var c1 = _closure_of(hs, _strings("a.h c.h"))
    var c2 = _closure_of(hs, _strings("b.h c.h"))
    var names = _strings(
        "MODE MODE_PLUS FN ONLY_B __INT_MAX__ CMDLINE_X USE_IN USE_OUT NARROW SAME NOPE",
    )

    var n  = 0
    var f1 = copy_macro_facts(hs, c1, names, sm)
    var f2 = copy_macro_facts(hs, c2, names, sm)
    if f1.state != MacroSourceState::Ready || f2.state != MacroSourceState::Ready {
        _fail(&n, "a live set did not answer")
        return n
    }

    // Rule A per closure, and R3-5's passed directives: f1 passes b.h's
    // `#define MODE 2` and `#undef MODE`, newest first.
    _expect_value(&n, &f1, "f1", "MODE", "1")
    _expect_value(&n, &f2, "f2", "MODE", "2")
    var *m1? = _expect_vis(&n, &f1, "f1", "MODE", MacroVisibility::ObjectLike)
    if m1 != null {
        var *m = unwrap!(m1)
        if !m->def.path.ends_with("a.h") || !m->def.range.is_valid() {
            _fail(
                &n,
                f"f1: MODE's definition is at '{m->def.path}', expected a.h with a range",
            )
        }

        if m->passed.size() != 2 {
            _fail(
                &n,
                f"f1: MODE passed {m->passed.size()} directives, expected 2",
            )
        } else if m->passed[0].kind != CDirectiveKind::Define
            || m->passed[1].kind != CDirectiveKind::Undef
            || !m->passed[0].site.path.ends_with("b.h")
            || !m->passed[1].site.path.ends_with("b.h") {
            _fail(
                &n,
                "f1: MODE's passed directives are not b.h's define, then its undef",
            )
        }
    }

    var *m2? = _expect_vis(&n, &f2, "f2", "MODE", MacroVisibility::ObjectLike)
    if m2 != null && !unwrap!(m2)->passed.is_empty() {
        _fail(&n, "f2: MODE passed a directive, expected none")
    }

    // A nested name resolves by each file's own closure.
    _expect_value(&n, &f1, "f1", "MODE_PLUS", "11")
    _expect_value(&n, &f2, "f2", "MODE_PLUS", "12")
    var nested = copy_macro_facts(hs, c1, _strings("MODE_PLUS"), sm)
    _expect_vis(&n, &nested, "nested", "MODE", MacroVisibility::ObjectLike)

    _expect_vis(&n, &f1, "f1", "FN", MacroVisibility::FunctionLike)

    // Defined only outside the closure: the newest such header, for the note.
    var *ob? = _expect_vis(
        &n,
        &f1,
        "f1",
        "ONLY_B",
        MacroVisibility::OutsideOnly,
    )

    if ob != null && (!unwrap!(ob)->outside.path.ends_with("b.h") || !unwrap!(ob)->outside.range.is_valid()) {
        _fail(
            &n,
            f"f1: ONLY_B's outside definition is at '{unwrap!(ob)->outside.path}', expected b.h",
        )
    }

    _expect_vis(&n, &f2, "f2", "ONLY_B", MacroVisibility::ObjectLike)
    _expect_vis(&n, &f2, "f2", "USE_IN", MacroVisibility::OutsideOnly)

    // Predefined and command-line macros are in no closure.
    var *im? = _expect_vis(
        &n,
        &f1,
        "f1",
        "__INT_MAX__",
        MacroVisibility::PredefinedOnly,
    )

    if im != null && !unwrap!(im)->outside.predefined {
        _fail(&n, "f1: __INT_MAX__'s definition is not marked predefined")
    }

    _expect_vis(&n, &f1, "f1", "CMDLINE_X", MacroVisibility::PredefinedOnly)
    _expect_vis(&n, &f1, "f1", "NOPE", MacroVisibility::NotMacro)

    // Enumerators: in the closure a value, outside it unknown with a site.
    _expect_value(&n, &f1, "f1", "USE_IN", "5")
    var out = _eval(&f1, "USE_OUT")
    if out.ok || out.fail.reason != MacroFailReason::UnknownName {
        _fail(
            &n,
            "f1: USE_OUT evaluated, expected an unknown name (E_OUT is b.h's)",
        )
    }

    var *eo? = f1.ident_fact("E_OUT")
    if eo == null || unwrap!(eo)->value_vis != CDeclVisibility::Outside || !unwrap!(eo)->value_site.path.ends_with("b.h") {
        _fail(
            &n,
            "f1: E_OUT is not recorded as declared outside the closure, in b.h",
        )
    }

    var *ei? = f1.ident_fact("E_IN")
    if ei == null || unwrap!(ei)->value_vis != CDeclVisibility::Visible {
        _fail(&n, "f1: E_IN is not a visible enumerator")
    }

    // A typedef's integer facts.
    var ut = f1.type_name("u16_t")
    if ut.kind != CTypeLookupKind::Integer
        || ut.ty.bits != 16
        || ut.ty.is_signed
        || ut.ty.rank != CRank::Short {
        _fail(&n, "f1: u16_t is not a 16-bit unsigned short")
    }

    _expect_value(&n, &f1, "f1", "NARROW", "65535")

    // b.h's `#define SAME 7` repeats a.h's token for token: not passed.
    var *sa? = _expect_vis(&n, &f1, "f1", "SAME", MacroVisibility::ObjectLike)
    if sa != null && !unwrap!(sa)->passed.is_empty() {
        _fail(
            &n,
            f"f1: SAME passed {unwrap!(sa)->passed.size()} directives, expected none (an identical redefinition)",
        )
    }

    // The target and the alias bits, LP64.
    if f1.target.long_bits != 64 || f1.target.int_bits != 32 || !f1.target.char_signed {
        _fail(&n, "f1: the target is not LP64 with a signed char")
    }

    if f1.is_alias(CRank::Long, true)
        || !f1.is_alias(CRank::LongLong, true)
        || f1.is_alias(CRank::Int, false) {
        _fail(&n, "f1: on LP64 `long long`, not `long` or `int`, is the alias")
    }

    return n
}
