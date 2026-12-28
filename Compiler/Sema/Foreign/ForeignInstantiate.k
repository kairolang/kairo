/// --- The Kairo Project ------------ Sema/Foreign/ForeignInstantiate.k --- ///
///
/// Fill an implicit instance of an IMPORTED class template from
/// clang: complete the specialization in the primary's phase-A AST,
/// then import its members into the registry shell.
///
///   \detail
///     An instance of a C++ template is clang's, never M2's
///     (MemberLookup::filled_by_clang). Substituting into the pattern Kairo
///     imported would have to re-derive what clang's instantiation already
///     knows (dependent member typedefs through `allocator_traits`,
///     SFINAE'd members, partial-specialization selection) and get some of
///     it wrong. So the shell is filled by asking clang for the
///     ClassTemplateSpecializationDecl and running DeclImport over it exactly
///     as HeaderIndex runs it over a header. Afterwards the shell is an
///     ordinary filled instance (ForeignFill::Filled) and nothing walks the
///     pattern for it again.
///
///     Demand-driven: MemberLookup::_walk_record calls fill() the first time
///     anything looks into the shell. A failure is sticky
///     (ForeignFill::FailedSticky) and leaves lookup on the pattern, exactly
///     the behaviour before fills existed, so a fill can only add answers.
///
///   \par Threading
///     `_mu` is ONE lock for every fill in the build, on purpose. A fill
///     allocates in the primary's header TU (tables, frozen lists, tokens),
///     and two HeaderSets can each hold their own sema_lock() while
///     instantiating two instances of one primary, so the set lock alone does
///     not cover the Kairo side. Fills are rare and cheap next to a parse.
///     Lock order: `_mu`, then the set's sema_lock(); nothing takes them the
///     other way round.
///
///     Fills nest. DeclImport::define imports types, a type can be a
///     qualified path into another unfilled shell, and TypeResolve fills on
///     that path too. Both locks are therefore RECURSIVE, so a nested fill of
///     a different shell proceeds on the thread that already holds them; a
///     nested fill of the SAME shell (its own member naming it back) finds it
///     in `_active` and returns false at once, and the caller walks the
///     pattern, as for any unfilled shell, and the outer fill finishes it.
///     Each fill's verdict and reason travel up its own call chain
///     (FillResult, a local `why`), never through a member, so a nested
///     fill cannot overwrite the outer one's.
///
///     The shell's ForeignFill (TemplateParams.k) is the state other threads
///     read: written only here, under `_mu`, as a fill's last write
///     (decl_publish_fill, a release store); read anywhere with no lock
///     (decl_instantiated / decl_fill_failed, acquire loads).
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
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/AST/Expr.h"
ffi "c++" import "clang/Basic/DiagnosticSema.h"
ffi "c++" import "clang/Basic/PartialDiagnostic.h"
ffi "c++" import "clang/Sema/Initialization.h"
ffi "c++" import "clang/Sema/Sema.h"
ffi "c++" import "clang/Sema/Overload.h" // ImplicitConversionSequence (cxx_converts)
ffi "c++" import "clang/Sema/TemplateDeduction.h"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "clang/Lex/Lexer.h"
ffi "c++" import "atomic"
ffi "c++" import "vector"

import AST::Context::InstantiationRegistry::{
    InstanceEntry,
    InstantiationRegistry,
}
import AST::DeclFacts::{
    decl_clang,
    decl_cxx_spelling,
    decl_fill_failed,
    decl_foreign_fill,
    decl_instantiated_from,
    decl_origin_fid,
    decl_origin_set,
    decl_publish_fill,
    decl_set_imported,
}
import AST::LangItems::cxx_root_name
import AST::Mixin::TemplateParams::ForeignFill
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    canon_unqual,
    type_word,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations::FunctionDecl
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::ClangDiagAdapter::ClangDiagAdapter
import Interop::Clang::ClangBackend::ClangBackend
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceRange::SourceRange
import Native::ClangCopyWalk::CxxCopyWalk
import Native::ClangEnableIf::{
    EnableIfState,
    clang_enable_if,
}
import Native::ClangMoveWalk::{
    CxxLibRoots,
    CxxMoveCache,
    CxxMoveWalk,
}
import Native::ClangPurity::clang_decl_purity
import Native::ClangTarget::clang_decl_target
import Native::Thread::sema_mint_rank
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Sema::Foreign::DeclImport::{
    DeclImport,
    HeaderTarget,
}
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Foreign::HeaderIndex::HeaderIndex
import Sema::Foreign::TypeExport::TypeExport
import Sema::Foreign::TypeImport::TypeImport
import Sema::Resolve::NameLookup::NameLookup

/// One fill attempt's verdict. Unspelled is not clang's verdict on the
/// instance: no set tried could spell an argument (or the set only declares
/// the template), so another demanding TU's set may still fill it.
enum FillResult derives u8 {
    Filled,
    Failed,
    Unspelled,
}

/// A shell whose fill came back Unspelled, beside the demanding set it was
/// tried with (null: none).
struct UnspelledRec {
    var shell: *Decl?            = null
    var set:   unsafe *HeaderSet = &null
}

/// One question cxx_converts answered for good, beside its target type.
struct ConvAnswer {
    var set:   unsafe *HeaderSet   = &null
    var from:  usize               = 0 ///< type_word of the source; 0 for a literal.
    var cat:   Expr::ValueCategory = Expr::ValueCategory::RValue
    var lit_n: u64                 = 0
    var yes:   bool                = false
}

/// What a C++ function's body does to the object one of its `T&` / `T*`
/// parameters (or its implicit object) refers to: cxx_moves_out's answer
/// (Native/ClangMoveWalk.k).
pub enum CxxMoveKind derives u8 {
    None,    ///< the body reads or changes it, and moves nothing out of it.
    Moves,   ///< some path binds it to a `T&&`.
    Unknown, ///< nothing moves it in what could be read, and something could not be.
    /// Nothing moves it in what could be read, and what could not be is
    /// functions of the toolchain's own library with no visible body
    /// (CxxLibRoots): taken not to move it, on a listed assumption.
    Assumed,
}

/// Why a CxxMoveVerdict is Unknown, as its `why` byte. NoBody to
/// NoInstantiation and Variadic are Native/ClangMoveWalk.k's
/// CxxMoveAnswer::why values; NoInstance is cxx_moves_out's own.
pub enum CxxMoveUnknownWhy derives u8 {
    NoBody          = 1, ///< no visible body.
    Virtual         = 2, ///< a virtual call.
    Pointer         = 3, ///< a call through a pointer.
    Depth           = 4, ///< the walk reached CXX_MOVE_DEPTH.
    NoInstantiation = 5, ///< the body does not instantiate for these arguments.
    NoInstance      = 6, ///< the template instance the call selects is not known.
    Variadic        = 7, ///< a pointer to non-const passed through a C `...` argument.
}

/// Why a CxxMoveVerdict is Assumed, as its `why` byte (CxxMoveAnswer::why).
pub enum CxxMoveAssumedWhy derives u8 {
    CxxLibrary = 1, ///< a C++ standard library function.
    CLibrary   = 2, ///< a C library function.
}

pub class CxxMoveVerdict {
    pub var kind: CxxMoveKind = CxxMoveKind::Unknown
    /// A CxxMoveUnknownWhy when `kind` is Unknown, a CxxMoveAssumedWhy when
    /// it is Assumed.
    pub var why: u8 = CxxMoveUnknownWhy::NoBody as u8
    /// Moves: the expression that moves it. Unknown: the call that could not
    /// be read, invalid when it is the function asked about or the header
    /// has no Kairo file.
    pub var at:          SourceRange = SourceRange::invalid()
    pub var in_name:     string      = "" ///< the function whose body holds `at`.
    pub var blocker:     string      = "" ///< Unknown 1, 2, 5, 7, Assumed: the callee that could not be read.
    pub var in_top:      bool        = true ///< `in_name` is the function asked about.
    pub var blocker_top: bool        = true ///< `blocker` is the function asked about.
    fn CxxMoveVerdict(self) { }
}

/// deduce_call's verdict on a C++ template candidate. deduce_call returns
/// it as its i8 value, which its caller compares.
pub enum CxxDeduce derives i8 {
    /// Nothing to deduce, or the set could not spell the call: Kairo's own
    /// deduction stands.
    NoAnswer = -1,
    Rejected = 0,  ///< a substitution-class failure: the candidate goes, `why` says why.
    Kept     = 1,  ///< clang deduced it: `ret` and `spec` are filled.
    /// Removed over a Kairo record's stand-in, which may be the stand-in's
    /// fault: the candidate only loses a tie.
    SoftRejected = 2,
}

/// How many calls deep cxx_moves_out follows the object.
pub const CXX_MOVE_DEPTH: u32 = 8

pub class ForeignInstantiate {
    priv var _mu: kairo::std::RecursiveMutex ///< ONE lock for all fills; see the file header.
    /// cxx_moves_out's answers per (clang function, parameter); guarded by
    /// `_mu`. Every set it holds decls of is pinned for the build.
    priv var _moves: CxxMoveCache
    /// The toolchain's library roots, filled from the first set asked
    /// about (every set shares the build's backend); guarded by `_mu`.
    priv var _lib:       CxxLibRoots
    priv var _active:    [*Decl] ///< shells mid-fill, outermost first; guarded by `_mu`.
    priv var _hindex:    *HeaderIndex
    priv var _reg:       *ForeignRegistry
    priv var _instances: *InstantiationRegistry
    /// Fills that came back Unspelled, guarded by `_mu`. Such a failure is
    /// not sticky (the shell stays Shell): another TU's set may see the
    /// argument's header, so only the same (shell, set) pair is not retried.
    priv var _unspelled: [UnspelledRec]
    /// cxx_converts' final answers by target type (type_word). Under a lock
    /// of its own, taken last and held for the probe alone: a repeated
    /// question must not wait for a fill that holds `_mu`.
    priv var _conv:    llvm::DenseMap<u64, [ConvAnswer]>
    priv var _conv_mu: kairo::std::SharedMutex
    /// For TypeExport's stand-ins of Kairo records (`vector<S>`), which
    /// are named as EmitIR names them. Null until the driver has a
    /// preprocessor; a Kairo-record argument is refused until then.
    pub var psym: *PreprocessorSymbolTable? = null

    pub var n_filled: usize = 0
    pub var n_failed: usize = 0

    pub fn ForeignInstantiate(self,
                              hindex:    *HeaderIndex,
                              reg:       *ForeignRegistry,
                              instances: *InstantiationRegistry) {
        self._hindex    = hindex
        self._reg       = reg
        self._instances = instances
    }

    /// Fill `shell` (an unfilled instance whose primary is imported). True
    /// if it is filled afterwards, by this call or an earlier one. clang's
    /// own diagnostics for the fill go to `sink`, the demanding TU's; null
    /// leaves them on the set's fallback printer. `fid` is that TU: a
    /// Kairo instance the fill names first (`Null<i32>` behind
    /// `vector<i32?>`) is homed there, as one its own typing named would be.
    /// -1 when no TU demands it (fid 0 is a TU: the first file loaded).
    /// `alt` is that TU's own header set, the fallback when the primary's
    /// set cannot spell the arguments (see _fill_locked); null for none.
    fn fill(self,
            shell: *Decl?,
            sink:  *BufferedDiagSink? = null,
            fid:   i64 = -1,
            alt:   unsafe *HeaderSet = &null) -> bool {
        if shell == &null {
            return false
        }

        // Unlocked fast path. ForeignFill leaves Shell once, for a terminal
        // state, as the LAST write of a fill holding `_mu` (a release
        // store), and TUs that do not import each other run their typed
        // checks on pool workers: the acquire load makes everything the fill
        // wrote visible to a reader that saw Filled. The re-read under the
        // lock is what is load-bearing for the slow path.
        var st = decl_foreign_fill(shell)
        if st == ForeignFill::Filled {
            self._rerequest(shell, fid, alt)
            return true
        }

        if st == ForeignFill::FailedSticky || decl_fill_failed(shell) {
            return false
        }

        var lock = kairo::std::LockGuard(self._mu)
        st = decl_foreign_fill(shell)
        if st == ForeignFill::Filled {
            self._rerequest(shell, fid, alt)
            return true
        }

        if st == ForeignFill::FailedSticky {
            return false
        }

        // Re-entered for a shell this thread is already filling: not a
        // failure (the outer fill will finish it), so no sticky flag.
        for var i: usize = 0; i < self._active.size(); ++i {
            if self._active[i] == shell {
                return false
            }
        }

        // Already found unspellable with this same demanding set: nothing
        // has changed that a retry would see.
        for var i: usize = 0; i < self._unspelled.size(); ++i {
            if self._unspelled[i].shell == shell && self._unspelled[i].set == alt {
                return false
            }
        }

        self._active.push(shell)
        // Every registry request the fill makes is recorded on the shell's
        // entry, for a TU earlier in import order that comes later.
        var *fe? = self._instances->entry_of(shell)
        var unsafe *prev = self._instances->begin_fill(
            fe,
            fid,
            unsafe (alt as unsafe *void),
        )

        var why = string()
        var r   = self._fill_locked(shell, sink, fid, alt, unsafe &why)
        self._instances->end_fill(fe, prev)
        self._active.pop()
        if r == FillResult::Filled {
            self.n_filled += 1
            return true
        }

        self.n_failed += 1
        // A fill no set tried could spell is the demanding TU's gap, not the
        // instance's. With the whole tree in one compile, a TU whose set never
        // includes Compilation.h read a member of `unique_ptr<Compilation>`
        // first; a sticky failure there left the instance unfilled for
        // ClangJobs.k too, whose own set spells it, and its `pointer` stayed
        // '<ffi type>'. So only clang's own verdict is sticky; an
        // unspelled fill is retried for each other demanding set.
        if r == FillResult::Unspelled {
            var rec = UnspelledRec()
            rec.shell = shell
            rec.set   = alt
            self._unspelled.push(rec)
        } else {
            decl_publish_fill(shell, ForeignFill::FailedSticky)
        }

        // clang's own errors for the fill already went to `sink`, with spans
        // in the header. TODO(diag): a Kairo note pointing at the USE that
        // demanded the fill; until then the use's member typing reports
        // `unknown` as it did before fills.
        var *prim? = decl_instantiated_from(shell)
        var what   = "<no pattern>"
        if prim != &null {
            what = decl_cxx_spelling(prim)
        }

        kairo::Logger::warn(
            kairo::Logger::Stage::Driver,
            f"ForeignInstantiate: instance of {what} not filled: {why}",
        )

        return false
    }

    /// `shell` was filled for some TU; if that TU comes after the caller's
    /// in import order, the caller re-makes the fill's registry requests,
    /// so homes and worklist order are what they would have been had the
    /// caller filled it first, as a one-thread run does. Cheap when
    /// it does nothing: no Sema rank on this thread, or no earlier demand.
    priv fn _rerequest(self, shell: *Decl, fid: i64, alt: unsafe *HeaderSet) {
        if *sema_mint_rank() == u64::MAX {
            return
        }

        var *e? = self._instances->entry_of(shell)
        if e == &null {
            return
        }

        self._instances->rerequest(e, fid, unsafe (alt as unsafe *void))
    }

    priv fn _fill_locked(self,
                         shell: *Decl,
                         sink:  *BufferedDiagSink?,
                         fid:   i64,
                         alt:   unsafe *HeaderSet,
                         why:   unsafe *string) -> FillResult {
        // 1. who owns the pattern.
        var *prim? = decl_instantiated_from(shell)
        if prim == &null {
            (*why) = "no pattern"
            return FillResult::Failed
        }

        var unsafe *hs = unsafe (decl_origin_set(prim) as unsafe *HeaderSet)
        if hs == &null {
            (*why) = "primary has no header set"
            return FillResult::Failed
        }

        // A set's clang instance lives until HeaderSetCache::release_all,
        // after every TU's sema. A fill past that is a pass looking into an
        // instance after Checked: a schedule bug, never the user's.
        if !hs->alive() {
            kairo::std::ice_fail(
                "ForeignInstantiate: fill after the primary's header set was released",
            )
        }

        var unsafe *cctx  = hs->ast()
        var unsafe *csema = hs->sema()
        if cctx == &null || csema == &null {
            (*why) = "header set has no AST / Sema"
            return FillResult::Failed
        }

        var unsafe *ct = TypeExport::class_template_of(
            unsafe (decl_clang(prim) as unsafe *clang::Decl),
        )

        if ct == &null {
            (*why) = "primary is not a class template"
            return FillResult::Failed
        }

        var *t? = self._hindex->target_for_fid(decl_origin_fid(prim))
        if t == &null {
            (*why) = "primary's header has no import target"
            return FillResult::Failed
        }

        // The shell's own spec_args are empty by design; its args are the
        // registry entry's (canonical, parameter order, defaults filled).
        var *e? = self._instances->entry_of(shell)
        if e == &null {
            (*why) = "not a registry instance"
            return FillResult::Failed
        }

        // Where a Kairo instance a stand-in names is homed (TypeExport::
        // home_fid): the demanding TU, else the TU that named the shell.
        var home = if (fid >= 0) => (fid) else => (e->home_fid)

        var r = self._fill_in(shell, sink, home, hs, ct, t, e, why)
        if r != FillResult::Unspelled {
            return r
        }

        // The primary's set could not spell an argument. The primary is the
        // FIRST set to import its header, not the one that named the
        // instance: with UTF8View.k ahead of PartitionQueue.k in one build,
        // `vector` was UTF8View's set's, which never includes Thread.hh, so
        // `vector<SeqCell<Task, 64>>` had no spelling there and every
        // `size_type` member stayed opaque (`_buf[i]` was SC063E). The
        // demanding TU's own set names the instance in its source, so it
        // usually sees every argument's header too: re-find the template
        // there and fill through it. The shell then belongs to that set, as
        // one imported from it would.
        if alt == &null || alt == hs || !alt->alive() {
            return r
        }

        if alt->ast() == &null || alt->sema() == &null {
            return r
        }

        var first = why->copy()
        var ax = TypeExport(
            alt->ast(),
            alt->sema(),
            unsafe (alt as unsafe *void),
        )

        var unsafe *act = ax.refind_template(ct)
        if act == &null {
            return r
        }

        e->fill_used_alt = true // InstantiationRegistry::rerequest; under `_mu`.
        r                = self._fill_in(shell, sink, home, alt, act, t, e, why)
        if r == FillResult::Unspelled {
            (*why) = f"{first}; also in the demanding TU's set"
        }

        return r
    }

    /// Steps 2-6 of a fill, in `hs`'s AST with `ct` its template. Unspelled
    /// when an argument has no clang spelling in this set or the set only
    /// declares the template (the caller may retry in another). A failure's
    /// reason goes to `why`, the caller's own.
    priv fn _fill_in(self,
                     shell: *Decl,
                     sink:  *BufferedDiagSink?,
                     home:  i64,
                     hs:    unsafe *HeaderSet,
                     ct:    unsafe *clang::ClassTemplateDecl,
                     t:     *HeaderTarget,
                     e:     *InstanceEntry,
                     why:   unsafe *string) -> FillResult {
        var unsafe *cctx  = hs->ast()
        var unsafe *csema = hs->sema()

        // Everything from here asks clang::Sema, including spelling the args:
        // a nested instance argument is itself a CheckTemplateIdType.
        var slock = kairo::std::LockGuard(*hs->sema_lock())

        // clang's diagnostics for this fill (a static_assert in the
        // pattern, an undefined specialization it names) go to the TU that
        // demanded it, through the engine, with spans in the header.
        var da: unsafe *ClangDiagAdapter = &null
        if sink != &null {
            da = hs->begin_diag(sink)
        }

        finally {
            hs->end_diag(da)
        }

        // 2. the specialization. When the shell was imported FROM one in this
        //    set's AST, that decl is the answer: the Kairo args are lossy
        //    (ForeignRegistry::note_spec) and re-spelling them can name a
        //    different specialization. Otherwise spell the args in THIS
        //    set's AST and ask for the template-id.
        var ty = clang::QualType()
        var unsafe *hint = unsafe (self._reg->spec_of(shell) as unsafe *clang::ClassTemplateSpecializationDecl)
        if hint != &null {
            // A decl of another set's AST is not usable here.
            var unsafe *hint_ctx = unsafe &hint->getASTContext()
            if hint_ctx == cctx {
                ty = clang::QualType::getFromOpaquePtr(
                    (cctx->getCanonicalTagType(hint)).getAsOpaquePtr(),
                )
            }
        }

        if ty.isNull() {
            var tx = TypeExport(cctx, csema, unsafe (hs as unsafe *void))
            tx.reg       = self._reg
            tx.psym      = self.psym
            tx.instances = self._instances
            tx.home_fid  = home
            var qs: llvm::SmallVector<clang::TemplateArgument, 8>
            for var i: usize = 0; i < e->args.size(); ++i {
                var a = tx.to_clang_arg(ct, i, e->args[i], &qs)
                if a.isNull() {
                    (*why) = f"template argument {i} has no clang spelling in phase A"
                    return FillResult::Unspelled
                }

                qs.push_back(a)
            }

            ty = tx.template_id(ct, qs)
            if ty.isNull() {
                (*why) = "clang rejected the template-id"
                return FillResult::Failed
            }
        }

        // 3. complete. RequireCompleteType is what instantiates the class
        //    definition: member DECLARATIONS, which is all sema needs.
        //    Member function bodies stay pending; phase B instantiates those
        //    itself from the PCH.
        //    isCompleteType, not RequireCompleteType: an instance of a
        //    template the header only declares (libc++'s `__value_type<K,
        //    V>`, a tag map's __tree is parameterized on and never
        //    completes) is legal C++ as long as nothing needs it complete,
        //    and a fill is often speculative: ClassLifecycle reads the
        //    facts of every template argument of a field's type. Asked to
        //    REQUIRE it, clang reported "implicit instantiation of undefined
        //    template" (CL001E) for a `map<i32, i32>` class field nobody
        //    used. Errors inside an instantiation that does happen (a
        //    static_assert in the pattern) are still clang's to report.
        var *diags = &csema->getDiagnostics()
        var before = diags->getNumErrors()
        // An instance with a class-type argument this set only declares
        // (`DenseMapPair<GlobalDecl, V>` named by DenseMapBase's members while
        // ASTContext.h forward-declares GlobalDecl) is often named only, never
        // used: clang itself would never complete it. Completing it here is a
        // hard error in libc++ (`pair` field of incomplete type) that no
        // importer asked for, so the attempt is silent and the instance stays
        // unfilled. Any other fill keeps clang's diagnostics.
        var quiet = false
        var unsafe *qspec = llvm::dyn_cast_or_null<clang::ClassTemplateSpecializationDecl>(
            ty->getAsCXXRecordDecl(),
        )

        if qspec != &null {
            var qargs = qspec->getTemplateArgs().asArray()
            for var qi: usize = 0; qi < qargs.size(); ++qi {
                if qargs[qi].getKind() != clang::TemplateArgument::Type {
                    continue
                }

                var unsafe *qrd = qargs[qi].getAsType()->getAsCXXRecordDecl()
                if qrd != &null
                    && qrd->getDefinition() == &null
                    && !llvm::isa<clang::ClassTemplateSpecializationDecl>(qrd) {
                    quiet = true
                    break
                }
            }
        }

        var was_quiet = diags->getSuppressAllDiagnostics()
        if quiet {
            diags->setSuppressAllDiagnostics(true)
        }

        var incomplete = !csema->isCompleteType(ct->getLocation(), ty)
        if quiet {
            diags->setSuppressAllDiagnostics(was_quiet)
            var unsafe *qd = ty->getAsCXXRecordDecl()
            if qd != &null && qd->isInvalidDecl() {
                (*why) = "clang could not complete the specialization"
                return FillResult::Failed
            }
        }

        if incomplete || diags->getNumErrors() > before {
            (*why) = "clang could not complete the specialization"
            // Incomplete with no error is this SET's gap, not the instance's:
            // the primary is the FIRST set to import its header, and there
            // the template may be only declared (a set that reaches
            // `SmallString` through <DependencyDirectivesScanner.h>'s
            // forward declaration, while the demanding TU includes
            // SmallString.h). The caller retries in the demanding TU's set;
            // without that, `s.size()` on a SmallString was R025E.
            // An error means the pattern itself rejected these arguments,
            // which no other set changes.
            if !(diags->getNumErrors() > before) {
                return FillResult::Unspelled
            }

            return FillResult::Failed
        }

        var unsafe *spec = llvm::dyn_cast_or_null<clang::ClassTemplateSpecializationDecl>(
            ty->getAsCXXRecordDecl(),
        )

        if spec == &null {
            (*why) = "completed type is not a class template specialization"
            return FillResult::Failed
        }

        // 4. import, in fill mode: every decl lands in the primary's header,
        //    the specialization itself maps to the shell.
        var di = self._hindex->importer_for(hs)
        var ti = self._hindex->type_importer_for(hs, t->ctx, t->fid)
        // The instance's pointer arguments keep the flavour they were written
        // with (`vector<*Node>` hands out `*Node`, not `unsafe *Node`):
        // TypeImport::note_pointer_arg. Spelled again here because the hint
        // path above never spelled them.
        var px = TypeExport(cctx, csema, unsafe (hs as unsafe *void))
        px.reg       = self._reg
        px.psym      = self.psym
        px.instances = self._instances
        px.home_fid  = home
        // A sibling argument with the same canonical C++ type must be seen
        // too, or it is mistaken for the one that was noted.
        var any_noted = false
        for var i: usize = 0; i < e->args.size(); ++i {
            if TypeImport::has_pointer_arg(e->args[i]) {
                any_noted = true
            }
        }

        for var i: usize = 0; i < e->args.size(); ++i {
            if !any_noted {
                continue
            }

            var *ab? = dyn_cast_if_present<BuiltinType>(
                canon_unqual(e->args[i]),
            )

            if ab == &null && !TypeImport::has_pointer_arg(e->args[i]) {
                continue
            }

            ti.note_pointer_arg(e->args[i], px.to_clang(e->args[i]))
        }

        // A VARIANT: another Kairo instance already owns this clang
        // specialization (`vector<u64>` beside `vector<usize>`, both
        // `vector<unsigned long>` to clang). It shares the specialization
        // but not the members, whose types follow each instance's own
        // arguments (DeclImport's VariantFill). The spec's own USR maps to
        // this shell inside the fill, so `const vector&` is this instance.
        var own_usr: llvm::StringMap<*Decl>
        var variant: unsafe *llvm::StringMap<*Decl> = &null
        var spec_usr                                = TypeImport::usr_of(spec)
        if !spec_usr.empty() {
            var *owner? = self._reg->find((spec_usr).str())
            if owner != &null && owner != shell {
                own_usr.try_emplace((spec_usr).str(), shell)
                variant     = unsafe &own_usr
                ti.fill_usr = variant
            }
        }

        di.begin_fill(
            t,
            NameLookup::context_of(shell),
            unsafe (spec as unsafe *clang::Decl),
            variant,
        )

        var pairs: [(unsafe *void, *Decl)]
        self._hindex->walk_declare(spec, &di, &pairs)
        self._complete_nested(csema, cctx, &di, &pairs)
        for var i: usize = 0; i < pairs.size(); ++i {
            di.define(
                unsafe (pairs[i].0 as unsafe *clang::Decl),
                pairs[i].1,
                &ti,
            )
        }

        di.define_instance(spec, shell, &ti)

        // 5. the shell becomes an imported decl: EmitIR spells it by the
        //    specialization's full name, and the registry maps the spec's
        //    USR to it so a later import naming the spec finds this node.
        var usr = TypeImport::usr_of(spec)
        var sp = ti.spelling(
            clang::QualType::getFromOpaquePtr(
                (cctx->getCanonicalTagType(spec)).getAsOpaquePtr(),
            ),
        )

        decl_set_imported(
            shell,
            unsafe (spec as unsafe *void),
            string(
                unsafe ((usr.data() as unsafe *const u8) as *const u8),
                usr.size(),
            ),
            sp,
            unsafe (hs as unsafe *void),
            t->fid,
        )

        if !usr.empty() {
            self._reg->put((usr).str(), shell)
        }

        // 6. freeze what the fill created, THEN publish. The shell's
        //    ForeignFill is the fast path's state and must be the last write:
        //    decl_publish_fill is the release store fill()'s acquire load
        //    pairs with.
        di.end_fill()
        decl_publish_fill(shell, ForeignFill::Filled)
        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"ForeignInstantiate: filled {sp}: {di.n_declared} decl(s) declared, {di.n_defined} defined, {ti.n_opaque} opaque type(s)",
        )

        return FillResult::Filled
    }

    /// Whether clang's own template argument deduction and substitution
    /// keep the imported function template `f` as a candidate for a call
    /// with these arguments: 1 kept, 0 removed (`why` says by what), 2
    /// removed over a Kairo record's stand-in (soft: see below), -1
    /// undecided: the arguments or the template have no clang spelling
    /// here, or clang's DEDUCTION (not substitution) disagreed with Kairo's.
    ///
    /// Why clang and not Kairo's own deduction: a C++ overload set is told
    /// apart by substitution failure ([temp.deduct]/8), as in `enable_if_t<...>
    /// = 0` on a defaulted parameter (libc++'s three `make_unique`s), on the
    /// return type, on a parameter, `void_t`, decltype, a requires-clause.
    /// Each is an expression over the deduced arguments that only C++'s
    /// template machinery can evaluate, and clang is in-process with the
    /// header's AST. Kairo deduces first (the candidate's rank and bindings
    /// are its), then clang deduces again from the same arguments, spelled
    /// as opaque expressions of their types and value categories, as
    /// AddTemplateOverloadCandidate does for the call EmitIR writes.
    ///
    /// Only a substitution-class failure removes the candidate. These are
    /// SubstitutionFailure, ConstraintsNotSatisfied, InvalidExplicitArguments:
    /// C++'s SFINAE verdicts. A deduction mismatch is left to Kairo's own
    /// deduction, which already judged the same arguments with its
    /// conversions; overruling it there would make an export gap (an
    /// argument TypeExport spells approximately) look like the user's error.
    ///
    /// `explicit_args` are the call's written generic arguments, `arg_tys`
    /// / `arg_cats` the call arguments in C++ order with no implicit object,
    /// each the argument's value type (a literal's default) and category.
    /// Takes `_mu` then the set's sema_lock(), the fill order.
    ///
    /// `ret`, when `want_ret`, receives the specialization's return type as
    /// clang substituted it, imported: the one source for a return type
    /// Kairo imported opaque (`enable_if_t<..., int>`, `-> decltype(...)`).
    /// `fid` is the calling TU (-1 none), as for fill(); `alt_set` its own
    /// HeaderSet (null for none), the retry when `f`'s set cannot spell the
    /// arguments. `spec` / `spec_set` receive the clang specialization a
    /// success deduced and the set it lives in (cxx_moves_out reads its body).
    /// The answer is a CxxDeduce. With `proof` nothing is reported, and Kept
    /// means C++ keeps the template for certain: an answer that read a Kairo
    /// record through its stand-in, or met a hard error, is NoAnswer.
    fn deduce_call(self,
                   f:               *Decl,
                   explicit_args:   unsafe *[*Type],
                   arg_tys:         unsafe *[*Type],
                   arg_cats:        unsafe *[Expr::ValueCategory],
                   sink:            *BufferedDiagSink,
                   why:             unsafe *string,
                   want_ret:        bool,
                   @inout ret:      *Type?,
                   @inout spec:     unsafe *void,
                   @inout spec_set: unsafe *void,
                   fid:             i64 = -1,
                   alt_set:         unsafe *void = &null,
                   conv_at:         unsafe *[usize] = &null,
                   proof:           bool = false) -> i8 {
        var unsafe *cd = unsafe (decl_clang(f) as unsafe *clang::Decl)
        if cd == &null {
            return CxxDeduce::NoAnswer as i8
        }

        var unsafe *ftd = llvm::dyn_cast<clang::FunctionTemplateDecl>(cd)
        if ftd == &null {
            var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(cd)
            if fd != &null {
                ftd = fd->getDescribedFunctionTemplate()
            }
        }

        if ftd == &null {
            return CxxDeduce::NoAnswer as i8
        }

        // A member template of a class template's PATTERN: its enclosing
        // arguments are not known, so there is nothing concrete to deduce.
        // A filled instance's members are concrete and take the path below.
        if ftd->getDeclContext()->isDependentContext() {
            return CxxDeduce::NoAnswer as i8
        }

        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if hs == &null || !hs->alive() {
            return CxxDeduce::NoAnswer as i8
        }

        if hs->ast() == &null || hs->sema() == &null {
            return CxxDeduce::NoAnswer as i8
        }

        var unsafe *alt                = unsafe (alt_set as unsafe *HeaderSet)
        var        lock                = kairo::std::LockGuard(self._mu)
        var        opaque              = false
        var        found: unsafe *void = &null
        var r = self._deduce_in(
            f,
            ftd,
            hs,
            *explicit_args,
            *arg_tys,
            *arg_cats,
            sink,
            &*why,
            want_ret,
            &ret,
            fid,
            &opaque,
            conv_at,
            &found,
            proof,
        )

        if r == CxxDeduce::Kept && found != &null {
            spec     = found
            spec_set = unsafe (hs as unsafe *void)
        }

        // The function's set is the FIRST to import its header, not the
        // caller's: `std::move` belongs to whichever set reached <utility>
        // first, and that set may never include llvm/Support/Error.h. There
        // `std::move(err)` spelled its argument as an opaque blob, so the
        // return type clang substitutes (`remove_reference_t<T>&&`) was never
        // imported and the call typed as `<ffi type>&&`; every `consumeError(
        // std::move(err))` then had no overload. The calling TU's own
        // set names the argument's type in its source, so it usually sees its
        // header: re-find the template there and deduce again, as a fill
        // retries an instance. Only an answer the first set could not
        // give is taken from the retry; a firm verdict there stands.
        var unspelled = r == CxxDeduce::NoAnswer || r == CxxDeduce::Kept && want_ret && opaque
        if !unspelled || alt == &null || alt == hs || !alt->alive() {
            return r as i8
        }

        if alt->ast() == &null || alt->sema() == &null {
            return r as i8
        }

        var ax = TypeExport(
            alt->ast(),
            alt->sema(),
            unsafe (alt as unsafe *void),
        )

        var unsafe *aftd = ax.refind_function_template(ftd)
        if aftd == &null {
            return r as i8
        }

        var aret:   *Type?       = null
        var awhy                 = ""
        var aopaque              = false
        var afound: unsafe *void = &null
        var r2 = self._deduce_in(
            f,
            aftd,
            alt,
            *explicit_args,
            *arg_tys,
            *arg_cats,
            sink,
            &awhy,
            want_ret,
            &aret,
            fid,
            &aopaque,
            conv_at,
            &afound,
            proof,
        )

        if r2 == CxxDeduce::Kept && afound != &null && (r == CxxDeduce::NoAnswer || spec == &null) {
            spec     = afound
            spec_set = unsafe (alt as unsafe *void)
        }

        // aret is null whenever the retry gives no return type (no answer,
        // a rejection, or !want_ret); callers test ret before reading it
        if r == CxxDeduce::NoAnswer {
            *why = awhy.copy()
            ret  = aret
            return r2 as i8
        }

        if r2 == CxxDeduce::Kept && aret != &null {
            ret = aret
        }

        return r as i8
    }

    /// deduce_call's work in one set: `ftd` is the template as `hs`'s AST
    /// declares it. `opaque` reports that an argument had no spelling there
    /// but an opaque blob, so no return type was imported. Under `_mu`.
    priv fn _deduce_in(self,
                       f:                   *Decl,
                       ftd:                 unsafe *clang::FunctionTemplateDecl,
                       hs:                  unsafe *HeaderSet,
                       const explicit_args: [*Type],
                       const arg_tys:       [*Type],
                       const arg_cats:      [Expr::ValueCategory],
                       sink:                *BufferedDiagSink?,
                       @inout why:          string,
                       want_ret:            bool,
                       @inout ret:          *Type?,
                       fid:                 i64,
                       @inout opaque:       bool,
                       conv_at:             unsafe *[usize],
                       @inout found:        unsafe *void,
                       proof:               bool) -> CxxDeduce {
        var unsafe *cctx  = hs->ast()
        var unsafe *csema = hs->sema()
        var        slock  = kairo::std::LockGuard(*hs->sema_lock())
        // A hard error outside the immediate context (a static_assert in a
        // trait the condition instantiates) is the program's error in C++
        // too; it goes to the calling TU like a fill's.
        var da: unsafe *ClangDiagAdapter = &null
        if sink != &null {
            da = hs->begin_diag(sink)
        }

        finally {
            hs->end_diag(da)
        }

        var tx = TypeExport(cctx, csema, unsafe (hs as unsafe *void))
        tx.reg               = self._reg
        tx.psym              = self.psym
        tx.instances         = self._instances
        tx.home_fid          = fid // `fid`: the calling TU, which a Kairo instance spelled here is homed in.
        tx.allow_opaque_args = true // see TypeExport::allow_opaque_args; a removal over a blob is soft (below).
        var        loc  = ftd->getLocation()
        var unsafe *tpl = ftd->getTemplateParameters()

        var ali = clang::TemplateArgumentListInfo(loc, loc)
        var prior: llvm::SmallVector<clang::TemplateArgument, 8>
        for var i: usize = 0; i < explicit_args.size(); ++i {
            var a = tx.to_clang_arg_of(tpl, i, (explicit_args)[i], prior)
            if a.isNull() {
                return CxxDeduce::NoAnswer
            }

            if !tx.add_arg_loc(&ali, a, loc) {
                return CxxDeduce::NoAnswer
            }

            prior.push_back(a)
        }

        // Each argument as an expression of its type and category, which is
        // all [temp.deduct.call] reads of one. Allocated in the set's
        // ASTContext: the deduction's bookkeeping may keep pointers to them.
        var exprs: llvm::SmallVector<unsafe *clang::Expr, 8>
        for var i: usize = 0; i < arg_tys.size(); ++i {
            var q = tx.to_clang((arg_tys)[i])
            if q.isNull() {
                return CxxDeduce::NoAnswer
            }

            var vk = clang::VK_PRValue
            if (arg_cats)[i] == Expr::ValueCategory::LValue {
                vk = clang::VK_LValue
            }

            if (arg_cats)[i] == Expr::ValueCategory::XValue {
                vk = clang::VK_XValue
            }

            var unsafe *mem = cctx->Allocate(
                sizeof(clang::OpaqueValueExpr),
                alignof(clang::OpaqueValueExpr) as u32,
            )

            var *e = __builtin_construct_at<clang::OpaqueValueExpr>(
                unsafe (mem as unsafe *u8),
                loc,
                q,
                vk,
                clang::OK_Ordinary,
                unsafe (&null as unsafe *clang::Expr),
            )

            exprs.push_back(unsafe (e as unsafe *clang::Expr))
        }

        // An argument class this set only forward-declares (`ofstream` in
        // the set of <ostream>, where <__fwd/fstream.h> declares it and
        // <fstream> was never included): a constraint reading it
        // (`is_base_of<ios_base, basic_ofstream<char>>` in `operator<<(
        // _Stream&&, const _Tp&)`) is a hard libc++ error clang would never
        // raise for a caller that included <fstream>. The attempt is silent
        // and, unless it succeeds anyway, undecided so the demanding TU's
        // set deduces it again (the same rule as a fill's).
        var quiet_args = proof
        for var qi: usize = 0; qi < exprs.size(); ++qi {
            var qt = exprs[qi]->getType().getNonReferenceType()
            while qt->isPointerType() {
                qt = qt->getPointeeType()
            }

            var unsafe *qrd = qt->getAsCXXRecordDecl()
            if qrd == &null {
                continue
            }

            var unsafe *qspec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
                qrd,
            )

            var unsafe *qdef = qrd->getDefinition()
            if qdef == &null && qspec != &null {
                // An implicit instance is complete when its template's pattern
                // is defined: clang instantiates it on demand.
                var unsafe *qpat = qspec->getSpecializedTemplate()->getTemplatedDecl()
                if qpat->getDefinition() != &null {
                    continue
                }
            }

            if qdef == &null {
                quiet_args = true
                break
            }
        }

        var info = clang::sema::TemplateDeductionInfo(loc, 0)
        var spec: unsafe *clang::FunctionDecl             = &null
        var eap:  unsafe *clang::TemplateArgumentListInfo = &null
        if explicit_args.size() > 0 {
            eap = unsafe &ali
        }

        var *qdiags         = &csema->getDiagnostics()
        var args_were_quiet = qdiags->getSuppressAllDiagnostics()
        if quiet_args {
            qdiags->setSuppressAllDiagnostics(true)
        }

        // The trap counts errors even while diagnostics are suppressed, and an
        // immediate-context SFINAE failure is never one (Sema captures it), so
        // it tells a hard error from a template's own substitution failure.
        var trap = clang::DiagnosticErrorTrap(&*qdiags)
        // No non-dependent conversion check: Kairo ranked every argument
        // against its parameter already, with its own conversions.
        var r = csema->DeduceTemplateArguments(
            ftd,
            eap,
            llvm::ArrayRef<unsafe *clang::Expr>(exprs),
            &spec,
            &info,
            false,
            false,
            false,
            clang::QualType(),
            clang::Expr::Classification(),
            false,
            llvm::function_ref<fn (llvm::ArrayRef<clang::QualType>, bool) -> bool>(
                fn (ps: llvm::ArrayRef<clang::QualType>, only: bool) -> bool { return false },
            ),
        )

        opaque = tx.used_opaque
        if quiet_args {
            qdiags->setSuppressAllDiagnostics(args_were_quiet)
            // Only a HARD error (an incomplete class read by a trait) makes
            // the verdict unreliable. A SFINAE removal over an incomplete
            // argument is clang's own answer: `make_unique<PCHGenerator>(
            // module_cache_ref)` drops the bounded-array overload by its
            // `enable_if` whatever ModuleCache's completeness. Other
            // failure classes fall to the checks below.
            if (proof || r != clang::TemplateDeductionResult::Success) && trap.hasErrorOccurred() {
                return CxxDeduce::NoAnswer
            }
        }

        if proof && tx.used_standin {
            return CxxDeduce::NoAnswer
        }

        // `conv_at`: arguments Kairo passed on unchecked because their
        // parameter is opaque until substituted (`format_string<T...>`).
        // The specialization's own parameter is now concrete; C++ takes the
        // argument iff an implicit conversion sequence exists, which clang
        // builds. A consteval constructor is only checked at the emitted
        // call, where the literal is a literal.
        if r == clang::TemplateDeductionResult::Success && spec != &null && conv_at != &null {
            for var ci: usize = 0; ci < conv_at->size(); ++ci {
                var k = (*conv_at)[ci]
                if k >= exprs.size() || k >= (spec->getNumParams() as usize) {
                    continue
                }

                var pq = spec->getParamDecl(k as u32)->getType()
                var cw = qdiags->getSuppressAllDiagnostics()
                qdiags->setSuppressAllDiagnostics(true)
                var ctrap = clang::DiagnosticErrorTrap(&*qdiags)
                var bad   = false
                if pq->isReferenceType() {
                    // TryImplicitConversion knows no reference binding
                    bad = !csema->CanPerformCopyInitialization(
                        clang::InitializedEntity::InitializeParameter(
                            &*cctx,
                            pq,
                            false,
                        ),
                        clang::ExprResult(exprs[k]),
                    )
                } else {
                    var ics = csema->TryImplicitConversion(
                        exprs[k],
                        pq,
                        false,
                        clang::Sema::AllowedExplicit::None,
                        true,
                        false,
                        false,
                    )

                    bad = ics.isBad()
                }

                qdiags->setSuppressAllDiagnostics(cw)
                if bad || ctrap.hasErrorOccurred() {
                    (why) = f"argument {k + 1} does not convert to the parameter C++ substituted"
                    return CxxDeduce::Rejected
                }
            }
        }

        if r == clang::TemplateDeductionResult::Success {
            found = unsafe (spec as unsafe *void)
            if want_ret && spec != &null && !tx.used_opaque {
                // `decltype(auto)` / `auto` (llvm::dyn_cast, cast, isa): the
                // specialization's declared return type is the placeholder
                // until its body is instantiated, and imported as such it is
                // opaque: `dyn_cast<TagDecl>(nd)` typed as nothing, so
                // every `->` on it was R027E. clang deduces it as it would
                // at a call: by instantiating the definition, quietly (a
                // failure leaves the placeholder, and the call untyped).
                if spec->getReturnType()->getContainedDeducedType() != &null {
                    csema->DeduceReturnType(spec, loc, false)
                }

                var *t? = self._hindex->target_for_fid(decl_origin_fid(f))
                if t != &null {
                    var ti = self._hindex->type_importer_for(hs, t->ctx, t->fid)
                    ret = ti._import(spec->getReturnType())
                }
            }

            return CxxDeduce::Kept
        }

        if r != clang::TemplateDeductionResult::ConstraintsNotSatisfied
            && r != clang::TemplateDeductionResult::SubstitutionFailure
            && r != clang::TemplateDeductionResult::InvalidExplicitArguments {
            kairo::Logger::info(
                kairo::Logger::Stage::Driver,
                f"ForeignInstantiate: clang's deduction of {kairo::std::from_std_string<string>(ftd->getQualifiedNameAsString())} disagreed with Kairo's (result {(r as i32)}); Kairo's verdict kept",
            )

            return CxxDeduce::NoAnswer
        }

        // A removal that read a Kairo record through its stand-in (fields,
        // no methods: TypeExport::used_standin) may be the stand-in's fault
        // (`IndexableBuffer<RingBuf<i32>>` probes `len()`, which only the
        // real record has) or may not be (`make_unique<Cp>`'s array
        // overloads fail on `Cp` being no array, which the stand-in shows
        // truly). So it is a SOFT removal: the candidate loses to any firm
        // one it ties, and stands when nothing else does.
        var verdict = if (tx.used_standin) => (CxxDeduce::SoftRejected) else => CxxDeduce::Rejected
        if r == clang::TemplateDeductionResult::ConstraintsNotSatisfied {
            (why) = "its constraints are not satisfied"
            return verdict
        }

        (why) = "substitution failure"
        if info.hasSFINAEDiagnostic() {
            // getStringArg is not const; the diagnostic is ours to read.
            var unsafe *pd = unsafe ((&info.peekSFINAEDiagnostic()) as unsafe *clang::PartialDiagnosticAt)
            var *d = &(*pd).second
            // clang's own note for a failed enable_if condition
            // (DiagnoseBadDeduction): the error text reads "'enable_if'
            // cannot be used to disable this declaration", which is what a
            // hard error would say, not why this candidate went.
            if d->getDiagID() == (clang::diag::err_typename_nested_not_found_requirement as u32) {
                var req = d->getStringArg(0)
                (why) = f"requirement '{string(unsafe ((req.data() as unsafe *const u8) as *const u8), req.size())}' was not satisfied"
                return verdict
            }

            if d->getDiagID() == (clang::diag::err_typename_nested_not_found_enable_if as u32) {
                (why) = "disabled by 'enable_if'"
                return verdict
            }

            var buf: llvm::SmallString<128>
            d->EmitToString(&csema->getDiagnostics(), &buf)
            if buf.size() > 0 {
                (why) = f"substitution failure: {string(unsafe ((buf.data() as unsafe *const u8) as *const u8), buf.size())}"
            }
        }

        return verdict
    }

    /// The function some header of the build declares as C's `name` at file
    /// scope, or null. The importing file need not be this one: every TU
    /// compiles beside all the build's headers, so a Kairo `ffi "c"`
    /// declaration of that name redeclares it there. Null for a system
    /// header's: clang lets a redeclaration of one leave `noexcept` out,
    /// and whether it is written there differs between C libraries.
    fn header_c_function(self, const name: string) -> *FunctionDecl? {
        var usr = "c:@F@" + name
        var *f? = dyn_cast_if_present<FunctionDecl>(
            self._reg->find(kairo::sref(usr)),
        )

        if f == &null {
            return &null
        }

        // Under the set lock, for decl_purity's reason.
        var unsafe *cd = decl_clang(f)
        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if cd == &null || hs == &null {
            return f
        }

        var        slock = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *d    = unsafe (cd as unsafe *clang::Decl)
        var unsafe *csm  = unsafe &d->getASTContext().getSourceManager()
        return if (csm->isInSystemHeader(d->getLocation())) => (&null) else => f
    }

    /// What clang says of the imported function `f`'s side effects (see
    /// Native/ClangPurity.k): 0 none, 1 const, 2 pure.
    ///
    /// Invariant: Sema threads never read clang's AST outside the owning
    /// set's sema_lock(). The answer walks the redeclaration chain, and a
    /// chain is not immutable data: a fill on another pool thread runs
    /// clang::Sema in the same ASTContext (instantiating members, adding
    /// redeclarations, completing lazy chain links), so an unlocked walk
    /// read a half-written link and called through null. Only the
    /// set lock, not `_mu`: nothing here allocates on the Kairo side, and
    /// taking the set lock alone keeps the `_mu`-then-set order intact.
    ///
    /// `spec`, when not null, is the clang specialization the call selected
    /// (CallExpr::cxx_spec) and `spec_set` its HeaderSet: the answer is that
    /// function's. A template with no selected specialization answers 0. A
    /// specialization is read only through `f`'s own set, whose release is
    /// seen on `f`.
    pub static fn decl_purity(f:        *Decl,
                              spec:     unsafe *void = &null,
                              spec_set: unsafe *void = &null) -> u8 {
        var unsafe *cd = decl_clang(f)
        if cd == &null {
            return 0
        }

        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if spec != &null {
            if unsafe (spec_set as unsafe *HeaderSet) != hs {
                return 0
            }

            cd = spec
        }

        if hs == &null {
            return clang_decl_purity(cd)
        }

        // Not alive(): that may revive a released set, a rebuild this read
        // must never trigger. Nor is it needed: a set that declarations point
        // into is released only by release_all, once no Sema reads them.
        var slock = kairo::std::LockGuard(*hs->sema_lock())
        return clang_decl_purity(cd)
    }

    /// Whether the imported function `f` has C language linkage (clang's
    /// isExternC: an `extern "C"` one in a namespace too) and no exception
    /// specification at all: `noexcept(false)` and `throw(...)` are
    /// specifications, and such a function may unwind. Under the set lock, as
    /// decl_purity: the answer walks the redeclaration chain.
    pub static fn decl_c_unspecified(f: *FunctionDecl?) -> bool {
        var unsafe *cd = decl_clang(f)
        if cd == &null {
            return false
        }

        var unsafe *fd = llvm::dyn_cast_or_null<clang::FunctionDecl>(
            unsafe (cd as unsafe *clang::Decl),
        )

        if fd == &null {
            return false
        }

        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if hs == &null {
            return fd->isExternC() && fd->getExceptionSpecType() == clang::EST_None
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        return fd->isExternC() && fd->getExceptionSpecType() == clang::EST_None
    }

    /// Whether the imported function `f` is one of the C library's that clang
    /// knows by name (`abs`, `strlen`) and takes a fixed number of arguments.
    /// Under the set lock, as decl_purity: the answer walks the redeclaration
    /// chain.
    pub static fn decl_c_library(f: *FunctionDecl?) -> bool {
        var unsafe *cd = decl_clang(f)
        if cd == &null {
            return false
        }

        var unsafe *fd = llvm::dyn_cast_or_null<clang::FunctionDecl>(
            unsafe (cd as unsafe *clang::Decl),
        )

        if fd == &null {
            return false
        }

        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if hs == &null {
            return fd->isExternC() && !fd->isVariadic() && fd->getBuiltinID() != 0
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        return fd->isExternC() && !fd->isVariadic() && fd->getBuiltinID() != 0
    }

    /// The path that clang's own type printer would write for the instance
    /// `shell`, from the preferred_name attribute of its template
    /// (`cxx::std::string_view` for `basic_string_view<char>`), "" when the
    /// shell was not imported from a specialization the attribute names. For
    /// a diagnostic that prints the type; never an identity or a mangled name.
    pub fn preferred_alias(self, shell: *Decl?) -> string {
        var p = if (shell != &null) => (self._reg->alias_of(unwrap!(shell))) else => ""
        return if (p.is_empty()) => (p) else => cxx_root_name() + "::" + p
    }

    /// The target attribute string the imported function `f` is declared
    /// with (Native/ClangTarget.k), "" without one; `always_inline` says
    /// whether the backend must inline it. Under the set lock, for
    /// decl_purity's reason.
    pub static fn decl_target(f: *Decl, @inout always_inline: bool) -> string {
        (always_inline) = false
        var unsafe *cd = decl_clang(f)
        if cd == &null {
            return ""
        }

        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if hs == &null {
            return clang_decl_target(cd, &always_inline)
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        return clang_decl_target(cd, &always_inline)
    }

    /// The imported function `f`'s enable_if state (an EnableIfState, see
    /// Native/ClangEnableIf.k), with a failed condition's message in `why`.
    /// Under the set lock, for decl_purity's reason, unless the import
    /// already saw there is none: almost no function has the attribute, and
    /// every imported candidate of every call is asked about.
    static fn decl_enable_if(f: *FunctionDecl, @inout why: string) -> u8 {
        if f->ffi_no_enable_if {
            return EnableIfState::None as u8
        }

        var unsafe *cd = decl_clang(f)
        if cd == &null {
            return EnableIfState::None as u8
        }

        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if hs == &null {
            return clang_enable_if(cd, &why)
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        return clang_enable_if(cd, &why)
    }

    /// Fills `_lib` from `hs`'s backend, once. Under `_mu`.
    priv fn _read_lib(self, hs: unsafe *HeaderSet) {
        if self._lib.ready || hs->backend() == &null {
            return
        }

        for *d in unwrap!(hs->backend())->library_roots(true) {
            self._lib.add(true, kairo::sref(*d))
        }

        for *d in unwrap!(hs->backend())->library_roots(false) {
            self._lib.add(false, kairo::sref(*d))
        }

        self._lib.ready = true
    }

    /// Does the C++ function `f` certainly copy the argument of type `arg`,
    /// a Kairo record that cannot be copied, that its parameter `idx` takes
    /// by `const T&`? False when its body does not tell
    /// (Native/ClangCopyWalk.k). `at` receives where the function is
    /// declared; `spec`, `spec_set` and the locks are cxx_moves_out's, and
    /// `fid` is the calling TU.
    fn cxx_copies(self,
                  f:         *Decl,
                  spec:      unsafe *void,
                  spec_set:  unsafe *void,
                  idx:       u32,
                  arg:       *Type?,
                  fid:       i64,
                  @inout at: SourceRange) -> bool {
        var unsafe *cd = unsafe (decl_clang(f) as unsafe *clang::Decl)
        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if spec != &null {
            cd = unsafe (spec as unsafe *clang::Decl)
            hs = unsafe (spec_set as unsafe *HeaderSet)
        }

        if cd == &null || hs == &null || !hs->alive() || hs->ast() == &null || hs->sema() == &null {
            return false
        }

        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(cd)
        if fd == &null || fd->isDependentContext() || fd->getDescribedFunctionTemplate() != &null {
            return false
        }

        var        lock  = kairo::std::LockGuard(self._mu)
        var        slock = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *rec  = CxxCopyWalk::borrowed(fd, idx)
        if rec == &null {
            return false
        }

        // The argument is that record, not one that converts to it.
        var tx = TypeExport(hs->ast(), hs->sema(), unsafe (hs as unsafe *void))

        tx.reg       = self._reg
        tx.psym      = self.psym
        tx.instances = self._instances
        tx.home_fid  = fid
        var q = tx.to_clang(arg)
        if q.isNull() || q->getAsCXXRecordDecl() == &null {
            return false
        }

        if q->getAsCXXRecordDecl()->getCanonicalDecl() != rec->getCanonicalDecl() {
            return false
        }

        self._read_lib(hs)
        var walk = CxxCopyWalk(
            hs->sema(),
            &self._moves,
            CXX_MOVE_DEPTH,
            const &self._lib,
        )

        if !walk.copies(fd, idx, rec) {
            return false
        }

        at = hs->token_range(
            hs->csm(),
            self._hindex->ksm(),
            unsafe &hs->ast()->getLangOpts(),
            fd->getLocation(),
            fd->getLocation(),
        )

        return true
    }

    /// C++ declares a deduction guide for the imported class template `d`.
    /// True as well when its declaration is no longer there to ask. Under
    /// the set lock, for decl_purity's reason.
    pub static fn has_deduction_guide(d: *Decl) -> bool {
        var unsafe *hs = unsafe (decl_origin_set(d) as unsafe *HeaderSet)
        if hs == &null {
            return true
        }

        var        slock = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *cd   = unsafe (decl_clang(d) as unsafe *clang::Decl)
        if cd == &null {
            return true
        }

        var unsafe *td = llvm::dyn_cast<clang::ClassTemplateDecl>(cd)
        var unsafe *rd = llvm::dyn_cast<clang::CXXRecordDecl>(cd)
        if rd != &null {
            td = rd->getDescribedClassTemplate()
        }

        if td == &null {
            return true
        }

        var name = td->getASTContext().DeclarationNames.getCXXDeductionGuideName(
            td,
        )

        // the ones clang makes from the constructors are implicit
        for g in td->getDeclContext()->getRedeclContext()->lookup(name) {
            if !g->isImplicit() {
                return true
            }
        }

        return false
    }

    /// Does the C++ function `f` move out of what its parameter `idx` (the
    /// clang index, -1 for the implicit object) refers to? `spec`, when not
    /// null, is the clang specialization the call selected (CallExpr::
    /// cxx_spec) and `spec_set` its HeaderSet; else `f`'s own clang decl is
    /// read. The walk is Native/ClangMoveWalk.k's; it instantiates bodies,
    /// so it runs under `_mu` and then the set's sema_lock(), the fill order,
    /// with the set's diagnostics quiet.
    fn cxx_moves_out(self,
                     f:        *Decl,
                     spec:     unsafe *void,
                     spec_set: unsafe *void,
                     idx:      i32) -> CxxMoveVerdict {
        var        v   = CxxMoveVerdict()
        var unsafe *cd = unsafe (decl_clang(f) as unsafe *clang::Decl)
        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if spec != &null {
            cd = unsafe (spec as unsafe *clang::Decl)
            hs = unsafe (spec_set as unsafe *HeaderSet)
        }

        if cd == &null
            || hs == &null
            || (!hs->alive())
            || hs->ast() == &null
            || hs->sema() == &null {
            return v
        }

        var        lock   = kairo::std::LockGuard(self._mu)
        var unsafe *csema = hs->sema()
        var        slock  = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *fd    = llvm::dyn_cast<clang::FunctionDecl>(cd)
        // A template the call's deduction never reached (a dependent
        // argument, a list literal): no instance to read.
        if fd == &null || fd->isDependentContext() || fd->getDescribedFunctionTemplate() != &null {
            v.why = CxxMoveUnknownWhy::NoInstance as u8
            return v
        }

        self._read_lib(hs)
        var walk = CxxMoveWalk(
            csema,
            &self._moves,
            CXX_MOVE_DEPTH,
            const &self._lib,
        )

        var a = walk.top(fd, idx)
        v.kind =      if (a.kind == 1) => (CxxMoveKind::Moves)
                 else if (a.kind == 2) => (CxxMoveKind::Unknown)
                 else if (a.kind == 3) => (CxxMoveKind::Assumed)
                 else => CxxMoveKind::None
        v.why         = a.why
        v.in_name     = a.in_name()
        v.blocker     = a.blocker_name()
        v.in_top      = a.inside == &null || a.in_is(fd)
        v.blocker_top = a.blocker == &null || a.blocker_is(fd)
        var unsafe *csm = hs->csm()
        var unsafe *hc  = hs->ast()
        if csm != &null && hc != &null {
            v.at = hs->token_range(
                csm,
                self._hindex->ksm(),
                unsafe &hc->getLangOpts(),
                a.begin,
                a.end,
            )
        }

        return v
    }

    /// The return type clang deduces for the imported non-template `f`
    /// declared `auto` / `auto*` / `decltype(auto)`, imported; null when it
    /// is not such a function or clang cannot deduce it. Asked at a call,
    /// never at import: deducing instantiates the body, and a header full of
    /// unused `auto` members (toml++'s node_view) must cost nothing.
    /// A template's specialization is deduce_call's (want_ret). The set's
    /// diagnostics are quiet: a body that does not compile for this
    /// instance is an error only where C++ would call it, and then the
    /// emitted call reports it.
    fn deduced_return(self, f: *Decl) -> *Type? {
        var unsafe *cd = unsafe (decl_clang(f) as unsafe *clang::Decl)
        if cd == &null {
            return &null
        }

        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(cd)
        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if fd == &null || hs == &null {
            return &null
        }

        // The cheap no first, under the set lock alone (decl_purity's order,
        // and no `_mu`, so a call of a non-`auto` function costs one
        // uncontended lock): DeduceReturnType below, on another thread,
        // rewrites fd's type with setType, so even this read races it
        // unlocked. The set is live: decl_purity says why.
        {
            var pre = kairo::std::LockGuard(*hs->sema_lock())
            if fd->getDescribedFunctionTemplate() != &null || fd->isDependentContext() {
                return &null
            }

            if fd->getReturnType()->getContainedDeducedType() == &null {
                return &null
            }
        }

        if (!hs->alive()) || hs->ast() == &null || hs->sema() == &null {
            return &null
        }

        var        lock   = kairo::std::LockGuard(self._mu)
        var unsafe *csema = hs->sema()
        var        slock  = kairo::std::LockGuard(*hs->sema_lock())
        var        *diags = &csema->getDiagnostics()
        var        was    = diags->getSuppressAllDiagnostics()
        diags->setSuppressAllDiagnostics(true)
        var trap = clang::DiagnosticErrorTrap(&*diags)
        var bad  = csema->DeduceReturnType(fd, fd->getLocation(), false)
        diags->setSuppressAllDiagnostics(was)
        if bad || trap.hasErrorOccurred() {
            return &null
        }

        var rq = fd->getReturnType()
        if rq->isUndeducedType() {
            return &null
        }

        var *t? = self._hindex->target_for_fid(decl_origin_fid(f))
        if t == &null {
            return &null
        }

        var ti = self._hindex->type_importer_for(hs, t->ctx, t->fid)
        return ti._import(rq)
    }

    /// C++ takes a `from` of category `cat` to the class `to` through ONE
    /// user-defined conversion ([over.best.ics]), as clang judges it at a
    /// call to the imported `f`. Asked of clang rather than re-derived:
    /// the real converting constructors are templates (`fmt::basic_string_
    /// view(const S&)`), take a defaulted trailing parameter (`basic_string(
    /// const CharT*, const Alloc& = Alloc())`), are consteval (`fstring`), or
    /// are not declared until the specialization is complete and clang
    /// declares them; a hand search saw none of those. Only a
    /// user-defined sequence answers true: a standard conversion is Kairo's
    /// own lattice to judge. Diagnostics are suppressed and any hard error
    /// is a no: the probe is a question, never the program's error.
    ///
    /// `lit_n` nonzero: the source is a string literal, asked as what C++
    /// sees: an lvalue `const char[lit_n]`, not its decayed `const char*`
    /// (`from` is then ignored). A constructor template on `const char
    /// (&)[N]` (fmt's `format_string`) deduces N only from the array; the
    /// pointer-taking constructors still see it through the decay.
    fn cxx_converts(self,
                    f:     *Decl?,
                    from:  *Type?,
                    cat:   Expr::ValueCategory,
                    to:    *Type?,
                    lit_n: u64 = 0) -> bool {
        var unsafe *cd = unsafe (decl_clang(f) as unsafe *clang::Decl)
        var unsafe *hs = unsafe (decl_origin_set(f) as unsafe *HeaderSet)
        if cd == &null || hs == &null || from == &null || to == &null {
            return false
        }

        // `f` only lends its set and a location: the answer is the types'
        var q = ConvAnswer{}
        q.set   = hs
        q.lit_n = lit_n
        if lit_n == 0 {
            q.from = type_word(from)
            q.cat  = cat
        }

        if self._conv_known(to, &q) {
            return q.yes
        }

        if (!hs->alive()) || hs->ast() == &null || hs->sema() == &null {
            return false
        }

        var lock = kairo::std::LockGuard(self._mu)
        if self._conv_known(to, &q) { // another thread asked while this one waited
            return q.yes
        }

        var unsafe *cctx  = hs->ast()
        var unsafe *csema = hs->sema()
        var        slock  = kairo::std::LockGuard(*hs->sema_lock())
        var        tx     = TypeExport(cctx, csema, unsafe (hs as unsafe *void))
        tx.reg       = self._reg
        tx.psym      = self.psym
        tx.instances = self._instances
        var fq = clang::QualType()
        if lit_n != 0 {
            fq = cctx->getConstantArrayType(
                cctx->CharTy.withConst(),
                llvm::APInt(64, lit_n),
                &null,
                clang::ArraySizeModifier::Normal,
                0,
            )
        } else {
            fq = tx.to_clang(from)
        }

        var tq = tx.to_clang(to)
        if fq.isNull() || tq.isNull() || tx.used_opaque {
            return false
        }

        var loc = cd->getLocation()
        var vk  = clang::VK_PRValue
        if cat == Expr::ValueCategory::LValue || lit_n != 0 {
            vk = clang::VK_LValue
        }

        if cat == Expr::ValueCategory::XValue {
            vk = clang::VK_XValue
        }

        var unsafe *mem = cctx->Allocate(
            sizeof(clang::OpaqueValueExpr),
            alignof(clang::OpaqueValueExpr) as u32,
        )

        var *e = __builtin_construct_at<clang::OpaqueValueExpr>(
            unsafe (mem as unsafe *u8),
            loc,
            fq.getNonReferenceType(),
            vk,
            clang::OK_Ordinary,
            unsafe (&null as unsafe *clang::Expr),
        )

        var *diags = &csema->getDiagnostics()
        var was    = diags->getSuppressAllDiagnostics()
        diags->setSuppressAllDiagnostics(true)
        var trap = clang::DiagnosticErrorTrap(&*diags)
        var ics = csema->TryImplicitConversion(
            unsafe (e as unsafe *clang::Expr),
            tq,
            false,
            clang::Sema::AllowedExplicit::None,
            true,
            false,
            false,
        )

        diags->setSuppressAllDiagnostics(was)
        if trap.hasErrorOccurred() {
            return false
        }

        // Kept only when final: a stand-in can be declared anew for a
        // re-read Kairo record, and a no over an incomplete type is no verdict.
        q.yes = ics.isUserDefined()
        var whole = !fq.getNonReferenceType()->isIncompleteType()
            && !tq.getNonReferenceType()->isIncompleteType()
        if !tx.used_standin && (q.yes || whole) {
            var wl = kairo::std::LockGuard(self._conv_mu)
            self._conv[type_word(to) as u64].push(q)
        }

        return q.yes
    }

    /// Reads a final answer to `q` (its `yes` aside) for target `to` into
    /// `q->yes`; false when there is none.
    priv fn _conv_known(self, to: *Type?, q: *ConvAnswer) -> bool {
        var rl = kairo::std::SharedLock(self._conv_mu)
        var it = self._conv.find(type_word(to) as u64)
        if it == self._conv.end() {
            return false
        }

        for var i: usize = 0; i < it->second.size(); ++i {
            var *a = &it->second[i]
            if a->set == q->set && a->from == q->from && a->cat == q->cat && a->lit_n == q->lit_n {
                q->yes = a->yes
                return true
            }
        }

        return false
    }

    /// Nested records of the specialization. Implicit instantiation of
    /// `holder<alloc>` instantiates the DECLARATION of `holder<alloc>::node`,
    /// not its definition (that waits until the type is required complete),
    /// so walk_declare declares `node` and correctly walks nothing inside it:
    /// `node` bound as a type with no fields or methods. Complete each such
    /// record the walk reached, then walk it, appending to `pairs`;
    /// so a record completed here yields ITS nested records to the same loop
    /// (`A<T>::B::C`), and everything is declared before the define pass.
    ///
    /// Only records inside this specialization's own DeclContext walk: a
    /// type a member SIGNATURE mentions is not reached here and stays on
    /// demand (the ensure_filled trigger). Completing transitively would have
    /// the first <vector> fill instantiate half of libc++.
    ///
    /// Runs inside _fill_locked, under `_mu` and the set's sema_lock already:
    /// no lock of its own, so no second ordering. A record clang cannot
    /// complete is skipped (memberless, logged), as for the outer fill.
    priv fn _complete_nested(self,
                             csema:        unsafe *clang::Sema,
                             cctx:         unsafe *clang::ASTContext,
                             di:           *DeclImport,
                             @inout pairs: [(unsafe *void, *Decl)]) {
        var seen   = llvm::DenseSet<u64>()    // record addresses: never the reserved keys
        var *diags = &csema->getDiagnostics()
        for var i: usize = 0; i < pairs.size(); ++i {
            var unsafe *d  = unsafe (pairs[i].0 as unsafe *clang::Decl)
            var unsafe *rd = llvm::dyn_cast<clang::CXXRecordDecl>(d)
            if rd == &null {
                continue
            }

            if rd->isCompleteDefinition() {
                continue
            }

            // A member class of the instantiation, not a forward declaration
            // the header left incomplete on purpose.
            if rd->getInstantiatedFromMemberClass() == &null {
                continue
            }

            var key = (rd as usize as u64)
            if !seen.insert(key).second {
                continue
            }

            // Each completion only adds records nested in the one completed,
            // so this terminates on any finite header; the cap turns a clang
            // or walk bug that re-offers records forever into an ICE, not a hang.
            if seen.size() > 4096 {
                kairo::std::ice_fail(
                    "ForeignInstantiate: nested-record completion did not converge",
                )
            }

            var before = diags->getNumErrors()
            var ty = clang::QualType::getFromOpaquePtr(
                (cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
            )

            var incomplete = csema->RequireCompleteType(rd->getLocation(), ty, (clang::diag::err_incomplete_type as u32))
            var unsafe *def = rd->getDefinition()
            if incomplete || diags->getNumErrors() > before || def == &null {
                kairo::Logger::warn(
                    kairo::Logger::Stage::Driver,
                    f"ForeignInstantiate: nested {kairo::std::from_std_string<string>(rd->getQualifiedNameAsString())} not completed; left without members",
                )

                continue
            }

            self._hindex->walk_declare(def, di, &pairs)
        }
    }
}
