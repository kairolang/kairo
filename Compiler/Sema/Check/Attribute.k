/// --- The Kairo Project ----------------------- Sema/Check/Attribute.k --- ///
///
/// Every `@name` written on a declaration, statement, expression or
/// type either means something where it stands or is an error. No
/// attribute is accepted and silently ignored.
///
///   \detail
///     Three entry points, scheduled by Sema:
///
///       register_suppressions()   Expand, first. `@no_warn(CODE, ...)` on a
///                                 declaration registers one quiet scope per
///                                 valid code with the TU's sink
///                                 (BufferedDiagSink::quiet_in), so a warning
///                                 from any later pass located inside the
///                                 declaration is dropped. Silent: the codes
///                                 are validated by run().
///       run()                     Typed checks, first (before ExprTyper).
///                                 The attribute rules, below.
///       run_uses()                After ExprTyper: `@deprecated`: one
///                                 warning at every use of the declaration
///                                 (a name, a member step, a constructor, an
///                                 operator, a type segment), with a note at
///                                 the attribute. A use inside the deprecated
///                                 declaration itself is not reported.
///                                 `@unavailable`: the same walk, an error
///                                 (SC396E) in place of the warning; no use
///                                 inside any `@unavailable` declaration is
///                                 reported (a family is marked together).
///                                 The same walk reports a use of an `eval`
///                                 function or member template no file defines
///                                 (_undefined_use), a `@fieldwidth` field's
///                                 address (SC475E), a lane taken as the `self`
///                                 a method writes (SC420E), and the address of a
///                                 field of a `@packed` or `@pack(N)` record
///                                 that is aligned less than its type, taken
///                                 by `&`, `@inout`, or as the `self` of a
///                                 method or operator (SC497E).
///
///     The rules. The name is read as written (LangAttrs is the list of
///     known names, LangAttrs::known):
///       - a known name in a position it applies to: accepted; in any other
///         position, an error naming where it applies, with a fix-it that
///         removes it. Positions another pass already reports are left to
///         it, so nothing is reported twice: `@open` (ASTParse),
///         `@hot_path` / `@cold_path` / `@pure` and the calling conventions
///         on a declaration or statement (ASTParse; CallConvCheck),
///         `@no_inline` / `@always_inline` (ASTParse; AlwaysInlineCheck), `@implicit`
///         on a function (OperatorSignatureCheck).
///       - an argument list an attribute does not define: SC144E, naming the
///         forms it takes, with a fix-it that removes the list (_check_arg_forms;
///         LangAttrs::takes_arguments and arg_words are the table). An
///         attribute with arguments of its own reads them in its rule below.
///       - `@packed` (no arguments): a class, struct or union.
///         `@align(N)`: a class, struct, union, field or variable; N is an
///         integer literal, a power of two no larger than 2^28. AttrFacts
///         reads both for the layout and the C++ spelling.
///       - `@relocatable` (no arguments): a class, struct or union.
///         AttrFacts spells it as clang's `trivial_abi`.
///       - `@deprecated` / `@deprecated("msg")`, `@no_warn(CODE, ...)`: any
///         declaration. A `@no_warn` code must name a warning: an unknown
///         code, or one of an error, is an error.
///       - `@unavailable("reason")`: a function (a method, an extension
///         member, a generic one), an `eval` constant, an enum variant or a
///         field; exactly one string literal. Not on a virtual method or an override (run_uses): a
///         call through the base reaches it unseen. A member that would
///         witness an interface requirement meets none (Conformance).
///       - `@allocator(A)`: a function, a block, a class or
///         struct, or an `extend` (to be told it cannot); the rules are
///         ScopedAllocatorCheck's. Anywhere else, misplaced.
///       - `@export(name)`: a free function defined here, not generic, eval
///         or async, that cannot panic, whose parameters are passed by value
///         and whose parameter and return types are C types (_c_type);
///         `name` is one string literal that is a C identifier. After the
///         walk, two exports of one name, or an export that takes the name
///         of an `ffi "c"` function defined in the same file, are SC370E
///         (_check_export_clashes): both would define the one C symbol.
///       - `@handler(oom)`, `@handler(crash)`, `@handler(signal)` (no
///         arguments): a free function defined here, not the entry point,
///         not generic, eval, async or `@unwind`, that cannot panic and
///         carries no `@export`, with exactly its kind's signature
///         (LangAttrs::handler_signature; an out-of-memory handler may
///         return `bool` instead of never returning): SC389E, with a fix-it
///         that writes the signature. So is a handler the driver's read
///         of the program's files did not count (one inside an `eval if`,
///         SemaOptions::handlers_scanned): the library would not call it.
///         A second handler of one kind in the file is SC390E. What the
///         body may do is HandlerCheck's.
///       - a user attribute macro (`macro @name(...)`): SC116E: macro
///         expansion (Sema::_stage_expand) is not implemented, so the
///         attribute would do nothing.
///       - anything else: "unknown attribute", with a did-you-mean among the
///         known names when one is close.
///
///       - an import takes none: a known name before one is SC143E.
///
///     An expression attribute (`@create T()`, AttributedExpr) is not an
///     annotation and is FeatureGateCheck's (SC116E), except a name nothing
///     knows, which is SC145E (report_unknown_expr_attr).
///
///   Phase: CHECKS
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ----------------------------------------------------------------- ///

ffi "c++" import "llvm/MC/MCSectionMachO.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Types.hh" // sref
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_extension_of,
    decl_fields,
    decl_generic_params,
    decl_has_ffi_linkage,
    decl_in_generic_scope,
    decl_is_ctor_of,
    decl_is_free_fn,
    decl_is_imported,
    decl_is_requirement,
    decl_is_written_ctor,
    decl_pattern,
    decl_stored_fields,
    decl_type_owner,
    is_global_storage,
    peel_ref,
    tu_of,
}
import AST::EnumNiche::enum_niche_kind
import AST::ExprFacts::{
    callee_decl,
    field_category,
    is_temporary,
    strip_unsafe,
    subscript_of,
    written_root,
}
import AST::LangItems::{
    HandlerKind,
    LangAttrs,
    LowerTargets,
    entry_point_name,
}
import AST::Mixin::Annotation::{
    AnnotationEntry,
    AnnotationKind,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    RecordType,
    builtin_info,
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AbiKind,
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    ImportDecl,
    InterfaceDecl,
    ProcedureMacroDecl,
    StorageClass,
    StructDecl,
    TransferKind,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    ListLiteralExpr,
    NamedInitializerExpr,
    OffsetOfExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
    VariantInitExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements::{
    CompoundStmt,
    ConditionalStmt,
}
import AST::Node::Types::{
    ChainType,
    FixedArrayType,
    FunctionPointerType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::{
    ParamMode,
    param_mode_name,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import AST::ZeroSized::{
    ZstFieldForm,
    ZstVerdict,
    zst_field_form,
    zst_verdict,
}
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::{
    DiagCode,
    diag_from_code,
}
import Diagnostic::Engine::diag_policy_key
import Diagnostic::Registry::{
    DiagID,
    diag_explain,
}
import Diagnostic::Severity::DiagSeverity
import Lexer::Immediate::ImmediateTable
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::ClassLifecycle::type_destroys
import Sema::Check::ConstEval::ConstEval
import Sema::Check::FieldOrderLint::{
    zst_enum_c_fix,
    zst_not_c_why,
}
import Sema::Check::ScopedAllocator::ScopedAllocatorCheck
import Sema::Check::ScriptRules::ScriptRules
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::LaneRules::LaneOps
import Sema::Type::TargetFeatures::{
    refuse_soft_f80,
    soft_f80,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::Ascii::string_from_ref
import Support::NullAddr::is_null_addr
import Support::Spelling::{
    edit_distance,
    suggest_cap,
}
import Token::TokenKind::TokenKind

/// A `@deprecated` / `@unavailable` annotation and the declaration that
/// carries it.
struct Marking {
    pub var entry:   *AnnotationEntry? = null
    pub var carrier: *Decl?            = null
}

/// The alignment a place is capped at, the field that caps it and the
/// record it is a field of (AttributeCheck::_place_cap); u64::MAX and null
/// when nothing does.
struct PlaceCap {
    pub var cap:   u64         = u64::MAX
    pub var by:    *FieldDecl? = null
    pub var owner: *Decl?      = null
}

/// The imm table of the file `d` is written in, for a decl no scope
/// reaches (a local: AttrFacts::find).
fn attr_local_table(sc: *SemaContext, d: *Decl) -> *ImmediateTable? {
    var *tcm = sc->ctx->tcm
    if is_null_addr(tcm) {
        return sc->imm_table()
    }

    return tcm->get_imm_table_for_fid(sc->ctx->sm->get_fid(d->range))
}

/// `d`'s attribute `nm`, read from whichever link carries it: the decl,
/// its representative, its pattern (an instance), a function's canonical
/// declaration. `entry` is null when none does.
fn attr_marking(sc: *SemaContext, d: *Decl?, const nm: string) -> Marking {
    if d == &null {
        return Marking{}
    }

    var *e? = AttrFacts::find(d, nm, attr_local_table(sc, unwrap!(d)))
    if e != &null {
        return Marking { entry: e, carrier: d }
    }

    var *r? = NameLookup::representative(d)
    if r != &null && r != d {
        e = AttrFacts::find(r, nm)
        if e != &null {
            return Marking { entry: e, carrier: r }
        }
    }

    var *p? = decl_pattern(d)
    if p != &null && p != d {
        e = AttrFacts::find(p, nm)
        if e != &null {
            return Marking { entry: e, carrier: p }
        }
    }

    var *f? = dyn_cast<FunctionDecl>(d)
    if f != &null {
        var unsafe *c = f->canonical_decl()
        if c != &null && (c as usize) != (f as usize) {
            e = AttrFacts::find(unsafe (c as *FunctionDecl?), nm)
            if e != &null {
                return Marking { entry: e, carrier: unsafe (c as *FunctionDecl) }
            }
        }
    }

    return Marking{}
}

/// `d` carries `@unavailable` on any of its links (attr_marking).
pub fn decl_is_unavailable(sc: *SemaContext, d: *Decl?) -> bool {
    return attr_marking(sc, d, LangAttrs::unavailable()).entry != &null
}

/// What stands in a section. A section takes one kind, since the object
/// file gives it one set of permissions.
enum SectionKind {
    Code,
    Writable,
    Constant,
    Either, ///< a constant this pass cannot place: it may be written at start.
}

/// Two kinds that cannot share a section.
fn kinds_clash(a: SectionKind, b: SectionKind) -> bool {
    if a == SectionKind::Code || b == SectionKind::Code {
        return a != b
    }

    return a != b && a != SectionKind::Either && b != SectionKind::Either
}

pub class AttributeCheck derives RecursiveASTVisitor<AttributeCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// 0 register_suppressions, 1 run, 2 run_uses.
    priv var _mode: u8 = 0
    /// The uses already reported (a type segment's name may be reached
    /// twice): one warning per location.
    priv var _seen: [SourceLocation]
    /// The same, for _undefined_use.
    priv var _undef_seen: [SourceLocation]
    /// Each call's generic instance, at where its callee's use is reported
    /// (_use's location): _undefined_use reads the arguments from it.
    priv var _call_at:   [SourceLocation]
    priv var _call_inst: [*InstanceEntry?]
    /// Every valid `@export` of the TU, in walk order: the name, the
    /// attribute and the function (_check_export_clashes).
    priv var _exp_names: [string]
    priv var _exp_at:    [SourceRange]
    priv var _exp_fns:   [*FunctionDecl]
    /// Every `ffi "c"` function the TU defines: its C symbol is its name.
    priv var _cfn_names: [string]
    priv var _cfn_fns:   [*FunctionDecl]
    /// The first valid handler of each kind in the TU, and its kind.
    priv var _hnd_fns:   [*FunctionDecl]
    priv var _hnd_kinds: [HandlerKind]
    /// run_uses: the declarations the walk is inside, outermost first, and
    /// how many of them are `@unavailable`. Read off the tree: every token
    /// of a macro expansion has the invocation's range, so a range holds the
    /// declaration's siblings too.
    priv var _within:  [*Decl]
    priv var _unavail: u32     = 0
    /// run_uses: the operand of the `&` an `unsafe` or an `offsetof` asks a
    /// raw pointer of, set just before that `&` is reached.
    priv var _raw_operand: *Expr? = null
    /// run_uses: what this file places with `@link_section`, in walk order,
    /// and the imported functions it uses that are placed: each section
    /// with what stands in it (_section_kind) and where.
    priv var _sec_names: [string]
    priv var _sec_kinds: [SectionKind]
    priv var _sec_at:    [SourceRange]
    priv var _imp_names: [string]
    priv var _imp_at:    [SourceRange]

    fn AttributeCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn register_suppressions(self) {
        self._mode = 0
        self._walk()
    }

    fn run(self) {
        self._mode = 1
        self._walk()
        self._check_export_clashes()
    }

    fn run_uses(self) {
        self._mode = 2
        self._walk()
        self._check_sections()
    }

    priv fn _walk(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)

        // An import is no node of the program: the preprocessor keeps it,
        // with its attributes, in tu->imports.
        if self._mode != 1 {
            return
        }

        for var i: usize = 0; i < tu->imports.size(); ++i {
            var *id = *tu->imports.get(i)
            for var j: usize = 0; j < id->annotations.size(); ++j {
                self._check_decl_attr(id, id->annotations.get(j))
            }
        }
    }

    /// # names

    priv fn _spell(self, e: *AnnotationEntry) -> string {
        return self.sc->imm_table()->get_ident(e->name)
    }

    priv fn _is_known(self, const nm: string) -> bool {
        for var i: usize = 0; i < 256; ++i {
            var k = LangAttrs::known(i)
            if k.size() == 0 {
                return false
            }

            if k == nm {
                return true
            }
        }

        return false
    }

    /// The known name closest to `nm`, when it is close enough to be a typo
    /// of it (at most a third of its letters off); "" otherwise.
    priv fn _closest(self, const nm: string) -> string {
        var best          = ""
        var best_d: usize = 0
        for var i: usize = 0; i < 256; ++i {
            var k = LangAttrs::known(i)
            if k.size() == 0 {
                break
            }

            var d = edit_distance(nm, k)
            if best.size() == 0 || d < best_d {
                best   = k.copy()
                best_d = d
            }
        }

        if best.size() == 0 || best_d > suggest_cap(nm.size()) {
            return ""
        }

        return best
    }

    /// A user attribute macro the attribute names: the decl N bound it to
    /// (decl annotations only), else a file-scope `macro @name` of this TU
    /// (a statement's or type's attribute is never bound by N).
    priv fn _macro_of(self, e: *AnnotationEntry) -> bool {
        if e->resolved_decl != &null {
            var *rd? = e->resolved_decl
            if isa_and_present<ProcedureMacroDecl>(rd) {
                return true
            }
        }

        return self._macro_named(self._spell(e))
    }

    /// A file-scope `macro @name` of this TU spelled `nm`.
    priv fn _macro_named(self, const nm: string) -> bool {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return false
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); i++ {
            var item = *items->get(i)
            if item.kind != TopLevelKind::Decl {
                continue
            }

            var *d = item.as_decl()
            if is_null_addr(d) || !isa<ProcedureMacroDecl>(d) {
                continue
            }

            if self.sc->ctx->get_spelling(cast<ProcedureMacroDecl>(d)->name) == nm {
                return true
            }
        }

        return false
    }

    /// # diagnostics

    /// "'@x' <why>", at the attribute, a note at what carries it, and a
    /// fix-it that removes it.
    priv fn _misplaced(self,
                       e:          *AnnotationEntry,
                       const nm:   string,
                       const why:  string,
                       owner:      SourceRange,
                       const what: string,
                       cut:        SourceRange = SourceRange::invalid()) {
        var an = "'@" + nm + "'"
        var b = self.sc->diag->report(
            DiagID::SC143E,
            e->range.start,
            an.copy() + " " + why,
        )

        b.first(e->range)
        if owner.is_valid() {
            b.note(owner.start, "the attribute is on this " + what)
        }

        b.remove(if (cut.is_valid()) => (cut) else => e->range, "remove " + an)
        b.emit()
    }

    /// `r` and the blanks after it on its line.
    priv fn _with_blanks(self, r: SourceRange) -> SourceRange {
        var end  = r.end
        var next = self.sc->ctx->sm->get_text(SourceRange(end, end.advance(1)))
        while next == " " || next == "\t" {
            end  = end.advance(1)
            next = self.sc->ctx->sm->get_text(SourceRange(end, end.advance(1)))
        }

        return SourceRange(r.start, end)
    }

    /// `e`, an unwind attribute saying that nothing unwinds (`never`) or
    /// that something may, on a function `f` that a
    /// header declares too: such a function has the header's exception
    /// specification (StmtTyping::_stamp_no_unwind), so an attribute that
    /// says otherwise would do nothing. An out-of-line definition is linked to
    /// the header's declaration; an `ffi` function is not, and its
    /// ffi_noexcept is set only where a header declares it `noexcept`.
    /// True when it refused `e`.
    priv fn _check_unwind_header(self, e: *AnnotationEntry, never: bool, f: *FunctionDecl) -> bool {
        var unsafe *head  = f->first_decl()
        var        linked = decl_is_imported(unsafe (head as *FunctionDecl?))
        var        sure   = if (linked) => (head->ffi_noexcept) else => f->ffi_noexcept
        // A C function a header declares with no exception specification is
        // nounwind: its definition terminates, so only `@unwind` is refused.
        // Asked here, not read off f->ffi_header_twin: typing stamps the flag
        // of an out-of-line definition after this pass.
        var twin = f->ffi_header_twin
        if linked {
            twin = ForeignInstantiate::decl_c_unspecified(
                unsafe (head as *FunctionDecl?),
            )
        }

        var c_bare = twin && !sure
        if c_bare {
            if never {
                return false
            }
        } else if sure == never || (!linked && !sure) {
            return false
        }

        var word = self._spell(e)
        if never && word == LangAttrs::unwind() {
            word += "(" + LangAttrs::unwind_never() + ")"
        }

        var an = LangAttrs::quoted(word)
        var is =      if (c_bare) => ("has C linkage and no exception specification, so it is nounwind")
                 else if (sure) => ("is 'noexcept'")
                 else => "is not 'noexcept'"
        var rule = if (c_bare) => ("a C function that a header declares with no exception specification does not unwind")
                   else => "a function that a header declares is 'noexcept' exactly when the header says so"
        var b = self.sc->diag->report(
            DiagID::SC267E,
            e->range.start,
            f"{an} contradicts the header's declaration of '{self._tu.decl_name(f)}', which {is}",
        )

        b.first(e->range)
        if linked {
            b.note(
                DiagCode(DiagID::SC267N),
                head->range.start,
                "declared here; " + rule,
            )->child_first(head->range)
        } else {
            b.note(e->range.start, rule)
        }

        b.remove(e->range, "remove " + an)
        b.emit()
        return true
    }

    /// `@no_unwind` on `f` is `@unwind(never)`: a warning with the fix-it.
    /// Nothing where the pair with `@unwind` is already an error, nor in
    /// the toolchain's own libraries, which the compiler that builds them may
    /// not read the new spelling in.
    priv fn _old_no_unwind(self, e: *AnnotationEntry, f: *FunctionDecl) {
        if self.sc->in_library() {
            return
        }

        var ring: [*Decl]
        NameLookup::collect_chain(unsafe (f as *Decl), &ring)
        for var i: usize = 0; i < ring.size(); ++i {
            if AttrFacts::find_unwind(ring[i], false) != &null {
                return
            }
        }

        var was = LangAttrs::quoted(LangAttrs::no_unwind())
        var word = LangAttrs::at(LangAttrs::unwind()) + "(" + LangAttrs::unwind_never() + ")"
        var b = self.sc->diag->report(
            DiagID::SC001W,
            e->range.start,
            f"write '{word}' in place of {was}",
        )

        b.first(e->range)
        b.fix(e->range, word, f"write '{word}'")
        b.emit()
    }

    /// Placement error of the file-scope target line: anywhere but the
    /// file's first item, which ASTParse takes, it is misplaced.
    priv fn _file_target_misplaced(self, e: *AnnotationEntry) {
        AttrFacts::report_file_target_misplaced(self.sc->diag, e->range)
    }

    priv fn _bad_arg(self, e: *AnnotationEntry, at: SourceRange, const msg: string) {
        var b = self.sc->diag->report(DiagID::SC144E, at.start, msg.copy())
        b.first(at)
        b.emit()
    }

    /// An argument list the attribute does not define (SC144E): one on an
    /// attribute that takes none, or one that is not a bare word of
    /// LangAttrs::arg_words. The attributes with a rule of their own for
    /// their arguments (LangAttrs::takes_arguments) report theirs there.
    priv fn _check_arg_forms(self, e: *AnnotationEntry, const nm: string) {
        if e->args.size() == 0 || LangAttrs::takes_arguments(nm) {
            return
        }

        var words = LangAttrs::arg_words(nm)
        if e->args.size() == 1 && isa<NamedIdentExpr>(self._arg(e, 0)) {
            var w = self.sc->ctx->get_spelling(
                cast<NamedIdentExpr>(self._arg(e, 0))->name,
            )

            if (" " + w + " ") in (" " + words + " ") {
                return
            }
        }

        var msg = LangAttrs::quoted(nm) + " takes no arguments"
        if !words.is_empty() {
            var list = ""
            for var i: usize = 0; i < words.size(); ++i {
                var c = words.data()[i]
                if c == 32 {
                    list += ", "
                } else {
                    list.push(c)
                }
            }

            msg = LangAttrs::quoted(nm) + " takes no argument or one of: " + list
        }

        var b = self.sc->diag->report(DiagID::SC144E, e->range.start, msg)
        b.first(e->range)
        b.remove(
            SourceRange::from_bounds(
                e->range.start.advance(1 + nm.size()),
                e->range.end,
            ),
            "remove the arguments",
        )

        b.emit()
    }

    priv fn _unsupported(self, e: *AnnotationEntry, const msg: string) {
        var b = self.sc->diag->report(
            DiagID::SC116E,
            e->range.start,
            msg.copy(),
        )

        b.first(e->range)
        b.emit()
    }

    priv fn _unknown(self, e: *AnnotationEntry, const nm: string) {
        self._unknown_at(e->range, nm)
    }

    priv fn _unknown_at(self, range: SourceRange, const nm: string) {
        var an  = "'@" + nm + "'"
        var now = LangAttrs::renamed_to(nm)
        var msg = "unknown attribute " + an
        if !now.is_empty() {
            msg += ": the attribute is spelled " + LangAttrs::quoted(now)
        }

        var b = self.sc->diag->report(DiagID::SC145E, range.start, msg)
        b.first(range)
        if !now.is_empty() {
            // Only the name is replaced: the arguments stay as written.
            b.fix(
                SourceRange::from_bounds(
                    range.start.advance(1),
                    nm.size() as u32,
                ),
                now.copy(),
                "write " + LangAttrs::quoted(now),
            )

            b.emit()
            return
        }

        var near = self._closest(nm)
        if near.size() > 0 {
            b.note(range.start, "did you mean '@" + near + "'?")
        }

        b.remove(range, "remove " + an)
        b.emit()
    }

    /// FeatureGateCheck, on an expression attribute `@nm` written at `range`:
    /// a name nothing knows (and no user macro of the TU names) is unknown,
    /// not a feature still to come. True when reported.
    fn report_unknown_expr_attr(self, range: SourceRange, const nm: string) -> bool {
        if self._is_known(nm) || self._macro_named(nm) {
            return false
        }

        self._unknown_at(range, nm)
        return true
    }

    /// The common tail of every position: the attribute macros and the
    /// names nothing knows. True when `e` was one of them (reported).
    priv fn _reserved_or_unknown(self, e: *AnnotationEntry, const nm: string) -> bool {
        if self._is_known(nm) {
            return false
        }

        if self._macro_of(e) {
            self._unsupported(
                e,
                "the attribute macro '@" + nm + "' is not yet supported: attribute macros are not expanded yet",
            )

            return true
        }

        self._unknown(e, nm)
        return true
    }

    /// # arguments

    priv fn _arg(self, e: *AnnotationEntry, i: usize) -> *Expr {
        return e->args[i]
    }

    /// A `@no_warn` argument's code as written: an identifier (`SC031W`)
    /// or a string literal; "" for anything else.
    priv fn _code_text(self, a: *Expr?) -> string {
        if a == &null {
            return ""
        }

        if isa<NamedIdentExpr>(a) {
            return self.sc->ctx->get_spelling(cast<NamedIdentExpr>(a)->name)
        }

        if isa<StringLiteralExpr>(a) {
            var *sl = cast<StringLiteralExpr>(a)
            if sl->is_format() || sl->is_bytes() {
                return ""
            }

            return self._string_text(sl)
        }

        return ""
    }

    priv fn _string_text(self, sl: *StringLiteralExpr) -> string {
        var out = ""
        if sl->imm != &null && sl->imm->has_owned_text() {
            return string::from_bytes_unchecked(
                unsafe ((sl->imm->owned_ptr as unsafe *const u8) as *const u8),
                sl->imm->owned_len as usize,
            )
        }

        // No decoded text: the spelling, less its quotes.
        var sp = self.sc->ctx->get_spelling(sl->token)
        var n  = sp.size()
        if n >= 2 && sp.data()[0] == ('"' as u8) && sp.data()[n - 1] == ('"' as u8) {
            var t: string = sp[1..n - 1].copy()
            return t
        }

        return sp
    }

    /// The warning a `@no_warn` code names, or Invalid (`why` says why).
    priv fn _warning_code(self, const text: string, @inout why: string) -> DiagID {
        if text.size() == 0 {
            (why) = "expects a diagnostic code, such as SC031W"
            return DiagID::Invalid
        }

        var id = diag_from_code(text)
        if id == DiagID::Invalid || diag_explain(id).is_empty() {
            (why) = "'" + text + "' is not a diagnostic code"
            return DiagID::Invalid
        }

        var sev = DiagCode(id).severity()
        if sev == DiagSeverity::Error || sev == DiagSeverity::Fatal {
            (why) = "'" + text + "' is an error; only a warning can be suppressed"
            return DiagID::Invalid
        }

        if sev != DiagSeverity::Warning {
            (why) = "'" + text + "' is not a warning; only a warning can be suppressed"
            return DiagID::Invalid
        }

        return id
    }

    priv fn _check_no_warn(self, e: *AnnotationEntry, d: *Decl) {
        if e->args.size() == 0 {
            self._bad_arg(
                e,
                e->range,
                f"{LangAttrs::quoted(LangAttrs::no_warn())} expects one or more warning codes, such as '{LangAttrs::at(LangAttrs::no_warn())}(SC031W)'",
            )

            return
        }

        for var i: usize = 0; i < e->args.size(); ++i {
            var *a  = self._arg(e, i)
            var why = ""
            var id  = self._warning_code(self._code_text(a), &why)
            if id != DiagID::Invalid {
                continue
            }

            var at = if (!is_null_addr(a)) => (a->range) else => e->range
            self._bad_arg(
                e,
                at,
                LangAttrs::quoted(LangAttrs::no_warn()) + " " + why,
            )
        }
    }

    priv fn _check_align(self, e: *AnnotationEntry) {
        if AttrFacts::align_value(e) != 0 {
            return
        }

        var at = e->range
        if e->args.size() == 1 {
            var *a = self._arg(e, 0)
            if !is_null_addr(a) {
                at = a->range
            }
        }

        self._bad_arg(
            e,
            at,
            f"{LangAttrs::quoted(LangAttrs::align())} expects one integer literal that is a power of two, at most 268435456: '{LangAttrs::at(LangAttrs::align())}(16)'",
        )
    }

    /// `@packed` on record `d` (entry `e`) beside `other`: SC476E at the
    /// other attribute. Two member caps contradict each other; `@packed
    /// @align(N)` is not checked here (packed members, aligned record).
    priv fn _check_packed_with(self, d: *Decl, e: *AnnotationEntry, const other: string) {
        var *o? = AttrFacts::find(d, other, attr_local_table(self.sc, d))
        if o == &null {
            return
        }

        self._combined(unwrap!(o), other, e, LangAttrs::packed(), "record")
    }

    /// SC476E: attribute `o` (`onm`) stands beside `e` (`enm`) on one
    /// `what`, a pair with no meaning. A fix-it removes `o`.
    priv fn _combined(self,
                      o:          *AnnotationEntry,
                      const onm:  string,
                      e:          *AnnotationEntry,
                      const enm:  string,
                      const what: string) {
        var oq = LangAttrs::quoted(onm)
        var eq = LangAttrs::quoted(enm)
        var b = self.sc->diag->report(
            DiagID::SC476E,
            o->range.start,
            f"{oq} cannot be combined with {eq} on one {what}",
        )

        b.first(o->range)
        b.note(e->range.start, f"{eq} is here")->child_first(e->range)
        b.remove(o->range, f"remove {oq}")
        b.emit()
    }

    /// `@pack(N)`: on a class, struct or union; N a power of two. `@pack(1)`
    /// is `@packed`, so it takes `@packed`'s rules. Above 1 what it caps, and
    /// what it cannot (SC477E), is EnumLayoutQuery::stamp_pack_caps's, past
    /// typing.
    priv fn _check_pack(self, d: *Decl, e: *AnnotationEntry) {
        var nm = LangAttrs::pack()
        if !self._is_record(d) {
            self._misplaced(
                e,
                nm,
                "applies only to a class, struct or union",
                d->range,
                "declaration",
            )

            return
        }

        var n = AttrFacts::align_value(e)
        if n == 0 {
            var at = e->range
            if e->args.size() == 1 && !is_null_addr(self._arg(e, 0)) {
                at = self._arg(e, 0)->range
            }

            self._bad_arg(
                e,
                at,
                f"{LangAttrs::quoted(nm)} expects one integer literal that is a power of two, at most 268435456: '{LangAttrs::at(nm)}(4)'",
            )

            return
        }
    }

    /// The builtin type a `@fieldwidth` field of type `t` is stored as: an
    /// integer or `bool` itself, a plain enum's integer type. Null for any
    /// other type, which cannot be a bit-field.
    priv fn _bitfield_carrier(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        var *bt? = dyn_cast_if_present<BuiltinType>(c)
        if bt != &null {
            if bt->lang_decl == &null
                && (bt->builtin == BuiltinKind::Bool || bt->info()->is_integer()) {
                return c
            }

            return &null
        }

        var *rt? = dyn_cast_if_present<RecordType>(c)
        if rt == &null || rt->decl == &null {
            return &null
        }

        var *en? = dyn_cast_if_present<EnumDecl>(decl_pattern(rt->decl))
        if en == &null || en->is_adt {
            return &null
        }

        if decl_is_imported(en) {
            return self._bitfield_carrier(en->underlying)
        }

        return self._bitfield_carrier(self.sc->builtin(enum_niche_kind(en)))
    }

    /// `@fieldwidth(N)`: on a per-object field of a class, struct or union
    /// whose type is an integer, `bool` or a plain enum (SC474E), N from 1
    /// to the type's width in bits (`bool`'s is 1), not beside `@align`
    /// (SC476E). In an `@pack(N)` record a field whose type is aligned above
    /// N has no C++ spelling that keeps both ABIs' layouts (SC477E). A
    /// generic record, or a class with a base or a virtual method, is laid
    /// out by the backend with its bit-fields as with any other field
    /// (EnumLayoutQuery answers nothing for it). A valid one marks the field
    /// a bit-field (FieldDecl::is_bitfield).
    priv fn _check_bitfield(self, d: *Decl, e: *AnnotationEntry) {
        var nm   = LangAttrs::fieldwidth()
        var *f?  = dyn_cast<FieldDecl>(d)
        var *ow? = decl_type_owner(d)
        if f == &null
            || f->is_static()
            || f->is_const()
            || f->is_eval()
            || ow == &null
            || !self._is_record(unwrap!(ow))
            || isa_and_present<EnumVariantDecl>(ow) {
            self._misplaced(
                e,
                nm,
                "applies only to a field of a class, struct or union that is neither 'static' nor 'const'",
                d->range,
                "declaration",
            )

            return
        }

        var *sd? = dyn_cast<StructDecl>(ow)
        if sd != &null && (sd->is_adt_payload || sd->adt_of != &null) {
            self._misplaced(
                e,
                nm,
                "applies only to a field of a class, struct or union that is neither 'static' nor 'const'",
                d->range,
                "declaration",
            )

            return
        }

        var tn   = self._tu.str(f->type_)
        var *bt? = self._bitfield_carrier(f->type_)
        if bt == &null {
            var b = self.sc->diag->report(
                DiagID::SC474E,
                e->range.start,
                f"{LangAttrs::quoted(nm)} needs a field of integer, 'bool' or plain enum type, not '{tn}'",
            )

            b.first(e->range)
            b.note(
                f->name.range.start,
                f"'{self.sc->ctx->get_spelling(f->name)}' has type '{tn}'",
            )->child_first(f->name.range)

            b.remove(e->range, f"remove {LangAttrs::quoted(nm)}")
            b.emit()
            return
        }

        var bits: u64 = if (cast<BuiltinType>(bt)->builtin == BuiltinKind::Bool) => (1) else => unwrap!(bt)->size_bits
        var w = AttrFacts::int_arg(e)
        if w == 0 || w > bits {
            var at = e->range
            if e->args.size() == 1 && !is_null_addr(self._arg(e, 0)) {
                at = self._arg(e, 0)->range
            }

            self._bad_arg(
                e,
                at,
                f"{LangAttrs::quoted(nm)} expects one integer literal from 1 to {bits}, the width of '{tn}' in bits",
            )

            return
        }

        var *al? = AttrFacts::find(
            d,
            LangAttrs::align(),
            attr_local_table(self.sc, d),
        )

        if al != &null {
            self._combined(unwrap!(al), LangAttrs::align(), e, nm, "field")
            return
        }

        var why = ""
        var n   = AttrFacts::pack_of(ow)
        var ta  = (unwrap!(bt)->align_bits / 8) as u64
        if n > 1 && ta > n {
            why = f"an '{LangAttrs::at(LangAttrs::pack())}({n})' record: '{tn}' is aligned to {ta}, above {n}; use a type aligned to {n} or less, or '{LangAttrs::at(LangAttrs::packed())}'"
        }

        // a zero-sized field before a bit-field moves Kairo's offset but not
        // the backend's, and C++ takes no `aligned` on a bit-field to fix it
        if why.is_empty() {
            var fs = decl_fields(ow)
            for var i: usize = 0; i < fs.size(); ++i {
                var *g = fs[i]
                if is_null_addr(g) || g->is_static() {
                    continue
                }

                // a field some instance makes zero-sized is laid out from the
                // end of the one before it, and a bit-field has no such place
                var z = zst_verdict(g->type_)
                if z != ZstVerdict::No {
                    why = if (z == ZstVerdict::Yes) => (f"a record with a zero-sized field ('{self._tu.decl_name(g)}')")
                          else => f"a record with a field that may be zero-sized ('{self._tu.decl_name(g)}' of type '{self._tu.str(g->type_)}')"
                    break
                }
            }
        }

        if !why.is_empty() {
            var b = self.sc->diag->report(
                DiagID::SC477E,
                e->range.start,
                f"{LangAttrs::quoted(nm)} is not supported on a field of {why}",
            )

            b.first(e->range)
            b.note(unwrap!(ow)->range.start, "the record is declared here")
            b.emit()
            return
        }

        f->is_bitfield = true
    }

    /// A valid `@fieldwidth(N)` field `f` of a plain enum type holds every
    /// variant's value (SC144E): a store would drop the high bits, and a
    /// signed enum reads its top bit back as the sign. Run past typing, which
    /// writes the values and the word a `derives`-less enum is stored in. An
    /// imported enum's values are clang's, never written here.
    priv fn _check_bitfield_enum(self, f: *FieldDecl) {
        var *t? = f->type_
        if t == &null {
            return
        }

        var *en? = dyn_cast_if_present<EnumDecl>(
            decl_pattern(self._tu.record_decl(t->canonical)),
        )

        if en == &null || decl_is_imported(en) {
            return
        }

        var unsafe *def = en->definition()
        if def != &null {
            en = unsafe (def as *EnumDecl)
        }

        var nm  = LangAttrs::fieldwidth()
        var *e? = AttrFacts::find(f, nm)
        if e == &null || e->args.size() != 1 || is_null_addr(self._arg(unwrap!(e), 0)) {
            return
        }

        var at  = self._arg(unwrap!(e), 0)->range
        var w   = AttrFacts::bitfield_of(f)
        var tn  = self._tu.str(f->type_)
        var *bi = builtin_info(enum_niche_kind(unwrap!(en)))
        if bi->bits != 0 && w > (bi->bits as u64) {
            self._bad_arg(
                unwrap!(e),
                at,
                f"{LangAttrs::quoted(nm)} expects one integer literal from 1 to {bi->bits}, the width of '{tn}' in bits",
            )

            return
        }

        var ce                       = ConstEval(self.sc)
        var need:  usize             = w as usize
        var worst: *EnumVariantDecl? = null
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || !v->value.ok || v->value.overflow {
                continue
            }

            while need < (AttrFacts::bitfield_max() as usize)
                && !ce.fits_bits(v->value, need, bi->is_signed()) {
                need += 1
                worst = v
            }
        }

        if worst == &null {
            return
        }

        var vn = self._tu.decl_name(worst)
        var val = (if (unwrap!(worst)->value.neg) => ("-") else => "") + f"{unwrap!(worst)->value.mag}"
        var b = self.sc->diag->report(
            DiagID::SC144E,
            at.start,
            f"'{LangAttrs::at(nm)}({w})' cannot hold every value of '{tn}': '{vn}' is {val}, which needs {need} bits",
        )

        b.first(at)
        b.note(unwrap!(worst)->range.start, f"'{vn}' is declared here")
        b.fix(at, f"{need}", f"use {need} bits")
        b.emit()
    }

    /// `@overlap`: on a field each object stores, of a record that is not
    /// ffi, no arguments. Where the layout already overlaps the field
    /// (zst_field_form not Plain) it says so and changes nothing; on any
    /// other field it would have to move bytes, which it never does: SC443E.
    priv fn _check_overlap(self, d: *Decl, e: *AnnotationEntry) {
        var nm  = LangAttrs::overlap()
        var *f? = dyn_cast<FieldDecl>(d)
        var foreign = f != &null
            && f->semantic_dc != &null
            && decl_has_ffi_linkage(unwrap!(f->semantic_dc)->owner_decl())
        if f == &null || f->is_static() || f->is_eval() || f->is_anonymous_union || foreign {
            self._misplaced(
                e,
                nm,
                "applies only to a field each object stores, of a record that is not ffi",
                d->range,
                "declaration",
            )

            return
        }

        if !AttrFacts::bare(e) {
            return
        }

        if zst_field_form(f) != ZstFieldForm::Plain {
            return
        }

        var fname     = "'" + self._tu.decl_name(f) + "'"
        var size: u64 = 0
        var al:   u64 = 0
        var q         = EnumLayoutQuery(self.sc)
        var what      = fname.copy() + " takes a byte of its own"
        if zst_verdict(f->type_) == ZstVerdict::PerInstance {
            what = fname.copy() + " is not zero-sized in every instance"
        } else if q.size_of(f->type_, &size, &al) && size > 0 {
            what = fname.copy() + f" has size {size}"
        }

        var b = self.sc->diag->report(
            DiagID::SC443E,
            e->range.start,
            what + ": only a zero-sized field can overlap",
        )

        b.first(e->range)
        b.note(
            DiagCode(DiagID::SC443N),
            f->name.range.start,
            fname + " is declared here",
        )->child_first(f->name.range)
        b.remove(e->range, "remove " + LangAttrs::quoted(nm))
        b.emit()
    }

    /// `@layout(declared)`: on a class, a struct or an enum with payloads,
    /// with its one argument. A union has one offset for every field and a
    /// plain enum has no fields, so there is no order to keep. A record
    /// with ffi linkage keeps declared order already (decl_has_ffi_linkage
    /// pins it in EnumLayoutQuery), so there the attribute says nothing.
    /// `@layout(c)`: on a struct only, the one kind C declares; its fields
    /// are checked after the lifecycle facts exist (FieldOrderLint). On an
    /// ffi struct it still asserts the fields, so it is not warned.
    priv fn _check_layout(self, d: *Decl, e: *AnnotationEntry) {
        var nm   = LangAttrs::layout()
        var *en? = dyn_cast<EnumDecl>(d)
        if isa<UnionDecl>(d) {
            self._misplaced(
                e,
                nm,
                "does not apply to a union: its fields all start at offset 0",
                d->range,
                "declaration",
            )

            return
        }

        if (!isa<ClassDecl>(d)) && (!isa<StructDecl>(d)) && (en == &null || !en->is_adt) {
            self._misplaced(
                e,
                nm,
                "applies only to a class, a struct or an enum with payloads",
                d->range,
                "declaration",
            )

            return
        }

        var word = AttrFacts::layout_word(e)
        if word.size() == 0 {
            var at = e->range
            if e->args.size() == 1 {
                var *a = self._arg(e, 0)
                if !is_null_addr(a) {
                    at = a->range
                }
            }

            var form = LangAttrs::at(LangAttrs::usage(nm))
            self._bad_arg(
                e,
                at,
                f"{LangAttrs::quoted(nm)} names the layout to keep, '{LangAttrs::layout_declared()}' or '{LangAttrs::layout_c()}': '{form}'",
            )

            return
        }

        if word == LangAttrs::layout_c() {
            if !isa<StructDecl>(d) {
                self._misplaced(
                    e,
                    nm + "(" + word + ")",
                    "applies only to a struct: a class or an enum has no C layout",
                    d->range,
                    "declaration",
                )
            }

            return
        }

        if decl_has_ffi_linkage(d) {
            var an = LangAttrs::quoted(nm)
            var b = self.sc->diag->report(
                DiagID::SC495W,
                e->range.start,
                an.copy() + " has no effect on a record with ffi linkage: its fields are stored in declared order already",
            )

            b.first(e->range)
            b.note(d->range.start, "the record is declared with ffi linkage")
            b.remove(e->range, "remove " + an)
            b.emit()
        }
    }

    /// `@deprecated`'s optional message, `@unavailable`'s required reason
    /// (`required`): one plain string literal.
    priv fn _check_message(self, e: *AnnotationEntry, const nm: string, required: bool) {
        if e->args.size() == 0 && !required {
            return
        }

        var a: *Expr? = null
        if e->args.size() > 0 {
            a = self._arg(e, 0)
        }

        var ok = e->args.size() == 1
            && a != &null
            && isa<StringLiteralExpr>(a)
            && !cast<StringLiteralExpr>(a)->is_format()
            && !cast<StringLiteralExpr>(a)->is_bytes()
        if ok {
            return
        }

        var at  = if (a != &null) => (unwrap!(a)->range) else => e->range
        var why = " takes no argument or one string literal, the message"
        if required {
            why = " takes one string literal, the reason"
        }

        self._bad_arg(e, at, LangAttrs::quoted(nm) + why)
    }

    /// `@unavailable("reason")`: a function, an `eval` constant, an enum
    /// variant or a field (a variant or a field a tier lacks is named
    /// with the reason, not met as an unknown name). The virtual-method
    /// rule needs CallConvCheck's overrides, so it is run_uses'
    /// (_check_unavailable_virtual).
    priv fn _check_unavailable(self, d: *Decl, e: *AnnotationEntry) {
        var nm  = LangAttrs::unavailable()
        var *v? = dyn_cast<VariableDecl>(d)
        var ok = isa<FunctionDecl>(d)
            || isa<EnumVariantDecl>(d)
            || isa<FieldDecl>(d)
            || v != &null && v->is_eval()
        if !ok {
            self._misplaced(
                e,
                nm,
                "applies only to a function, an 'eval' constant, an enum variant or a field",
                d->range,
                "declaration",
            )

            return
        }

        self._check_message(e, nm, true)
    }

    /// An `@unavailable` virtual method or override: a call through the
    /// base binds the base's declaration, so no use of this one is seen.
    priv fn _check_unavailable_virtual(self, d: *Decl, e: *AnnotationEntry) {
        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null {
            return
        }

        if f->abi != AbiKind::Virtual && f->abi != AbiKind::Override && !f->overrides_virtual {
            return
        }

        self._misplaced(
            e,
            LangAttrs::unavailable(),
            "does not apply to a virtual method or an override: a call through the base reaches it unseen",
            d->range,
            "method",
        )
    }

    /// # @export

    /// A function at file scope that is neither a method nor an extension
    /// member: the forwarding definition codegen writes for an export sits
    /// outside every namespace and names the function through its module's,
    /// which reaches such a function whatever its visibility.
    priv fn _is_free_fn(self, f: *FunctionDecl) -> bool {
        return decl_is_free_fn(f)
    }

    /// The tail of SC369E's "has type 'T', which ..." for a type _c_type
    /// refused: a zero-sized one says why C cannot take it.
    priv fn _not_c_why(self, t: *Type?) -> string {
        if self._tu.is_zero_sized(t) {
            return zst_not_c_why()
        }

        return "is not a C type"
    }

    /// `t` crosses a C call as itself: `bool`, an integer of at most 64
    /// bits, `f32` or `f64`, a pointer, a raw function pointer, or a plain
    /// enum (its underlying integer). `ret` admits no type, `void` and `!`
    /// too. Anything else is a C++ class or a type C spells differently.
    priv fn _c_type(self, t: *Type?, ret: bool) -> bool {
        if t == &null {
            return ret
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null {
            return false
        }

        var *b? = dyn_cast<BuiltinType>(c)
        if b != &null {
            if b->builtin == BuiltinKind::Void || b->builtin == BuiltinKind::Never {
                return ret
            }

            if b->builtin == BuiltinKind::Bool {
                return true
            }

            var *info = b->info()
            if info->is_integer() {
                return info->bits <= 64
            }

            if info->is_float() {
                return info->bits == 32 || info->bits == 64
            }

            return false
        }

        if isa<PointerType>(c) {
            return true
        }

        // A lane vector is the GNU vector type of its shape, a mask the
        // record holding one: both have a C spelling.
        if isa<LaneVectorType>(c) {
            return true
        }

        var *fp? = dyn_cast<FunctionPointerType>(c)
        if fp != &null {
            return fp->is_raw
        }

        var *rt? = dyn_cast<RecordType>(c)
        if rt != &null && rt->decl != &null && rt->args.size() == 0 {
            var *ed? = dyn_cast_if_present<EnumDecl>(rt->decl)
            return ed != &null && !ed->is_adt && !self._tu.is_zero_sized(c)
        }

        return false
    }

    /// `s` with every character a C identifier cannot hold replaced by `_`,
    /// and a `_` before a leading digit: the fix-it's suggestion.
    priv fn _c_ident_of(self, const s: string) -> string {
        var out = ""
        for var i: usize = 0; i < s.size(); ++i {
            var c = s.data()[i]
            var alpha = c >= ('a' as u8) && c <= ('z' as u8)
                || c >= ('A' as u8) && c <= ('Z' as u8)
                || c == ('_' as u8)
            var digit = c >= ('0' as u8) && c <= ('9' as u8)
            if i == 0 && digit {
                out.push('_' as u8)
            }

            if alpha || digit {
                out.push(c)
            } else {
                out.push('_' as u8)
            }
        }

        return out
    }

    /// SC369E at `at`, with a note at the attribute; `t` is the type C
    /// cannot take, when one is the reason.
    priv fn _not_exportable(self,
                            e:         *AnnotationEntry,
                            at:        SourceRange,
                            const msg: string,
                            t:         *Type? = null) {
        var b = self.sc->diag->report(DiagID::SC369E, at.start, msg.copy())
        b.first(at)
        zst_enum_c_fix(&b, t)
        b.note(
            e->range.start,
            LangAttrs::quoted(LangAttrs::export_fn()) + " is written here",
        )

        b.emit()
    }

    /// `d` is a variable at file or module scope that is not `thread` or
    /// `eval`: a local static is built on first use, a thread one per thread.
    priv fn _is_plain_global(self, d: *Decl) -> bool {
        var *v? = dyn_cast<VariableDecl>(d)
        if v == &null || v->is_thread || v->storage == StorageClass::Eval {
            return false
        }

        var *dc? = v->semantic_dc
        return dc != &null
            && (dc->dc_kind == DeclContextKind::TranslationUnit
                || dc->dc_kind == DeclContextKind::Module)
    }

    /// `@link_section("name")`: on a free function with a body, or a
    /// variable at file or module scope that is not `thread` or `eval`
    /// (_is_plain_global); the name one plain string literal, printable
    /// ASCII with no quote or backslash (AttrFacts::is_section_name). A
    /// Mach-O name is "segment,section" (_check_macho_section), and one
    /// section holds one kind of thing (_check_sections).
    priv fn _check_link_section(self, d: *Decl, e: *AnnotationEntry) {
        var nm  = LangAttrs::link_section()
        var *f? = dyn_cast<FunctionDecl>(d)
        if f != &null {
            if !self._is_free_fn(f) {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a free function; to place a method, place a free function that calls it",
                    d->range,
                    "declaration",
                )

                return
            }

            if !f->has_body() {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a function defined here, with a body",
                    d->range,
                    "declaration",
                )

                return
            }
        } else if !self._is_plain_global(d) {
            self._misplaced(
                e,
                nm,
                "applies only to a free function or a variable at file or module scope that is not 'thread' or 'eval'",
                d->range,
                "declaration",
            )

            return
        }

        var section = AttrFacts::link_section_value(e)
        if !section.is_empty() {
            self._check_macho_section(e, section)
        } else {
            var at = e->range
            if e->args.size() >= 1 && !is_null_addr(self._arg(e, 0)) {
                at = self._arg(e, 0)->range
            }

            self._bad_arg(
                e,
                at,
                f"{LangAttrs::quoted(nm)} takes one plain string literal, the section, of printable characters with no '\"' or '\\': '{LangAttrs::at(nm)}(\".mydata\")'",
            )
        }
    }

    /// A Mach-O section is named as a segment and a section; the backend's
    /// own parser says whether `e` does.
    priv fn _check_macho_section(self, e: *AnnotationEntry, const section: string) {
        var target = self.sc->target_name()
        if !llvm::Triple(llvm::Triple::normalize(kairo::sref(target))).isOSBinFormatMachO() {
            return
        }

        var segment        = llvm::StringRef()
        var name           = llvm::StringRef()
        var flags:     u32 = 0
        var has_flags      = false
        var stub_size: u32 = 0
        var err = llvm::MCSectionMachO::ParseSectionSpecifier(
            kairo::sref(section),
            &segment,
            &name,
            &flags,
            &has_flags,
            &stub_size,
        )

        if err as bool {
            var text = llvm::toString(std::move(err))
            var why  = string_from_ref(llvm::StringRef(text))
            self._bad_arg(
                e,
                self._arg(e, 0)->range,
                f"{LangAttrs::quoted(LangAttrs::link_section())} on this target: {why}; name both, as in '{LangAttrs::at(LangAttrs::link_section())}(\"__DATA,mydata\")'",
            )
        }
    }

    /// `d`, a definition of this file placed in a section.
    priv fn _note_section(self, d: *Decl) {
        var e = attr_marking(self.sc, d, LangAttrs::link_section()).entry
        if e == &null {
            return
        }

        var section = AttrFacts::link_section_value(e)
        var *f?     = dyn_cast<FunctionDecl>(d)
        var defines = if (f != &null) => (self._is_free_fn(f) && f->has_body() && !f->is_eval())
                      else => self._is_plain_global(d)

        if section.is_empty() || !defines {
            return
        }

        self._sec_names.push(section.copy())
        self._sec_kinds.push(self._section_kind(d))
        self._sec_at.push(unwrap!(e)->range)
    }

    /// An imported function this file uses is declared, section and all, in
    /// what the backend compiles here.
    priv fn _note_imported_section(self, d: *Decl) {
        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null {
            return
        }

        var *pattern? = decl_pattern(d)
        var *home?    = tu_of(unwrap!(pattern)->semantic_dc)
        if home == &null || home == self.sc->tu {
            return
        }

        var section = AttrFacts::link_section_value(
            attr_marking(self.sc, d, LangAttrs::link_section()).entry,
        )

        if section.is_empty() {
            return
        }

        self._imp_names.push(section.copy())
        self._imp_at.push(f->name.range)
    }

    priv fn _section_kind(self, d: *Decl) -> SectionKind {
        var *v? = dyn_cast<VariableDecl>(d)
        if v == &null {
            return SectionKind::Code
        }

        var t = if (v->type_ != &null) => (unwrap!(v->type_)->canonical) else => &null
        if !Speller::read_only(unwrap!(v)) || type_destroys(self.sc, t) || self._calls_at_start(v->init) {
            return SectionKind::Writable
        }

        return if (self._fixed_at_link(v->init, 0)) => (SectionKind::Constant)
               else => SectionKind::Either
    }

    /// `e` calls a Kairo function that only runs when the program does, so
    /// the value is stored then.
    priv fn _calls_at_start(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return false
        }

        var *bin? = dyn_cast<BinaryOperatorExpr>(x)
        if bin != &null && bin->resolved_op == &null {
            return self._calls_at_start(bin->lhs) || self._calls_at_start(bin->rhs)
        }

        var *cv? = dyn_cast<TypeCastExpr>(x)
        if cv != &null && cv->resolved_op == &null {
            return self._calls_at_start(cv->operand)
        }

        var *c? = dyn_cast<CallExpr>(x)
        if c == &null || c->ctor_decl != &null {
            return false
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(c))
        return f != &null && !f->is_eval() && !decl_has_ffi_linkage(f)
    }

    /// The backend evaluates `e` before the program starts, so a constant it
    /// initializes stays in read-only memory. False where this cannot tell.
    priv fn _fixed_at_link(self, e: *Expr?, depth: u32) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null || depth > 16 {
            return false
        }

        if x->type_ != &null && ScriptRules(self.sc).constant(x, x->type_) {
            return true
        }

        var *un? = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null {
            if un->resolved_op != &null || un->op_token.kind == TokenKind::OpStar {
                return false
            }

            // the address of a global is the linker's to fill in
            if un->op_token.kind == TokenKind::OpAmp {
                var *n? = dyn_cast_if_present<NamedIdentExpr>(
                    self._tu.strip_parens(un->operand),
                )

                var *g?  = if (n != &null) => (n->resolved_decl) else => &null
                var *gv? = dyn_cast_if_present<VariableDecl>(g)
                return gv != &null && !gv->is_thread && is_global_storage(gv)
            }

            return self._fixed_at_link(un->operand, depth + 1)
        }

        var *bin? = dyn_cast<BinaryOperatorExpr>(x)
        if bin != &null {
            return bin->resolved_op == &null
                && self._fixed_at_link(bin->lhs, depth + 1)
                && self._fixed_at_link(bin->rhs, depth + 1)
        }

        var *cv? = dyn_cast<TypeCastExpr>(x)
        if cv != &null {
            return cv->resolved_op == &null && self._fixed_at_link(cv->operand, depth + 1)
        }

        var *named? = dyn_cast<NamedIdentExpr>(x)
        if named != &null {
            return self._fixed_name(named->resolved_decl, depth)
        }

        var *ch? = dyn_cast<ChainExpr>(x)
        if ch != &null {
            return ch->steps.size() > 0
                && self._fixed_name(
                    ch->steps.get(ch->steps.size() - 1)->resolved_decl,
                    depth,
                )
        }

        var *call? = dyn_cast<CallExpr>(x)
        if call != &null {
            var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(call))
            return f != &null && f->is_eval() && self._all_fixed(call->args, depth)
        }

        var *tup? = dyn_cast<TupleLiteralExpr>(x)
        if tup != &null {
            return self._all_fixed(tup->elements, depth)
        }

        var *list? = dyn_cast<ListLiteralExpr>(x)
        if list != &null {
            return self._all_fixed(list->elements, depth)
        }

        var *variant? = dyn_cast<VariantInitExpr>(x)
        if variant != &null {
            return self._all_fixed(variant->fields, depth)
        }

        var *init? = dyn_cast<NamedInitializerExpr>(x)
        if init == &null {
            return false
        }

        // A field left out takes its default, which must be fixed too.
        var fields = decl_stored_fields(self._tu.record_decl(x->type_))
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd? = fields[i]
            if fd != &null && fd->init != &null && !self._fixed_at_link(fd->init, depth + 1) {
                return false
            }
        }

        for var i: usize = 0; i < init->fields.size(); ++i {
            if !self._fixed_at_link(init->fields.get(i)->value, depth + 1) {
                return false
            }
        }

        return true
    }

    priv fn _all_fixed(self, es: FrozenList<*Expr>, depth: u32) -> bool {
        for var i: usize = 0; i < es.size(); ++i {
            if !self._fixed_at_link(es[i], depth + 1) {
                return false
            }
        }

        return true
    }

    priv fn _fixed_name(self, d: *Decl?, depth: u32) -> bool {
        if isa_and_present<EnumVariantDecl>(d) {
            return true
        }

        var *v? = dyn_cast_if_present<VariableDecl>(d)
        return v != &null
            && Speller::read_only(unwrap!(v))
            && self._fixed_at_link(v->init, depth + 1)
    }

    /// Two kinds in one section (SC144E), at the second one written here
    /// with a note at the first. Constants and writable variables that
    /// cannot be told apart share one.
    priv fn _check_sections(self) {
        for var i: usize = 0; i < self._sec_names.size(); ++i {
            var first = SourceRange::invalid()
            var other = SectionKind::Code
            for var j: usize = 0; j < self._imp_names.size(); ++j {
                if self._imp_names[j] == self._sec_names[i]
                    && self._sec_kinds[i] != SectionKind::Code {
                    first = self._imp_at[j]
                    break
                }
            }

            for var j: usize = 0; j < i && !first.is_valid(); ++j {
                if self._sec_names[j] == self._sec_names[i]
                    && kinds_clash(self._sec_kinds[j], self._sec_kinds[i]) {
                    first = self._sec_at[j]
                    other = self._sec_kinds[j]
                }
            }

            if !first.is_valid() {
                continue
            }

            var what = if (other == SectionKind::Code
                           || self._sec_kinds[i] == SectionKind::Code) => ("a function and a variable")
                       else => "read-only and writable data"
            var b = self.sc->diag->report(
                DiagID::SC144E,
                self._sec_at[i].start,
                f"section '{self._sec_names[i]}' cannot hold both {what}; give one of them a section of its own",
            )

            b.first(self._sec_at[i])
            b.note(first.start, f"'{self._sec_names[i]}' holds the other here")->child_first(
                first,
            )

            b.emit()
        }
    }

    /// `@init_priority(N)`: on a variable at file or module scope (a local
    /// static is built on first use, a thread one per thread), N one
    /// integer literal in the range of the TU's tier
    /// (AttrFacts::init_priority_min / max): a program's above every
    /// library's, so every library global initializes first.
    priv fn _check_init_priority(self, d: *Decl, e: *AnnotationEntry) {
        var nm = LangAttrs::init_priority()
        if !self._is_plain_global(d) {
            self._misplaced(
                e,
                nm,
                "applies only to a variable at file or module scope that is not 'thread' or 'eval'",
                d->range,
                "declaration",
            )

            return
        }

        var at = e->range
        if e->args.size() == 1 {
            var *a = self._arg(e, 0)
            if !is_null_addr(a) {
                at = a->range
            }
        }

        var n = AttrFacts::init_priority_value(e)
        if n == u64::MAX {
            self._bad_arg(
                e,
                at,
                f"{LangAttrs::quoted(nm)} takes one integer literal, the priority: '{LangAttrs::at(nm)}(1000)'",
            )

            return
        }

        var lib = self.sc->in_library()
        var lo  = AttrFacts::init_priority_min(lib)
        var hi  = AttrFacts::init_priority_max(lib)
        if n >= lo && n <= hi {
            return
        }

        var tier  = AttrFacts::library_init_priority()
        var whose = if (lib) => ("a library's") else => "a program's"
        var why = if (lib) => (f"{tier} is the libraries' default and the program's globals come after it")
                  else => f"{tier} and below order the libraries' globals, which initialize first"
        var text = if (n == u64::MAX - 1) => ("the priority") else => f"{n}"
        var b = self.sc->diag->report(
            DiagID::SC395E,
            at.start,
            f"init priority {text} is out of range: {whose} is from {lo} to {hi}; {why}",
        )

        b.first(at, f"not from {lo} to {hi}")
        b.note(d->range.start, "the global it orders")
        var near = if (n < lo) => (lo) else => hi
        b.fix(at, f"{near}", f"use {near}")
        b.emit()
    }

    priv fn _check_export(self, d: *Decl, e: *AnnotationEntry) {
        var nm  = LangAttrs::export_fn()
        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null || !self._is_free_fn(f) {
            self._misplaced(
                e,
                nm,
                "applies only to a free function; to export a method, export a free function that calls it",
                d->range,
                "declaration",
            )

            return
        }

        if !f->has_body() {
            self._misplaced(
                e,
                nm,
                "applies only to a function defined here, with a body",
                d->range,
                "declaration",
            )

            return
        }

        var fname = self._tu.decl_name(d)
        if fname == entry_point_name() {
            self._misplaced(
                e,
                nm,
                "does not apply to the program's entry point",
                d->range,
                "declaration",
            )

            return
        }

        // The name: one plain string literal that is a C identifier.
        var at                      = e->range
        var sl: *StringLiteralExpr? = null
        if e->args.size() >= 1 && !is_null_addr(self._arg(e, 0)) {
            var *a0 = self._arg(e, 0)
            at = a0->range
            if isa<StringLiteralExpr>(a0) {
                sl = cast<StringLiteralExpr>(a0)
            }
        }

        if e->args.size() != 1 || sl == &null || sl->is_format() || sl->is_bytes() {
            self._bad_arg(
                e,
                at,
                LangAttrs::quoted(nm) + " takes one string literal, the C name: '" + LangAttrs::at(
                    nm,
                ) + "(\"render\")'",
            )

            return
        }

        var cname = AttrFacts::string_text(sl)
        if !AttrFacts::is_c_ident(cname) {
            var b = self.sc->diag->report(
                DiagID::SC144E,
                at.start,
                "'" + cname + "' is not a C identifier; " + LangAttrs::quoted(
                    nm,
                ) + " needs letters, digits and '_', not starting with a digit",
            )

            b.first(at)
            var fixed = self._c_ident_of(cname)
            if fixed.size() > 0 {
                b.fix(at, "\"" + fixed + "\"", "use '" + fixed + "'")
            }

            b.emit()
            return
        }

        if cname.starts_with("__kairo_") {
            self._bad_arg(
                e,
                at,
                "'" + cname + "' begins with '__kairo_', which is reserved for the compiler",
            )

            return
        }

        // The signature: one C function, with C types.
        var ok  = true
        var who = "'" + fname + "'"
        var gps = decl_generic_params(d)
        if gps.size() > 0 {
            var *gp = gps[0]
            var b = self.sc->diag->report(
                DiagID::SC369E,
                e->range.start,
                "generic function " + who + " cannot be exported: a C name names one function, and a generic function is one per instance",
            )

            b.first(e->range)
            b.note(gp->range.start, "the generic parameters are here")->child_first(
                gp->range,
            )

            b.note(
                "export a function that is not generic and calls the instance it needs",
            )

            b.emit()
            return
        }

        if f->is_eval() {
            self._not_exportable(
                e,
                f->name.range,
                "eval function " + who + " cannot be exported: it has no code at run time",
            )

            ok = false
        }

        if f->is_async() {
            self._not_exportable(
                e,
                f->name.range,
                "async function " + who + " cannot be exported: it returns a task, which C cannot receive",
            )

            ok = false
        }

        if f->panic_set.size() > 0 {
            var pat = if (f->panic_range.is_valid()) => (f->panic_range) else => d->range
            self._not_exportable(
                e,
                pat,
                who.copy() + " can panic, so it cannot be exported: its result carries the panic, which C cannot read",
            )

            ok = false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            var pname = self._tu.decl_name(p)
            if p->is_pack {
                self._not_exportable(
                    e,
                    p->range,
                    "parameter '" + pname + "' of " + who + " is variadic, which a C function exported this way cannot take",
                )

                ok = false
                continue
            }

            if p->mode != ParamMode::Value {
                self._not_exportable(
                    e,
                    p->range,
                    "parameter '" + pname + "' of " + who + " is passed " + param_mode_name(
                        p->mode,
                    ) + ", as a C++ reference, which C has no type for; take a pointer instead",
                )

                ok = false
                continue
            }

            if !self._c_type(p->type_, false) {
                var pt = if (p->type_ != &null && unwrap!(p->type_)->range.is_valid()) => (unwrap!(p->type_)->range)
                         else => p->range
                self._not_exportable(
                    e,
                    pt,
                    "parameter '" + pname + "' of " + who + " has type '" + self._tu.str(
                        p->type_,
                    ) + "', which " + self._not_c_why(p->type_),
                    p->type_,
                )

                ok = false
            }
        }

        if !self._c_type(f->return_type, true) {
            var rt = if (f->return_type != &null
                         && unwrap!(f->return_type)->range.is_valid()) => (unwrap!(f->return_type)->range)
                     else => d->range
            self._not_exportable(
                e,
                rt,
                who.copy() + " returns '" + self._tu.str(
                    f->return_type,
                ) + "', which " + self._not_c_why(f->return_type),
                f->return_type,
            )

            ok = false
        }

        if !ok {
            return
        }

        for var i: usize = 0; i < self._exp_fns.size(); ++i {
            if self._exp_fns[i] == f {
                // A second `@export` on one function: it would have two C names.
                self._bad_arg(
                    e,
                    e->range,
                    who.copy() + " is already exported; a function has one " + LangAttrs::quoted(
                        nm,
                    ),
                )

                return
            }
        }

        self._exp_names.push(cname.copy())
        self._exp_at.push(e->range)
        self._exp_fns.push(f)
    }

    /// `t` is the builtin `k`, top-level qualifiers aside.
    priv fn _is_builtin(self, t: *Type?, k: BuiltinKind) -> bool {
        return t != &null
            && self._tu.is_builtin(
                if (t->canonical != &null) => (t->canonical) else => t,
                k,
            )
    }

    /// Parameter `i` of handler kind `k` has type `t`: `(usize, usize)` for
    /// out of memory, `(*const u8, usize, i32)` for a crash and a signal.
    priv fn _handler_param(self, k: HandlerKind, i: usize, t: *Type?) -> bool {
        if k == HandlerKind::Oom {
            return self._is_builtin(t, BuiltinKind::USize)
        }

        if i == 1 {
            return self._is_builtin(t, BuiltinKind::USize)
        }

        if i == 2 {
            return self._is_builtin(t, BuiltinKind::I32)
        }

        if t == &null {
            return false
        }

        var *pt? = dyn_cast_if_present<PointerType>(
            canon_unqual(if (t->canonical != &null) => (t->canonical) else => t),
        )

        return pt != &null
            && !pt->is_unsafe_ptr
            && canon_has_const(pt->pointee)
            && self._is_builtin(pt->pointee, BuiltinKind::U8)
    }

    /// SC389E at `at`, with a note at the attribute. `sig`, when valid, is
    /// what the fix-it replaces with the kind's signature.
    priv fn _not_a_handler(self,
                           e:         *AnnotationEntry,
                           k:         HandlerKind,
                           at:        SourceRange,
                           const msg: string,
                           sig:       SourceRange = SourceRange::invalid()) {
        var an = LangAttrs::quoted(LangAttrs::handler_spelling(k))
        var b  = self.sc->diag->report(DiagID::SC389E, at.start, msg.copy())
        b.first(at)
        b.note(
            DiagCode(DiagID::SC389N),
            e->range.start,
            an.copy() + " is written here",
        )->child_first(e->range)

        if sig.is_valid() {
            b.fix(
                sig,
                LangAttrs::handler_signature(k) + " ",
                "write the signature " + an + " takes",
            )
        }

        b.emit()
    }

    /// SC144E for a `@handler` that names no kind: none, more than one, or
    /// a word that is not one of the three.
    priv fn _bad_handler_kind(self, e: *AnnotationEntry) {
        var an    = LangAttrs::quoted(LangAttrs::handler_attr())
        var kinds = "oom, crash or signal"
        if e->args.size() == 0 {
            self._bad_arg(
                e,
                e->range,
                an + " takes the kind of handler: " + kinds,
            )

            return
        }

        if e->args.size() > 1 {
            self._bad_arg(
                e,
                self._arg(e, 1)->range,
                an + " takes one kind, and a function is the handler of one: " + kinds,
            )

            return
        }

        var *arg = self._arg(e, 0)
        if is_null_addr(arg) || !isa<NamedIdentExpr>(arg) {
            self._bad_arg(
                e,
                e->range,
                an + " takes its kind as a word: " + kinds,
            )

            return
        }

        var word = self.sc->ctx->get_spelling(cast<NamedIdentExpr>(arg)->name)
        self._bad_arg(
            e,
            arg->range,
            f"'{word}' is not a kind of handler: {kinds}",
        )
    }

    priv fn _check_handler(self, d: *Decl, e: *AnnotationEntry) {
        var k = AttrFacts::handler_kind_of(e)
        if k == HandlerKind::COUNT {
            self._bad_handler_kind(e)
            return
        }

        var nm  = LangAttrs::handler_spelling(k)
        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null || !self._is_free_fn(f) {
            var why = "applies only to a free function"
            if f != &null {
                why += "; a method cannot be called without its object"
            }

            self._misplaced(e, nm, why, d->range, "declaration")
            return
        }

        if !f->has_body() {
            self._misplaced(
                e,
                nm,
                "applies only to a function defined here, with a body",
                d->range,
                "declaration",
            )

            return
        }

        var fname = self._tu.decl_name(d)
        if fname == entry_point_name() {
            self._misplaced(
                e,
                nm,
                "does not apply to the program's entry point",
                d->range,
                "declaration",
            )

            return
        }

        // A function is one handler: the first `@handler` it carries is the
        // one AttrFacts::handler_of reads.
        for var i: usize = 0; i < d->annotations.size(); ++i {
            var *o = d->annotations.get(i)
            if o->kind != AnnotationKind::Attribute || o->name != e->name {
                continue
            }

            if o != e {
                self._not_a_handler(
                    e,
                    k,
                    e->range,
                    "'" + fname + "' carries more than one " + LangAttrs::quoted(
                        LangAttrs::handler_attr(),
                    ) + ": a function is the handler of one kind",
                )

                return
            }

            break
        }

        var who = "'" + fname + "'"
        var an  = LangAttrs::quoted(nm)
        var ok  = true
        if AttrFacts::find(f, LangAttrs::export_fn()) != &null {
            self._not_a_handler(
                e,
                k,
                f->name.range,
                who.copy() + " is a handler and carries " + LangAttrs::quoted(
                    LangAttrs::export_fn(),
                ) + ": the handler is already its one C name",
            )

            ok = false
        }

        var gps = decl_generic_params(d)
        if gps.size() > 0 {
            self._not_a_handler(
                e,
                k,
                gps[0]->range,
                "generic function " + who + " cannot be a handler: a program has one, and a generic function is one per instance",
            )

            ok = false
        }

        if f->is_eval() || f->is_async() {
            var what = if (f->is_eval()) => ("eval") else => "async"
            self._not_a_handler(
                e,
                k,
                f->name.range,
                what + " function " + who + " cannot be a handler: the runtime calls a handler as a plain function",
            )

            ok = false
        }

        if f->is_panic() || f->has_panic_set() {
            var pat = if (f->panic_range.is_valid()) => (f->panic_range) else => f->name.range
            self._not_a_handler(
                e,
                k,
                pat,
                who.copy() + " can panic, so it cannot be a handler: nothing called it that a panic could be handed to",
            )

            ok = false
        }

        if AttrFacts::find_unwind(f, false) != &null {
            self._not_a_handler(
                e,
                k,
                f->name.range,
                who.copy() + " is " + LangAttrs::quoted(
                    LangAttrs::unwind(),
                ) + ", so it cannot be a handler: a handler does not unwind into the code that failed",
            )

            ok = false
        }

        // The signature, whole: the parameters by value and of the kind's
        // types, and the result. The fix-it rewrites everything between the
        // name and the body.
        var want: usize = if (k == HandlerKind::Oom) => (2) else => 3
        var good        = f->params.size() == want
        for var i: usize = 0; good && i < f->params.size(); ++i {
            var *p = f->params[i]
            good = !is_null_addr(p)
                && !p->is_self
                && !p->is_pack
                && p->mode == ParamMode::Value
                && self._handler_param(k, i, p->type_)
        }

        if good && !f->is_noreturn {
            good = k == HandlerKind::Oom && self._is_builtin(f->return_type, BuiltinKind::Bool)
        }

        if !good {
            var sig = SourceRange::invalid()
            if f->body_block != &null && gps.size() == 0 {
                sig = SourceRange(
                    f->name.range.end,
                    unwrap!(f->body_block)->range.start,
                )
            }

            var takes = "'fn " + fname + LangAttrs::handler_signature(k) + "'"
            if k == HandlerKind::Oom {
                takes += " (or '-> bool': true tries the allocation again)"
            }

            self._not_a_handler(
                e,
                k,
                f->name.range,
                who.copy() + " does not have the signature " + an + " takes: " + takes,
                sig,
            )

            ok = false
        }

        if !ok {
            return
        }

        // The builtin library calls a handler only in a build whose every
        // file was compiled with the kind's macro, which the driver defines
        // for a handler it found at file scope. This one it did not find:
        // nothing would call it, so it is refused, never dropped silently.
        var *o = &self.sc->opts
        if o->handlers_scanned && (o->handlers_set & ((1 as u8) << (k as u8))) == 0 {
            self._not_a_handler(
                e,
                k,
                f->name.range,
                who.copy() + " is a handler the build does not find: " + an + " is read at file scope only, not inside an 'eval if', so nothing would call it; write it at file scope, or build with -D" + LowerTargets::handler_set_macro(
                    k,
                ),
            )

            return
        }

        var first: *FunctionDecl? = null
        for var i: usize = 0; i < self._hnd_fns.size(); ++i {
            if self._hnd_kinds[i] == k {
                first = self._hnd_fns[i]
            }
        }

        if first == &null {
            self._hnd_fns.push(f)
            self._hnd_kinds.push(k)
            return
        }

        if first == f {
            self._bad_arg(
                e,
                e->range,
                who.copy() + " is already the program's " + an,
            )

            return
        }

        var b = self.sc->diag->report(
            DiagID::SC390E,
            e->range.start,
            "a program has one " + an + ", and '" + self._tu.decl_name(first) + "' is it already",
        )

        b.first(e->range)
        b.note(
            DiagCode(DiagID::SC390N),
            first->name.range.start,
            "the first " + an + " is here",
        )->child_first(first->name.range)

        b.emit()
    }

    /// Two exports of one name, or an export named like an `ffi "c"`
    /// function this file defines (other than the exported function itself,
    /// which then keeps its one symbol): each pair defines one C symbol twice.
    priv fn _check_export_clashes(self) {
        for var i: usize = 0; i < self._exp_names.size(); ++i {
            var clash: *Decl? = null
            var first         = SourceRange::invalid()
            for var j: usize = 0; j < i; ++j {
                if self._exp_names[j] == self._exp_names[i] {
                    clash = self._exp_fns[j]
                    first = self._exp_at[j]
                    break
                }
            }

            if clash == &null {
                for var j: usize = 0; j < self._cfn_names.size(); ++j {
                    if self._cfn_names[j] == self._exp_names[i]
                        && self._cfn_fns[j] != self._exp_fns[i] {
                        clash = self._cfn_fns[j]
                        first = clash->range
                        break
                    }
                }
            }

            if clash == &null {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC370E,
                self._exp_at[i].start,
                "'" + self._exp_names[i] + "' is already the C name of '" + self._tu.decl_name(
                    clash,
                ) + "'; two functions cannot define one C symbol",
            )

            b.first(self._exp_at[i])
            b.note(first.start, "'" + self._exp_names[i] + "' is defined here")->child_first(
                first,
            )

            b.emit()
        }
    }

    /// # positions

    priv fn _is_record(self, d: *Decl) -> bool {
        return isa<ClassDecl>(d) || isa<StructDecl>(d) || isa<UnionDecl>(d)
    }

    /// A constructor takes `self`; a free function, a static one or a
    /// method named otherwise never is one. An extension adds no constructors:
    /// a method named after the type it extends is SC376E, any other is plain.
    /// A function with no record owner (an interface's requirement, an
    /// imported one) is left to the other rules
    priv fn _may_be_transfer_ctor(self, f: *FunctionDecl) -> bool {
        if !f->is_method() {
            return false
        }

        var *ext? = decl_extension_of(f)
        if ext != &null {
            // the written name decides only where no record is known: through
            // an alias it is not the constructor's name
            var *rec? = self._tu.extended_record(ext)
            return if (rec != &null) => decl_is_ctor_of(f, rec, self.sc->ctx)
                   else => decl_is_written_ctor(f, self.sc->ctx)
        }

        var owner: *Decl? = null
        if f->semantic_dc != &null {
            owner = unwrap!(f->semantic_dc)->owner_decl()
        }

        if !isa_and_present<ClassDecl>(owner)
            && !isa_and_present<StructDecl>(owner)
            && !isa_and_present<UnionDecl>(owner) {
            return true
        }

        return self._tu.decl_name(f) == self._tu.decl_name(owner)
    }

    priv fn _check_decl_attr(self, d: *Decl, e: *AnnotationEntry) {
        var nm = self._spell(e)
        if self._reserved_or_unknown(e, nm) {
            return
        }

        // No attribute applies to an import, whatever its arguments. Its
        // range is not the line it is written on, so no note points at it.
        // The fix-it leaves the import at the start of its line.
        if isa<ImportDecl>(d) {
            self._misplaced(
                e,
                nm,
                "does not apply to an import",
                SourceRange::invalid(),
                "declaration",
                self._with_blanks(e->range),
            )

            return
        }

        self._check_arg_forms(e, nm)

        var fnd = isa<FunctionDecl>(d)
        // Reported where they are stamped (see the file header).
        if nm == LangAttrs::open_enum()
            || nm == LangAttrs::hot_path()
            || nm == LangAttrs::cold_path()
            || nm == LangAttrs::pure_fn()
            || nm == LangAttrs::preserve_most()
            || nm == LangAttrs::preserve_all()
            || nm == LangAttrs::preserve_none()
            || nm == LangAttrs::no_inline()
            || nm == LangAttrs::always_inline() {
            return
        }

        // A function's is TargetCheck's.
        if nm == LangAttrs::target() {
            if !fnd {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a function",
                    d->range,
                    "declaration",
                )
            }

            return
        }

        // A file-scope line, which ASTParse takes before any declaration.
        if nm == LangAttrs::set_file_target() {
            self._file_target_misplaced(e)
            return
        }

        if nm == LangAttrs::allocator() {
            if ScopedAllocatorCheck::decl_target(d) {
                ScopedAllocatorCheck(self.sc).check_decl(d, e)
            } else {
                self._misplaced(
                    e,
                    nm,
                    ScopedAllocatorCheck::where_it_applies(),
                    d->range,
                    "declaration",
                )
            }

            return
        }

        if nm == LangAttrs::implicit_conversion() {
            if !fnd {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a conversion operator: 'fn op as (self) -> T' in a type's body",
                    d->range,
                    "declaration",
                )
            }

            return
        }

        if nm == LangAttrs::transfer_copy() || nm == LangAttrs::transfer_move() {
            if !fnd || !self._may_be_transfer_ctor(cast<FunctionDecl>(d)) {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a copy or move constructor",
                    d->range,
                    "declaration",
                )

                // The parser stamped FunctionDecl::transfer from the
                // attribute alone; a refused one must not count as a
                // transfer constructor (SC057E, the class's category).
                if fnd {
                    cast<FunctionDecl>(d)->transfer = TransferKind::NotTransfer
                }
            }

            return
        }

        if nm == LangAttrs::no_unwind() || nm == LangAttrs::unwind() {
            if !fnd {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a function",
                    d->range,
                    "declaration",
                )
            } else {
                var refused = self._check_unwind_header(
                    e,
                    AttrFacts::says_never_unwinds(e, nm),
                    cast<FunctionDecl>(d),
                )

                if nm == LangAttrs::no_unwind() && !refused && e->args.size() == 0 {
                    self._old_no_unwind(e, cast<FunctionDecl>(d))
                }
            }

            return
        }

        if nm == LangAttrs::must_use() {
            if !fnd {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a function or a method",
                    d->range,
                    "declaration",
                )
            }

            return
        }

        if nm == LangAttrs::likely()
            || nm == LangAttrs::unlikely()
            || nm == LangAttrs::unpredictable() {
            self._misplaced(
                e,
                nm,
                "applies only to an 'if' statement",
                d->range,
                "declaration",
            )

            return
        }

        if nm == LangAttrs::unchecked() {
            self._misplaced(
                e,
                nm,
                "applies only to an 'eval if' statement",
                d->range,
                "declaration",
            )

            return
        }

        if nm == LangAttrs::param_inout() {
            self._misplaced(
                e,
                nm,
                "is a parameter passing mode; it is written on a function or closure parameter",
                d->range,
                "declaration",
            )

            return
        }

        if nm == LangAttrs::assume() {
            self._misplaced(
                e,
                nm,
                f"is a statement of its own: '{LangAttrs::at(LangAttrs::assume())}(cond)'",
                d->range,
                "declaration",
            )

            return
        }

        if nm == LangAttrs::packed() || nm == LangAttrs::relocatable() {
            if !self._is_record(d) {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a class, struct or union",
                    d->range,
                    "declaration",
                )

                return
            }

            if AttrFacts::bare(e) && nm == LangAttrs::packed() {
                self._check_packed_with(d, e, LangAttrs::pack())
            }

            return
        }

        if nm == LangAttrs::pack() {
            self._check_pack(d, e)
            return
        }

        if nm == LangAttrs::fieldwidth() {
            self._check_bitfield(d, e)
            return
        }

        if nm == LangAttrs::layout() {
            self._check_layout(d, e)
            return
        }

        if nm == LangAttrs::overlap() {
            self._check_overlap(d, e)
            return
        }

        if nm == LangAttrs::align() {
            if !self._is_record(d) && (!isa<FieldDecl>(d)) && !isa<VariableDecl>(d) {
                self._misplaced(
                    e,
                    nm,
                    "applies only to a class, struct, union, field or variable",
                    d->range,
                    "declaration",
                )

                return
            }

            self._check_align(e)
            return
        }

        if nm == LangAttrs::deprecated() {
            self._check_message(e, nm, false)
            return
        }

        if nm == LangAttrs::unavailable() {
            self._check_unavailable(d, e)
            return
        }

        if nm == LangAttrs::no_warn() {
            self._check_no_warn(e, d)
            return
        }

        if nm == LangAttrs::export_fn() {
            self._check_export(d, e)
            return
        }

        if nm == LangAttrs::handler_attr() {
            self._check_handler(d, e)
            return
        }

        if nm == LangAttrs::init_priority() {
            self._check_init_priority(d, e)
            return
        }

        if nm == LangAttrs::link_section() {
            self._check_link_section(d, e)
            return
        }

        // A known name this pass has no rule for: its owner decides.
    }

    /// An attribute on a statement (not a declaration statement: those
    /// attributes are the declaration's), an expression or a type.
    priv fn _check_other_attr(self,
                              e:          *AnnotationEntry,
                              owner:      SourceRange,
                              const what: string,
                              is_if:      bool,
                              is_stmt:    bool) {
        var nm = self._spell(e)
        if self._reserved_or_unknown(e, nm) {
            return
        }

        self._check_arg_forms(e, nm)
        if nm == LangAttrs::likely()
            || nm == LangAttrs::unlikely()
            || nm == LangAttrs::unpredictable() {
            if !is_if {
                self._misplaced(
                    e,
                    nm,
                    "applies only to an 'if' statement",
                    owner,
                    what,
                )
            }

            return
        }

        // `is_if` is any conditional, `eval if` included: visit_stmt lets
        // the `eval if` one through before it gets here.
        if nm == LangAttrs::unchecked() {
            self._misplaced(
                e,
                nm,
                "applies only to an 'eval if' statement",
                owner,
                what,
            )

            return
        }

        // ASTParse reports the function attributes on a statement.
        if is_stmt
            && (nm == LangAttrs::hot_path()
                || nm == LangAttrs::cold_path()
                || nm == LangAttrs::pure_fn()
                || nm == LangAttrs::preserve_most()
                || nm == LangAttrs::preserve_all()
                || nm == LangAttrs::preserve_none()
                || nm == LangAttrs::no_inline()
                || nm == LangAttrs::always_inline()) {
            return
        }

        if nm == LangAttrs::set_file_target() {
            self._file_target_misplaced(e)
            return
        }

        // A block statement is ScopedAllocatorCheck's (visit_stmt).
        if nm == LangAttrs::allocator() {
            self._misplaced(
                e,
                nm,
                ScopedAllocatorCheck::where_it_applies(),
                owner,
                what,
            )

            return
        }

        var place = "a type"
        if is_stmt {
            place = "a statement"
        } else if what == "expression" {
            place = "an expression"
        }

        self._misplaced(e, nm, "does not apply to " + place, owner, what)
    }

    /// # the walk

    fn visit_decl(self, n: *Decl) -> bool {
        if is_null_addr(n) {
            return true
        }

        if self._mode == 2 {
            self._note_section(n)
            var *ue? = AttrFacts::find(
                n,
                LangAttrs::unavailable(),
                attr_local_table(self.sc, n),
            )

            if ue != &null {
                self._unavail += 1
                self._check_unavailable_virtual(n, unwrap!(ue))
            }

            // Past every TU's typing, so each field's alignment is known;
            // before codegen and `--emit-headers`, which spell the caps.
            if self._is_record(n) {
                EnumLayoutQuery(self.sc).stamp_pack_caps(n)
            }

            var *bf? = dyn_cast<FieldDecl>(n)
            if bf != &null && bf->is_bitfield {
                self._check_bitfield_enum(unwrap!(bf))
            }

            return true
        }

        // The C symbols this file defines, for _check_export_clashes.
        if self._mode == 1 {
            var *cf? = dyn_cast<FunctionDecl>(n)
            if cf != &null && cf->is_ffi_c() && cf->has_body() {
                self._cfn_names.push(self._tu.decl_name(n))
                self._cfn_fns.push(cf)
            }
        }

        if !n->has_attribute() {
            return true
        }

        for var i: usize = 0; i < n->annotations.size(); ++i {
            var *e = n->annotations.get(i)
            // an invalid range: a lowering pass wrote it, nobody spelled it
            if is_null_addr(e)
                || e->kind != AnnotationKind::Attribute
                || e->name == u32::MAX
                || e->range.is_invalid() {
                continue
            }

            if self._mode == 1 {
                self._check_decl_attr(n, e)
                continue
            }

            // register_suppressions: the valid codes only; run() reports the rest.
            if self._spell(e) != LangAttrs::no_warn() {
                continue
            }

            for var j: usize = 0; j < e->args.size(); ++j {
                var why = ""
                var id = self._warning_code(
                    self._code_text(self._arg(e, j)),
                    &why,
                )

                if id == DiagID::Invalid {
                    continue
                }

                var c = DiagCode(id)
                self.sc->diag->quiet_in(
                    diag_policy_key(c.category(), c.number()),
                    n->range,
                )
            }
        }

        return true
    }

    fn dispatch_decl(self, d: *Decl?) -> *Decl? {
        if self._mode != 2 || d == &null {
            return RecursiveASTVisitor<AttributeCheck>::dispatch_decl(self, d)
        }

        var outer = self._unavail
        self._within.push(d)
        var *r? = RecursiveASTVisitor<AttributeCheck>::dispatch_decl(self, d)
        self._within.pop()
        self._unavail = outer
        return r
    }

    fn visit_stmt(self, n: *Stmt) -> bool {
        if is_null_addr(n) || self._mode != 1 || !n->has_attribute() {
            return true
        }

        var is_if = isa<ConditionalStmt>(n)
        for var i: usize = 0; i < n->annotations.size(); ++i {
            var *e = n->annotations.get(i)
            if is_null_addr(e) || e->kind != AnnotationKind::Attribute || e->name == u32::MAX {
                continue
            }

            if isa<CompoundStmt>(n) && ScopedAllocatorExpand::is_attr(self.sc, e) {
                ScopedAllocatorCheck(self.sc).check_block(
                    cast<CompoundStmt>(n),
                    e,
                )

                continue
            }

            if is_if
                && cast<ConditionalStmt>(n)->is_eval
                && self._spell(e) == LangAttrs::unchecked() {
                continue
            }

            self._check_other_attr(e, n->range, "statement", is_if, true)
        }

        return true
    }

    fn visit_expr(self, n: *Expr) -> bool {
        if is_null_addr(n) {
            return true
        }

        // an `@implicit op as` that converts `n` takes it as `self`; its call
        // is no node
        if self._mode == 2 {
            self._receiver_operand(self.sc->implicit_conv_of(n), n)
        }

        if self._mode != 1 || !n->has_attribute() {
            return true
        }

        for var i: usize = 0; i < n->annotations.size(); ++i {
            var *e = n->annotations.get(i)
            if is_null_addr(e) || e->kind != AnnotationKind::Attribute || e->name == u32::MAX {
                continue
            }

            self._check_other_attr(e, n->range, "expression", false, false)
        }

        return true
    }

    fn visit_type(self, n: *Type) -> bool {
        if is_null_addr(n) || self._mode != 1 || !n->has_attribute() {
            return true
        }

        for var i: usize = 0; i < n->annotations.size(); ++i {
            var *e = n->annotations.get(i)
            if is_null_addr(e) || e->kind != AnnotationKind::Attribute || e->name == u32::MAX {
                continue
            }

            if isa<FunctionPointerType>(n) && self._spell(e) == LangAttrs::unwind() {
                self._check_type_unwind(e, cast<FunctionPointerType>(n))
                continue
            }

            self._check_other_attr(e, n->range, "type", false, false)
        }

        return true
    }

    /// `@unwind` or `@unwind(never)` on a written function type. A raw
    /// `unsafe fn` may unwind unless it says `never`; a `fn` value never
    /// does.
    priv fn _check_type_unwind(self, e: *AnnotationEntry, f: *FunctionPointerType) {
        self._check_arg_forms(e, LangAttrs::unwind())
        if e->args.size() != 0 {
            return
        }

        var on     = LangAttrs::quoted(LangAttrs::unwind())
        var remove = "remove " + on
        if AttrFacts::type_has_unwind(f, true, self.sc->imm_table()) {
            var off = LangAttrs::at(LangAttrs::unwind()) + "(" + LangAttrs::unwind_never() + ")"
            var b = self.sc->diag->report(
                DiagID::SC267E,
                e->range.start,
                f"this type is marked both {on} and '{off}'",
            )

            b.first(e->range)
            b.remove(e->range, remove.copy())
            b.emit()
        } else if !f->is_raw && f->call_conv == 0 {
            self._unsupported(
                e,
                on + " on a 'fn' value type is not implemented; only a raw 'unsafe fn' unwinds",
            )
        }
    }

    /// # @deprecated and @unavailable uses

    /// `name_at`: the member's name when the use is a chain step (the
    /// undefined-function error goes there); `at` otherwise.
    priv fn _use(self, d: *Decl?, at: SourceRange, name_at: SourceRange = SourceRange::invalid()) {
        if self._mode != 2 || d == &null || !at.is_valid() {
            return
        }

        // Inside an `@unavailable` declaration nothing is compiled, so
        // nothing there is a use.
        if self._unavail > 0 {
            return
        }

        var un = attr_marking(self.sc, d, LangAttrs::unavailable())
        if un.entry != &null {
            self._report_marked(un, at, DiagID::SC396E, "unavailable")
            return
        }

        if soft_f80(self.sc) && self._holds_f80(unwrap!(d)) && !(at.start in self._seen) {
            self._seen.push(at.start)
            refuse_soft_f80(
                self.sc,
                at,
                f"the 'long double' of '{self._tu.decl_name(d)}'",
            )

            return
        }

        self._note_imported_section(unwrap!(d))
        self._undefined_use(unwrap!(d), if (name_at.is_valid()) => (name_at) else => at)
        self._report_marked(
            attr_marking(self.sc, d, LangAttrs::deprecated()),
            at,
            DiagID::SC146W,
            "deprecated",
        )
    }

    /// A use of `d` is an f80 value with no `f80` written: a C function that
    /// takes or returns a `long double`, a C variable or a field of one, and
    /// an alias of it (`std::ctypes::longdouble`). Not a Kairo variable,
    /// whose initializer is the use.
    priv fn _holds_f80(self, d: *Decl) -> bool {
        var *al? = dyn_cast<TypeAliasDecl>(d)
        if al != &null {
            return self._is_f80(al->aliased)
        }

        var *fd? = dyn_cast<FieldDecl>(d)
        if fd != &null {
            return self._is_f80(fd->type_)
        }

        var *v? = dyn_cast<VariableDecl>(d)
        if v != &null {
            return decl_is_imported(v) && self._is_f80(v->type_)
        }

        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            if self._is_f80(f->params[i]->type_) {
                return true
            }
        }

        return self._is_f80(f->return_type)
    }

    /// `t`, or what it refers to, is f80.
    priv fn _is_f80(self, t: *Type?) -> bool {
        return t != &null
            && self._tu.kind_of(peel_ref(canon_unqual(t->canonical))) == BuiltinKind::F80
    }

    /// A use at `at` of the declaration `m` marks: `id` ("'f' is `word`:
    /// message"), with a note at the attribute. Once per location.
    priv fn _report_marked(self, m: Marking, at: SourceRange, id: DiagID, const word: string) {
        var *e? = m.entry
        if e == &null {
            return
        }

        var *carrier? = m.carrier
        // Inside the marked declaration itself (recursion, its own
        // members): not a use by anyone the diagnostic is for.
        for var i: usize = 0; i < self._within.size(); ++i {
            if self._within[i] == carrier {
                return
            }
        }

        for var i: usize = 0; i < self._seen.size(); ++i {
            if self._seen[i] == at.start {
                return
            }
        }

        self._seen.push(at.start)
        var name = self._tu.decl_name(carrier)
        var msg  = "'" + name + "' is " + word
        if e->args.size() == 1 {
            var *a = self._arg(e, 0)
            if !is_null_addr(a)
                && isa<StringLiteralExpr>(a)
                && !cast<StringLiteralExpr>(a)->is_format() {
                msg += ": " + self._string_text(cast<StringLiteralExpr>(a))
            }
        }

        var b = self.sc->diag->report(id, at.start, msg.copy())
        b.first(at)
        b.note(e->range.start, "'" + name + "' was marked " + word + " here")
        b.emit()
    }

    /// `d` is an `eval` function, a generic function or a member template of
    /// a record that is not generic, and no file defines it: every use needs
    /// the body (a call is evaluated from it, an instance is made from it),
    /// so the program cannot build whatever the use is, unless a
    /// specialization serves the instance (_spec_may_serve). An `inline`
    /// one is R062E at its declaration; an interface requirement, an `ffi`
    /// or a header function is defined elsewhere by design. A member of a
    /// generic record or extension may be served per instance of the record
    /// (`extend G<u8> { fn <U> m }`), which the use's arguments alone do
    /// not tell, so those are not known to be undefined here.
    priv fn _undefined_use(self, d: *Decl, at: SourceRange) {
        var *f? = dyn_cast_if_present<FunctionDecl>(decl_pattern(d))
        if f == &null || f->is_implicit || f->is_inline() || f->is_poisoned() {
            return
        }

        if decl_is_imported(f) || decl_has_ffi_linkage(f) || decl_extension_of(f) != &null {
            return
        }

        var owner: *Decl? = null
        if f->semantic_dc != &null {
            owner = unwrap!(f->semantic_dc)->owner_decl()
        }

        if owner != &null && (isa<InterfaceDecl>(owner) || decl_generic_params(owner).size() > 0) {
            return
        }

        var member = isa_and_present<ClassDecl>(owner)
            || isa_and_present<StructDecl>(owner)
            || isa_and_present<UnionDecl>(owner)
        var generic = f->generic_params.size() > 0
        if !generic && !f->is_eval() {
            return
        }

        if !self.sc->defined_nowhere(unwrap!(f)) {
            return
        }

        if generic && self._spec_may_serve(unwrap!(f), at) {
            return
        }

        for var i: usize = 0; i < self._undef_seen.size(); ++i {
            if self._undef_seen[i] == at.start {
                return
            }
        }

        self._undef_seen.push(at.start)
        var name = self._tu.decl_name(f)
        var why  = "an eval function is evaluated from its body"
        if generic {
            var kind = if (member) => ("a member template") else => "a generic function"
            why = f"each instance of {kind} is made from its body, and no specialization covers this one"
        }

        var b = self.sc->diag->report(
            DiagID::SC496E,
            at.start,
            f"'{name}' is used but no file defines it; {why}",
        )

        b.first(at)
        self.sc->note_never_defined(&b, unwrap!(f))
        b.emit()
    }

    /// A specialization serves the instance of generic `f` used at `at`,
    /// or may: one paired with `f` at the call's arguments
    /// (Speller::served_spec; any paired one when the use is no call), or
    /// one of `f`'s name in a file this one's imports do not reach, which
    /// is not paired yet when this file is checked.
    priv fn _spec_may_serve(self, f: *FunctionDecl, at: SourceRange) -> bool {
        var inst: *InstanceEntry? = null
        for var i: usize = 0; i < self._call_at.size(); ++i {
            if self._call_at[i] == at.start {
                inst = self._call_inst[i]
            }
        }

        var known = true
        if Speller::served_spec(f, inst, self.sc->instances, &known) != &null || !known {
            return true
        }

        return self.sc->spec_named_unreached(
            self._tu.decl_name(f),
            decl_in_generic_scope(f),
        )
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._mode == 2 {
            self._use(n->resolved_decl, n->range)
        }

        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if self._mode != 2 {
            return true
        }

        // what the step at hand is taken from: a variable's storage, or a
        // temporary
        var cat = if (is_temporary(strip_unsafe(n->base))) => (Expr::ValueCategory::RValue)
                  else => Expr::ValueCategory::LValue
        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if is_null_addr(st) {
                continue
            }

            self._use(st->resolved_decl, st->range, st->name_range())

            // `s.f.m()` with m an extension method or interface requirement
            // that is not `const self`: it takes the receiver by reference.
            // A `const self` one reads a copy of the field, and so does any
            // on a field of a temporary (ExtensionLowering::_addressable).
            // Only the base can be a lane.
            var *m? = dyn_cast_if_present<FunctionDecl>(st->resolved_decl)
            if i == 0 {
                self._receiver_operand(m, n->base)
            } else if cat == Expr::ValueCategory::LValue && self._takes_receiver_by_ref(m) {
                var *rs = n->steps.get(i - 1)
                self._bitfield_receiver(
                    dyn_cast_if_present<FieldDecl>(rs->resolved_decl),
                    rs->range,
                    m,
                )
            }

            if m != &null && m->is_method() {
                self._packed_method(n, i, unwrap!(m))
            }

            cat = field_category(st, cat)
        }

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if self._mode == 2 && n->ctor_decl != &null {
            self._use(n->ctor_decl, n->range)
        }

        // Pre-order: the callee's use (visit_named_ident_expr,
        // visit_chain_expr) is walked after this, at the same location.
        var *c? = self._tu.strip_parens(n->callee)
        // `T::m(x, a)`: `x` is the `self` of `m`
        var *q? = dyn_cast_if_present<ChainExpr>(c)
        if self._mode == 2 && q != &null && q->steps.size() > 0 && n->args.size() > 0 {
            var *last = q->steps.get(q->steps.size() - 1)
            if last->access_kind == ChainExpr::AccessKind::ColonColon {
                self._receiver_operand(last->resolved_decl, n->args[0])
            }
        }

        if self._mode == 2 && n->instance != &null && c != &null {
            var loc  = c->range
            var *ch? = dyn_cast<ChainExpr>(c)
            if ch != &null && ch->steps.size() > 0 {
                var *st = ch->steps.get(ch->steps.size() - 1)
                var nr  = st->name_range()
                loc = if (nr.is_valid()) => (nr) else => st->range
            }

            self._call_at.push(loc.start)
            self._call_inst.push(n->instance)
        }

        return true
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if self._mode == 2 && n->resolved_op != &null {
            self._use(n->resolved_op, n->op_token.range)
            // `a + b` that an `op +=` answers writes a copy of `a`
            var *f? = dyn_cast_if_present<FunctionDecl>(n->resolved_op)
            if !OperatorFacts::derives_from_compound(n->op_token.kind, f) {
                // `x in c` calls `c`'s `op in`: `c` is its `self`
                var *recv = if (n->op_token.kind == TokenKind::KwIn) => (n->rhs) else => (n->lhs)
                self._receiver_operand(n->resolved_op, recv)
                self._packed_operand(n->resolved_op, recv, n->op_token.range)
            }
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if self._mode == 2 && n->resolved_op != &null {
            self._use(n->resolved_op, n->op_token.range)
            self._receiver_operand(n->resolved_op, n->lhs)
            self._packed_operand(n->resolved_op, n->lhs, n->op_token.range)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if self._mode == 2 && n->resolved_op != &null {
            self._use(n->resolved_op, n->op_token.range)
            self._receiver_operand(n->resolved_op, n->operand)
            self._packed_operand(n->resolved_op, n->operand, n->op_token.range)
        }

        // `&x`, `const &x`, `unsafe &x`, an `@inout` argument's marker and
        // the object form of `offsetof`, whose address it is.
        if self._mode == 2 && n->op_token.kind == TokenKind::OpAmp {
            self._bitfield_address(n->operand, n->range)
            self._packed_address(n)
        }

        return true
    }

    /// `unsafe &x` is a raw pointer: _packed_address lets it through.
    fn visit_unsafe_expr(self, n: *UnsafeExpr) -> bool {
        if is_null_addr(n->operand) {
            return true
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(
            self._tu.strip_parens(n->operand),
        )

        if u != &null && u->op_token.kind == TokenKind::OpAmp {
            self._raw_operand = u->operand
        }

        return true
    }

    /// An extension method, operator or interface requirement `o` that is not
    /// `const self` takes its receiver `x` by reference; a `const self` one
    /// reads a copy. A lane (SC420E) and a `@fieldwidth` field (SC475E) have
    /// no address, and neither has what a write to one yields, or an `if`
    /// with such an arm. A temporary (a lane or field of one, `v[i]++`, an
    /// `if` with a temporary arm) is a copy already.
    priv fn _receiver_operand(self, o: *Decl?, x: *Expr?) {
        var *f? = dyn_cast_if_present<FunctionDecl>(o)
        if x == &null || !self._takes_receiver_by_ref(f) || is_temporary(strip_unsafe(x)) {
            return
        }

        var *i? = dyn_cast_if_present<IfExpr>(strip_unsafe(x))
        if i != &null {
            self._receiver_operand(o, i->then_expr)
            for var k: usize = 0; k < i->else_ifs.size(); ++k {
                self._receiver_operand(o, i->else_ifs.get(k)->body)
            }

            self._receiver_operand(o, i->else_expr)
            return
        }

        var *s? = subscript_of(written_root(strip_unsafe(x)))
        if s != &null
            && LaneOps(self.sc, &self._tu).lane_address(unwrap!(x), unwrap!(s), f) {
            return
        }

        self._bitfield_address(x, x->range, f)
    }

    /// `f` is a method of a type a lane or a bit-field can hold (a number, a
    /// bool, a plain enum), written as an extension member or as an interface
    /// requirement, that takes `self` by reference. Those types have no other
    /// methods.
    priv fn _takes_receiver_by_ref(self, f: *FunctionDecl?) -> bool {
        return f != &null
            && unwrap!(f)->mutates_receiver()
            && (decl_extension_of(f) != &null || decl_is_requirement(f))
    }

    /// The type form of `offsetof`: a byte offset, which a bit-field has
    /// none of. The object form is its `&operand` (above).
    fn visit_offset_of_expr(self, n: *OffsetOfExpr) -> bool {
        if self._mode == 2 && n->addr == &null {
            self._bitfield_address(n->operand, n->range)
        }

        // the object form is `unsafe &operand`
        if n->addr != &null {
            self._raw_operand = n->operand
        }

        return true
    }

    /// SC475E when `e` names a `@fieldwidth` field (`s.f`, `p->f`, a bare
    /// `f` in a method) or writes one: C++ gives a bit-field no address, so no
    /// pointer, reference or `@inout` argument reaches one. `method` is the one
    /// that would take it as the `self` it writes.
    priv fn _bitfield_address(self, e: *Expr?, at: SourceRange, method: *FunctionDecl? = null) {
        var *x?              = strip_unsafe(written_root(strip_unsafe(e)))
        var fd:  *FieldDecl? = null
        var *ch?             = dyn_cast_if_present<ChainExpr>(x)
        if ch != &null && ch->steps.size() > 0 {
            fd = dyn_cast_if_present<FieldDecl>(
                ch->steps.get(ch->steps.size() - 1)->resolved_decl,
            )
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        if ni != &null {
            fd = dyn_cast_if_present<FieldDecl>(ni->resolved_decl)
        }

        self._bitfield_receiver(fd, at, method)
    }

    /// SC475E at `at`, a use of the field `fd` that needs its address, when
    /// `fd` is a `@fieldwidth` one or a bit-field a header declares.
    priv fn _bitfield_receiver(self,
                               fd:     *FieldDecl?,
                               at:     SourceRange,
                               method: *FunctionDecl? = null) {
        if fd == &null {
            return
        }

        var width = AttrFacts::bitfield_of(fd)
        if width == 0 && !unwrap!(fd)->is_bitfield {
            return
        }

        var nm           = self.sc->ctx->get_spelling(unwrap!(fd)->name)
        var what: string = "a bit-field"
        if width != 0 {
            what = f"a '{LangAttrs::at(LangAttrs::fieldwidth())}' field"
        }

        var b = self.sc->diag->report(
            DiagID::SC475E,
            at.start,
            f"'{nm}' is {what} and has no address",
        )

        b.first(at)
        if method != &null {
            var mn     = self._tu.decl_name(method)
            var writes = OperatorFacts::writes_operand(method)
            var help = if (writes) => (f"copy the field into a variable, use '{mn}' on it, and store it back")
                       else => f"copy the field into a variable, or declare '{mn}' with 'const self'"
            b.note(at.start, help)
        }

        b.note(unwrap!(fd)->name.range.start, f"'{nm}' is declared here")
        b.emit()
    }

    /// SC497E when `n`, an `&x`, would reference a place less aligned than
    /// its type: a field of a `@packed` or `@pack(N)` record keeps the
    /// record's cap whatever its offset (and what lies inside it too), and
    /// a reference states its type's alignment for the backend to rely on.
    /// Reading and assigning the field need no reference.
    priv fn _packed_address(self, n: *UnaryOperatorExpr) {
        if is_null_addr(n->operand) || n->operand == self._raw_operand {
            return
        }

        var pc = PlaceCap{}
        self._place_cap(n->operand, &pc)
        self._packed_reference(&pc, n->operand->type_, n->range, null, n->range)
    }

    /// SC497E when `ty`, the type of the place `pc` was collected over, needs
    /// more alignment than the place has, and a reference to it is made:
    /// `&x` (no `callee`), or `x` as the `self` of `callee`, a method or an
    /// operator, named at `call`. `recv` is the place's expression.
    priv fn _packed_reference(self,
                              pc:     *PlaceCap,
                              ty:     *Type?,
                              recv:   SourceRange,
                              callee: *Decl?,
                              call:   SourceRange) {
        if pc->by == &null {
            return
        }

        var size: u64 = 0
        var need: u64 = 0
        var q         = EnumLayoutQuery(self.sc)
        if !q.size_of(ty, &size, &need) || need <= pc->cap {
            return
        }

        var *fd  = unwrap!(pc->by)
        var attr = LangAttrs::at(LangAttrs::packed())
        if !AttrFacts::is_packed(pc->owner) {
            attr = f"{LangAttrs::at(LangAttrs::pack())}({AttrFacts::pack_of(pc->owner)})"
        }

        var nm  = self._tu.decl_name(fd)
        var cn  = self._tu.decl_name(callee)
        var how = "a reference to it would claim an alignment it does not have"
        if callee != &null {
            how = f"'{cn}' takes it by reference as 'self', which would claim an alignment it does not have"
        }

        var b = self.sc->diag->report(
            DiagID::SC497E,
            recv.start,
            f"'{nm}' is aligned to {pc->cap} in the '{attr}' record '{self._tu.decl_name(pc->owner)}', but '{self._tu.str(ty)}' needs {need}: {how}",
        )

        b.first(recv)
        b.note(fd->name.range.start, f"'{nm}' is declared here")
        if callee != &null {
            b.note(
                call.start,
                f"copy '{nm}' into a local, call '{cn}' on the local and store it back",
            )
        }

        b.emit()
    }

    /// SC497E when the method `m`, step `i` of `ch`, is called on a place
    /// aligned less than its type: `self`, `const self` too, is that place
    /// by reference.
    priv fn _packed_method(self, ch: *ChainExpr, i: usize, m: *FunctionDecl) {
        var *st  = ch->steps.get(i)
        var *bs? = ch->base
        // a `::` step is no receiver's; one an `@implicit op as` converts
        // first (hop_conv, hop_type) is called on a temporary
        if bs == &null
            || st->access_kind == ChainExpr::AccessKind::ColonColon
            || st->hop_conv != &null
            || st->hop_type != &null {
            return
        }

        var pc = PlaceCap{}
        self._chain_cap(ch, i + 1, &pc)
        var rt: *Type? = unwrap!(bs)->type_
        var rr         = unwrap!(bs)->range
        if i > 0 {
            var *rs = ch->steps.get(i - 1)
            rt = rs->resolved_type
            rr = rr | rs->range
        }

        self._packed_reference(&pc, rt, rr, m, st->name_range())
    }

    /// SC497E when the user operator `o` takes `x`, written at `call`, as
    /// `self` by reference: a member operator always, an extension one when
    /// it is not `const self`, which reads a copy (_receiver_operand).
    priv fn _packed_operand(self, o: *Decl?, x: *Expr?, call: SourceRange) {
        var *f? = dyn_cast_if_present<FunctionDecl>(o)
        if x == &null || f == &null || !f->is_method() {
            return
        }

        if decl_extension_of(f) != &null && !f->mutates_receiver() {
            return
        }

        var pc = PlaceCap{}
        self._place_cap(x, &pc)
        self._packed_reference(&pc, unwrap!(x)->type_, unwrap!(x)->range, f, call)
    }

    /// The lowest alignment the place `e` names is capped at, and the field
    /// that caps it, into `pc`. A step through `->` starts over: the pointee
    /// is laid out as its own type. A fixed array's element lies in the array.
    priv fn _place_cap(self, e: *Expr?, pc: *PlaceCap) {
        var *x?  = self._tu.strip_parens(e)
        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch != &null {
            self._chain_cap(ch, ch->steps.size(), pc)
            return
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        if ni != &null {
            self._field_cap(ni->resolved_decl, pc)
            return
        }

        var *sub? = dyn_cast_if_present<SubscriptExpr>(x)
        if sub != &null && sub->resolved_op == &null && !is_null_addr(sub->base) {
            var *bt? = sub->base->type_
            if bt != &null && isa_and_present<FixedArrayType>(canon_unqual(unwrap!(bt)->canonical)) {
                self._place_cap(sub->base, pc)
            }
        }
    }

    /// `_place_cap` of `ch`'s base and its first `n` steps.
    priv fn _chain_cap(self, ch: *ChainExpr, n: usize, pc: *PlaceCap) {
        self._place_cap(ch->base, pc)
        for var i: usize = 0; i < n; ++i {
            var *st = ch->steps.get(i)
            if st->access_kind == ChainExpr::AccessKind::Arrow
                || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                *pc = PlaceCap{}
            }

            self._field_cap(st->resolved_decl, pc)
        }
    }

    /// `pc` lowered by `d` when it is a field of a record with a cap on its
    /// members, `@packed` or `@pack(N)`: the cap, raised by the field's own
    /// `@align`. A static field is an object of its own.
    /// shortcut: the offset is not read, so a field at offset 0 of a record
    /// raised by `@align` is still capped; `unsafe &` takes the pointer.
    priv fn _field_cap(self, d: *Decl?, pc: *PlaceCap) {
        var *fd? = dyn_cast_if_present<FieldDecl>(d)
        if fd == &null {
            return
        }

        if fd->is_static() {
            *pc = PlaceCap{}
            return
        }

        // the attributes sit on the pattern of a generic record's instance
        var *owner? = decl_pattern(decl_type_owner(fd))
        var c       = AttrFacts::member_cap(owner)
        // a bit-field has no address at all (_bitfield_address)
        if c == 0 || AttrFacts::bitfield_of(fd) != 0 {
            return
        }

        var own = AttrFacts::align_of(fd)
        if own > c {
            c = own
        }

        if c < pc->cap {
            pc->cap   = c
            pc->by    = fd
            pc->owner = owner
        }
    }

    /// `x[i]` through a user `op []`: the warning sits on the `[`, which
    /// SubscriptExpr does not keep, so it is the byte after the base.
    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        if self._mode == 2
            && n->resolved_op != &null
            && !is_null_addr(n->base)
            && !n->base->range.is_invalid() {
            var at = SourceRange::from_bounds(n->base->range.end, 1 as u32)
            self._use(n->resolved_op, at)
            self._packed_operand(n->resolved_op, n->base, at)
        }

        return true
    }

    /// `x as T` through a user conversion operator.
    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        if self._mode == 2 && n->resolved_op != &null {
            self._use(n->resolved_op, n->range)
            self._receiver_operand(n->resolved_op, n->operand)
            self._packed_operand(n->resolved_op, n->operand, n->range)
        }

        return true
    }

    fn visit_chain_type(self, n: *ChainType) -> bool {
        if self._mode != 2 {
            return true
        }

        for var i: usize = 0; i < n->segments.size(); ++i {
            var *seg = n->segments.get(i)
            if is_null_addr(seg) {
                continue
            }

            self._use(seg->resolved_decl, seg->range)
        }

        return true
    }
}
