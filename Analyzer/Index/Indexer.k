/// --- The Kairo Project ---------------------- Analyzer/Index/Indexer.k --- ///
///
///   Turns one type-checked file into what an editor asks for.
///
///   Runs inside the compiler, at SemaPhase::Checked (Tooling/SemaObserver.k):
///   names and types are resolved and the tree is still the one the user
///   wrote. One walk produces, for one file:
///
///     tokens   semantic highlighting, already delta-encoded for LSP
///     refs     every name use and declaration -> where it is declared, with
///              the hover text; definition, hover, highlight, references and
///              rename all read this one table
///     symbols  the outline
///     inlays   the types of declarations that did not spell one
///     items    completion items, when the buffer carries a completion marker
///
///   EVERYTHING LEAVES IN LSP COORDINATES (0-based line, UTF-16 column). The
///   server never converts a position on the way out; it only looks rows up.
///
///   RANGES COME FROM NAME TOKENS, never from node ranges: a node's range is
///   not faithful to its text, a name token's is.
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
ffi "c++" import "vector"

import AST::AttrFacts::AttrFacts
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::ImportOverlay::{
    ImportOverlay,
    OverlayVisibility,
}
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_extension_of,
    decl_is_ffi,
    decl_name_tok,
    decl_pattern,
    decl_requires_clause,
}
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    RecordType,
    builtin_for_token,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions
import AST::Node::Patterns::BindingPattern
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements
import AST::Node::Types
import AST::OperatorFacts::OperatorFacts
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Engine::DiagEngine
import DocumentStore::LineMap
import Index::Bases::*
import Index::CompletionItems::*
import Index::Hovers::*
import Index::Inlays::*
import Index::Legend::*
import Index::LiteralHovers::*
import Index::Macros::*
import Index::Refs::*
import Index::Snapshot::*
import Index::Tables::*
import Index::Tokens::*
import Index::Writer::*
import Json::JsonWriter
import Lexer::Immediate::ImmediateTable
import Lexer::Lexer::Lexer
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Protocol::*
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::SemaDump::sema_dump_decl_name
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_keyword,
}
import Token::TokenText::TokenText

/// the walk over one TU.
pub class IndexWalker derives RecursiveASTVisitor<IndexWalker> {
    pub var sc:  *SemaContext?
    pub var sm:  *SourceManager
    pub var fid: u32            = u32::MAX

    pub var toks:   [SemTok]
    pub var refs:   [RefRow]
    pub var syms:   [SymRow]
    pub var inlays: [InlayRow]
    pub var items:  [ItemRow]
    /// fnv1a of an item's label -> its index in `items`: one item per name.
    var     items_seen_: {u64: u32}
    pub var hovers:      [string]
    pub var lits:        [LitRow]
    /// hover text -> its index in `hovers`: a literal's text is built from
    /// what it says, so the same `0` or `"id"` is stored once.
    var     lit_hover_of_: {string: u32}
    pub var links:         [LinkRow]
    pub var bases:         [BaseRow]

    /// A marker was found: `items` is the answer to a completion request.
    pub var completed: bool = false

    /// Files rows point into, the indexed file first.
    pub var files: [FileText]

    /// decl address -> index into `hovers`: a declaration's hover is built
    /// once however many times it is used.
    var hover_of_: {u64: u32}

    /// Hovers that end their code block with a type's layout line, filled
    /// once the TU is lowered (fill_layouts_): the hover's index, where the
    /// line goes, and the type.
    var layout_hover_: [u32]
    var layout_at_:    [usize]
    var layout_decl_:  [*Decl]
    /// Parallel: the type a use named (`Pair<i64>`, `vector<i32>`, an
    /// alias's target) for a hover of that use, else null and the type is
    /// layout_decl_'s own; and how the line names it ("" for the decl's).
    var layout_type_: [*Type?]
    var layout_name_: [string]

    /// The worker's: this file was named by the editor (an open buffer),
    /// not only found under the root.
    pub var named_: bool = false

    /// The worker's: the file's path, for a walk whose rows are kept by
    /// file (IndexObserver::keep).
    pub var path_: string = ""

    /// byte offset of a callee name -> modifiers its call site adds. Filled
    /// by the call and operator visits, merged when tokens are written; the
    /// name itself is classified by the identifier visit, which may run
    /// before or after.
    var extra_mods_: {u32: u32}

    /// Locals and parameters seen so far, in walk order: what an unqualified
    /// completion offers before the file's own names.
    var locals_: [*Decl]
    /// Parallel: the byte offset of each one's name, for the block-scope
    /// test at the marker (CompletionSite::declared_in_scope).
    var locals_at_: [u32]

    /// File-, module- and type-level declarations seen so far. A top-level
    /// `const` is in no DeclContext list a completion can read, so the walk
    /// keeps its own.
    var globals_: [*Decl]

    /// The function whose body the walk is in, for the access check; null
    /// in a declaration outside every function (a field's initialiser).
    var cur_fn_: *Declarations::FunctionDecl? = null
    /// Where the walk stands for the enclosing types: the context of the
    /// function, or of the field (or other declaration) outside one.
    var cur_dc_: *DeclContext? = null

    // --- Tables.k ---------------------------------------------------------

    /// This file's declaration table, a JSON object (Snapshot.k, SK_DECLS).
    pub var table: string = ""

    /// What the file's imports bring in, the files those rows name, and the
    /// files whose extensions the file sees: the block's `scope`, `sfiles`
    /// and `sees`.
    pub var scope_rows:  [ScopeRow]
    pub var scope_files: [string]
    pub var sees:        [string]
    /// The conditional `extend` blocks that exist in this file (GATE_*
    /// rows): their files' paths and their blocks' offsets.
    pub var gate_paths: [string]
    pub var gate_offs:  [i64]
    /// LXB_* rows: which bounded `extend` blocks hold for the type of each
    /// local, parameter and `self` this file declares.
    pub var lxb_rows: [XbRow]

    /// The check's shared ScopeFacts (the observer's), or null: each
    /// declaration is then described by this walk.
    pub var facts: *ScopeFacts? = null

    var scope_fids_: [u32]
    var scope_seen_: {u64: u32}           ///< a name's hash -> its first row
    var t_fids_:     [u32]                ///< the files the table's rows name
    var t_count_:    i64           = 0
    var t_bases_:    [i64]                ///< TB_* rows, flat
    var t_seen_:     {u64: u32}
    var t_ac_:       *AccessCheck? = null ///< while the table is built: reads a row's visibility
    var t_xb_:       [i64]                ///< XB_* rows, flat
    /// The extensions this file sees, for the bound verdicts of the table
    /// and of the refs: set while a walk runs.
    var xb_ml_: *MemberLookup? = null
    /// ext_bounds_fail_'s answers, by (block, instance type).
    var xb_cache_:  {u64: u32}
    var xb_keys_e_: [u64]
    var xb_keys_t_: [u64]
    var xb_fails_:  [bool]

    // --- CompletionItems.k: a completion's access filter ------------------

    /// Set while the members of a receiver, or of the enclosing type, are
    /// listed: a member the use site may not name is not offered.
    var ac_:         *AccessCheck? = null
    var ac_through_: *Type?        = null
    /// The extensions this file sees, for the receiver's.
    var ml_: *MemberLookup? = null
    /// A record listed is of this file's REPLACED tree, reached through a
    /// file that was checked against it (LiveCheck::alone): its private
    /// members look like another file's, so the list is not whole.
    var unsure_: bool = false
    /// What the receiver is while its members are listed: MEMBERS_VALUE
    /// (a value: `x.`, `x->`) leaves out what only a type names.
    var mode_: u32 = MEMBERS_ANY
    /// MEMBERS_NAMED of a type that takes part in inheritance: its methods
    /// are offered after `::` too (`Base::step(self)`), after its statics.
    var named_poly_: bool = false

    var tu_: TypeUtil

    pub fn IndexWalker(self, sc: *SemaContext) {
        self.sc  = sc
        self.tu_ = TypeUtil(sc)
        self.ctx = sc->ctx
        self.sm  = sc->ctx->sm
    }

    // --- driver ----------------------------------------------------------

    /// The visitor's context, for the walker's `extend` files: an extension
    /// of a derived class is not granted the base's `prot` members (only the
    /// class body is), so they read it through here.
    fn ast_(const self) -> *ASTContext {
        return self.ctx
    }

    pub fn run(self, fid: u32) {
        self.fid = fid
        var *tu? = unwrap!(self.sc)->tu
        if tu == &null || tu->program == &null {
            return
        }

        var ml = MemberLookup(unwrap!(self.sc))
        self.xb_ml_ = &ml
        finally {
            self.xb_ml_ = null
        }

        self.file_(fid)
        self.build_table_()
        self.build_scope_()

        for var i: usize = 0; i < tu->imports.size(); ++i {
            self.import_(*tu->imports.get(i))
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); i++ {
            var item = *items->get(i)
            match item.kind {
                case TopLevelKind::Decl {
                    self.dispatch_decl(item.as_decl())
                } case TopLevelKind::Stmt {
                    self.dispatch_stmt(item.as_stmt())
                } case TopLevelKind::Expr {
                    self.dispatch_expr(item.as_expr())
                }
            }
        }
    }

    /// Drops the locals of the declaration the walk has left: all of them
    /// before a type at file level, and before a function all but the type
    /// parameters of the types around it (`keep_type_params`).
    fn leave_locals_(self, keep_type_params: bool) {
        var kept: [*Decl]
        var at:   [u32]
        if keep_type_params {
            for var i: usize = 0; i < self.locals_.size(); ++i {
                var *l = self.locals_[i]
                if isa<Declarations::GenericParamDecl>(l)
                    && (l->semantic_dc != &null)
                    && unwrap!(l->semantic_dc)->is_type_scope() {
                    kept.push(l)
                    at.push(self.locals_at_[i])
                }
            }
        }

        self.locals_    = kept.copy()
        self.locals_at_ = at.copy()
    }

    /// Whether `d` is declared inside a function or a closure (a local
    /// type's member is), not at file, module or type level.
    fn in_function_(self, d: *Decl) -> bool {
        var *dc? = d->semantic_dc
        while dc != &null {
            if (dc->dc_kind == DeclContextKind::Function)
                || (dc->dc_kind == DeclContextKind::Lambda) {
                return true
            }

            dc = dc->dc_parent
        }

        return false
    }

    // --- locations -------------------------------------------------------

    /// The FileText for `fid`, loading it on first use. Index into `files`.
    fn file_(self, fid: u32) -> usize {
        for var i: usize = 0; i < self.files.size(); ++i {
            if self.files[i].fid == fid {
                return i
            }
        }

        var f = FileText()
        f.fid  = fid
        f.path = self.sm->get_filename(fid)
        var size = self.sm->get_file_size(fid)
        if size > 0 {
            // The raw bytes. get_text() decodes UTF-8 and keeps one byte per
            // code point, which both corrupts the text and shifts
            // every offset after the first non-ASCII character.
            var view = self.sm->get_view(self.sm->get_range(fid, 0, size))
            f.text = string::from_bytes_unchecked(
                unsafe ((view.data() as unsafe *const u8) as *const u8),
                view.size(),
            )
        }

        f.lines.build(f.text)
        self.files.push(f)
        return self.files.size() - 1
    }

    /// Byte offset of `loc` when it lies in the indexed file, else u32::MAX.
    /// A token that came out of a macro body, or from an imported template,
    /// lies elsewhere and has no place in this file's tables.
    fn own_off_(self, loc: SourceLocation) -> u32 {
        if !loc.is_valid() {
            return u32::MAX
        }

        var r = self.sm->resolve(loc)
        if (r.fid as u32) != self.fid {
            return u32::MAX
        }

        return r.offset as u32
    }

    // --- classification --------------------------------------------------

    fn kind_of_(self, d: *Decl?) -> u32 {
        if d == &null {
            return tt_none()
        }

        if isa<Declarations::FunctionDecl>(d) {
            var *f = cast<Declarations::FunctionDecl>(d)
            if f->is_method() {
                return tt_method()
            }

            if (d->semantic_dc != &null) && unwrap!(d->semantic_dc)->is_type_scope() {
                return tt_method()
            }

            return tt_function()
        }

        if isa<Declarations::VariableDecl>(d) {
            return tt_variable()
        }

        if isa<Declarations::ParamDecl>(d) {
            if cast<Declarations::ParamDecl>(d)->is_self {
                return tt_self()
            }

            return tt_parameter()
        }

        if isa<Declarations::FieldDecl>(d) {
            return tt_property()
        }

        if isa<Declarations::GenericParamDecl>(d) {
            return tt_type_param()
        }

        if isa<Declarations::ClassDecl>(d) {
            return tt_class()
        }

        if isa<Declarations::StructDecl>(d) {
            return tt_struct()
        }

        if isa<Declarations::UnionDecl>(d) {
            return tt_union()
        }

        if isa<Declarations::InterfaceDecl>(d) {
            return tt_interface()
        }

        if isa<Declarations::EnumDecl>(d) {
            return tt_enum()
        }

        if isa<Declarations::EnumVariantDecl>(d) {
            return tt_enum_member()
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            return tt_type_alias()
        }

        if isa<Declarations::ModuleDecl>(d) {
            return tt_namespace()
        }

        if isa<Declarations::MacroDecl>(d) || isa<Declarations::ProcedureMacroDecl>(d) {
            return tt_macro()
        }

        return tt_none()
    }

    fn mods_of_(self, d: *Decl?) -> u32 {
        var m: u32 = 0
        if d == &null {
            return m
        }

        if isa<Declarations::VariableDecl>(d) {
            var *v = cast<Declarations::VariableDecl>(d)
            if v->storage == Declarations::StorageClass::Eval {
                m = m | tm_readonly() | tm_constant()
            } else if (v->storage == Declarations::StorageClass::Const) || v->const_binding {
                m = m | tm_readonly()
            } else {
                m = m | tm_mutable()
            }

            // One storage kind per variable: threadLocal, then static, then
            // global; an eval value is none of them.
            if v->is_thread {
                m = m | tm_thread_local()
            } else if v->storage == Declarations::StorageClass::Static {
                m = m | tm_static()
            } else if (v->storage != Declarations::StorageClass::Eval) && self.file_scope_(d) {
                m = m | tm_global()
            }
        } else if isa<Declarations::FieldDecl>(d) {
            var *f = cast<Declarations::FieldDecl>(d)
            if f->storage == Declarations::StorageClass::Eval {
                m = m | tm_readonly() | tm_constant()
            } else if f->storage == Declarations::StorageClass::Const {
                m = m | tm_readonly()
            }

            if f->is_thread {
                m = m | tm_thread_local()
            } else if f->storage == Declarations::StorageClass::Static {
                m = m | tm_static()
            }
        } else if isa<Declarations::ParamDecl>(d) {
            if cast<Declarations::ParamDecl>(d)->is_const {
                m = m | tm_readonly()
            }
        } else if isa<Declarations::FunctionDecl>(d) {
            var *f = cast<Declarations::FunctionDecl>(d)
            if f->where_lead != &null {
                m = m | tm_dispatched()
            }

            if (d->semantic_dc != &null) && unwrap!(d->semantic_dc)->is_type_scope() && (!f->is_method()) {
                m = m | tm_static()
            }
        } else if isa<Declarations::ClassDecl>(d) {
            if cast<Declarations::ClassDecl>(d)->is_abstract {
                m = m | tm_abstract()
            }
        }

        if decl_is_ffi(d) {
            m = m | tm_ffi()
        }

        if self.deprecated_(d) {
            m = m | tm_deprecated()
        }

        return m
    }

    /// `d` is declared at file or module level, not in a function or a type.
    fn file_scope_(self, d: *Decl) -> bool {
        var *dc? = d->semantic_dc
        return (dc != &null)
            && ((dc->dc_kind == DeclContextKind::TranslationUnit)
                || (dc->dc_kind == DeclContextKind::Module))
    }

    /// A `const` or `eval` variable or field: the outline and completion
    /// kind Constant (the `constant` modifier alone is eval values).
    fn is_constant_(self, d: *Decl) -> bool {
        var st = Declarations::StorageClass::Var
        if isa<Declarations::VariableDecl>(d) {
            st = cast<Declarations::VariableDecl>(d)->storage
        } else if isa<Declarations::FieldDecl>(d) {
            st = cast<Declarations::FieldDecl>(d)->storage
        }

        return (st == Declarations::StorageClass::Const) || (st == Declarations::StorageClass::Eval)
    }

    /// `d` carries `@deprecated`, read as AttributeCheck::_deprecation
    /// reads it from the decl and its pattern (an instance). Its third link,
    /// NameLookup::representative, is `prot` to the compiler module.
    fn deprecated_(self, d: *Decl) -> bool {
        var nm = LangAttrs::deprecated()
        if AttrFacts::find(d, nm) != &null {
            return true
        }

        var *p? = decl_pattern(d)
        return (p != &null) && (p != d) && (AttrFacts::find(p, nm) != &null)
    }

    /// LSP SymbolKind for the outline.
    fn symbol_kind_(self, d: *Decl) -> u32 {
        var k = self.kind_of_(d)
        if k == tt_function() {
            return SYM_FUNCTION as u32
        }

        if k == tt_method() {
            return SYM_METHOD as u32
        }

        if k == tt_variable() {
            if self.is_constant_(d) {
                return SYM_CONSTANT as u32
            }

            return SYM_VARIABLE as u32
        }

        if k == tt_property() {
            return SYM_FIELD as u32
        }

        if k == tt_class() {
            return SYM_CLASS as u32
        }

        if (k == tt_struct()) || (k == tt_union()) {
            return SYM_STRUCT as u32
        }

        if k == tt_interface() {
            return SYM_INTERFACE as u32
        }

        if k == tt_enum() {
            return SYM_ENUM as u32
        }

        if k == tt_enum_member() {
            return SYM_ENUM_MEMBER as u32
        }

        if k == tt_namespace() {
            return SYM_NAMESPACE as u32
        }

        if k == tt_type_alias() {
            return SYM_CLASS as u32
        }

        if k == tt_type_param() {
            return SYM_TYPE_PARAMETER as u32
        }

        return 0
    }

    /// LSP CompletionItemKind.
    fn item_kind_(self, d: *Decl) -> u32 {
        var k = self.kind_of_(d)
        if k == tt_function() {
            return CIK_FUNCTION as u32
        }

        if k == tt_method() {
            return CIK_METHOD as u32
        }

        if (k == tt_variable()) || (k == tt_parameter()) || (k == tt_self()) {
            if self.is_constant_(d) {
                return CIK_CONSTANT as u32
            }

            return CIK_VARIABLE as u32
        }

        if k == tt_property() {
            return CIK_FIELD as u32
        }

        if k == tt_class() {
            return CIK_CLASS as u32
        }

        if (k == tt_struct()) || (k == tt_union()) {
            return CIK_STRUCT as u32
        }

        if k == tt_interface() {
            return CIK_INTERFACE as u32
        }

        if k == tt_enum() {
            return CIK_ENUM as u32
        }

        if k == tt_enum_member() {
            return CIK_ENUM_MEMBER as u32
        }

        if k == tt_namespace() {
            return CIK_MODULE as u32
        }

        if k == tt_type_param() {
            return CIK_TYPE_PARAMETER as u32
        }

        if k == tt_macro() {
            return CIK_SNIPPET as u32
        }

        return CIK_TEXT as u32
    }

    // --- hover -----------------------------------------------------------

    fn tok_(self, off: u32, len: u32, kind: u32, mods: u32) {
        if (off == u32::MAX) || (len == 0) || (kind == tt_none()) {
            return
        }

        var t = SemTok{}
        t.off  = off
        t.len  = len
        t.kind = kind
        t.mods = mods
        self.toks.push(t)
    }

    /// Is `d` (of token kind `kd`) a type declared in the builtin library?
    fn builtin_type_(self, d: *Decl?, kd: u32) -> bool {
        if !((kd == tt_class())
            || (kd == tt_struct())
            || (kd == tt_enum())
            || (kd == tt_interface())
            || (kd == tt_union())
            || (kd == tt_type_alias())
            || (kd == tt_type())) {
            return false
        }

        if (d == &null)
            || (!d->range.start.is_valid())
            || (self.sc == &null)
            || (is_null_addr(self.sc->g)) {
            return false
        }

        return self.sc->g->is_builtin_fid(
            self.sm->resolve(d->range.start).fid as u32,
        )
    }

    /// Records a use of `d` at `tok`: a token, and an edge to the declaration.
    fn use_(self, tok_in: Token, d: *Decl?, extra: u32) {
        if d == &null {
            return
        }

        var tok = self.ctx->unwrap_token(tok_in)
        var off = self.own_off_(tok.range.start)
        if off == u32::MAX {
            return
        }

        var len = tok.range.size() as u32
        var kd  = self.kind_of_(d)
        var md  = self.mods_of_(d) | extra
        // A type of the builtin library (`string`, `vector`) reads as part
        // of the language, like a primitive: the keyword colour, marked
        // defaultLibrary. Only the token: the reference row below keeps the
        // declaration's real kind (symbols, hierarchies).
        if self.builtin_type_(d, kd) {
            kd = tt_keyword()
            md = md | tm_default_lib()
        }

        self.tok_(off, len, kd, md)

        var r = RefRow{}
        r.off = off
        r.len = len
        self.target_(d, &r)
        self.refs.push(r)
    }

    pub fn visit_decl(self, n: *Decl) -> bool {
        var *d = n
        // A function or a type declared at file, module or type level
        // starts a scope of its own: the locals of the one before it are
        // not in it. (A type parameter of an enclosing type still is.)
        var outer = (d->semantic_dc == &null)
            || (unwrap!(d->semantic_dc)->dc_kind == DeclContextKind::TranslationUnit)
            || (unwrap!(d->semantic_dc)->dc_kind == DeclContextKind::Module)
            || (unwrap!(d->semantic_dc)->dc_kind == DeclContextKind::Extension)
            || unwrap!(d->semantic_dc)->is_type_scope()
        if isa<Declarations::FunctionDecl>(d) {
            self.cur_fn_ = cast<Declarations::FunctionDecl>(d)
            self.cur_dc_ = d->semantic_dc
            if outer {
                self.leave_locals_(true)
            }
        } else if outer
            && (self.context_of_decl_(d) != &null)
            && (!unwrap!(d->semantic_dc)->is_type_scope()) {
            self.cur_fn_ = &null
            self.cur_dc_ = d->semantic_dc
            self.leave_locals_(false)
        } else if outer
            && (d->semantic_dc != &null)
            && (!d->is_implicit)
            && (!self.in_function_(d))
            && (self.own_off_(
                self.ast_()->unwrap_token(decl_name_tok(d)).range.start,
            ) != u32::MAX) {
            // A field (or a file-level `var`) of THIS file after a method:
            // the walk has left that method. (A declaration of another file
            // met in a body, such as a library type's member a desugaring
            // names, is not one, nor one with no context at all, as a
            // local of a nested block is: either dropped the locals
            // mid-function.) Without this a marker in the field's
            // initialiser was judged inside it: its locals offered, its
            // class's members listed and access checked from it.
            self.cur_fn_ = &null
            self.cur_dc_ = d->semantic_dc
            self.leave_locals_(true)
        }

        self.declare_(d)

        // A declaration whose type was inferred shows it as an inlay hint.
        // Sema writes the inferred type back with no source range, which is
        // how an inferred slot is told from a written one.
        if isa<Declarations::VariableDecl>(d) {
            var *v = cast<Declarations::VariableDecl>(d)
            if (v->type_ != &null) && (!unwrap!(v->type_)->range.is_valid()) && (!d->is_implicit) {
                var name = self.ctx->unwrap_token(v->name)
                var off  = self.own_off_(name.range.end)
                var txt  = self.type_str_(v->type_, self.ctx)
                if (off != u32::MAX) && (!txt.is_empty()) {
                    var row = InlayRow{}
                    row.off   = off
                    row.label = ": " + txt
                    self.inlays.push(row)
                }
            }
        }

        self.default_hint_(d)
        self.bases_of_(d)
        return true
    }

    /// `for x in xs`, `for var (k, const v) in m`: each binder declares a
    /// local. The visitor does not dispatch a binder's declaration (it is
    /// in no table and no statement), so it had no row: no hover on it, no
    /// "declaration" among its references, and it was no local to complete.
    pub fn visit_ranged_for_stmt(self, n: *Statements::RangedForStmt) -> bool {
        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if (!b->is_discard) && (b->decl != &null) {
                self.declare_(b->decl)
            }
        }

        return true
    }

    /// `case var n`, `case Some(x)`: the pattern's binder, as above.
    pub fn visit_binding_pattern(self, n: *BindingPattern) -> bool {
        if n->decl != &null {
            self.declare_(n->decl)
        }

        return true
    }

    pub fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        var *e = n
        if self.is_marker_(e) {
            self.complete_scope_(
                self.own_off_(self.ast_()->unwrap_token(e->name).range.start),
            )

            return true
        }

        if e->is_bound() {
            self.use_(e->name, e->resolved_decl, 0)
        } else if e->variant_decl != &null {
            self.use_(e->name, e->variant_decl, 0)
        }

        return true
    }

    pub fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var *c = n
        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st = c->steps.get(i)
            if st->name == &null {
                continue
            }

            if self.is_marker_(st->name) {
                // What is to the left of the cursor: the previous step, or the
                // chain's base when this is the first step.
                // `usize::|`: a primitive named for its associated
                // constants and its extensions' statics. Its name
                // binds to nothing, so neither a type nor a declaration
                // says what is to the left.
                if (i == 0)
                    && (st->access_kind == ChainExpr::AccessKind::ColonColon)
                    && (c->base != &null)
                    && isa_and_present<NamedIdentExpr>(c->base) {
                    var pb = builtin_for_token(
                        cast<NamedIdentExpr>(unwrap!(c->base))->name.kind,
                    )

                    if pb != BuiltinKind::COUNT {
                        self.complete_primitive_(pb)
                        continue
                    }
                }

                var rt: *Type? = null
                var rd: *Decl? = null
                if i > 0 {
                    var *prev = c->steps.get(i - 1)
                    rt = prev->resolved_type
                    rd = prev->resolved_decl
                } else if c->base != &null {
                    rt = unwrap!(c->base)->type_
                    if isa_and_present<NamedIdentExpr>(c->base) {
                        rd = cast<NamedIdentExpr>(unwrap!(c->base))->resolved_decl
                    }
                }

                self.complete_member_(
                    rt,
                    rd,
                    st->access_kind == ChainExpr::AccessKind::ColonColon,
                )

                continue
            }

            if st->resolved_decl != &null {
                self.use_(unwrap!(st->name)->name, st->resolved_decl, 0)
            }
        }

        return true
    }

    /// The type form of `offsetof` is out of the walk once typed (its type
    /// and fields are named through no object); its head and fields are
    /// still uses to index.
    pub fn visit_offset_of_expr(self, n: *Expressions::OffsetOfExpr) -> bool {
        if n->addr == &null {
            self.dispatch_expr(n->operand)
        }

        return true
    }

    pub fn visit_chain_type(self, n: *Types::ChainType) -> bool {
        var *c = n
        for var i: usize = 0; i < c->segments.size(); ++i {
            var *sg = c->segments.get(i)
            if is_null_addr(sg->name) {
                continue
            }

            if self.is_marker_(sg->name) {
                if i > 0 {
                    var *prev = c->segments.get(i - 1)
                    self.complete_member_(
                        prev->resolved_type,
                        prev->resolved_decl,
                        true,
                    )
                } else {
                    self.complete_scope_(
                        self.own_off_(
                            self.ast_()->unwrap_token(sg->name->name).range.start,
                        ),
                    )
                }

                continue
            }

            if sg->resolved_decl != &null {
                var before = self.refs.size()
                self.use_(sg->name->name, sg->resolved_decl, 0)
                // The last segment names the whole type: when that is an
                // instance (`Pair<i64>`, `vector<i32>`) or an alias's
                // target, its hover carries that type's layout.
                if (i + 1 == c->segments.size()) && (self.refs.size() == before + 1) {
                    var typed = self.hover_typed_(
                        sg->resolved_decl,
                        c->canonical,
                    )

                    if typed != u32::MAX {
                        self.refs[before].hover = typed
                    }
                }
            }
        }

        return true
    }

    pub fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        var *c = n
        if is_null_addr(c->callee) {
            return true
        }

        var callee: *Decl? = null
        if isa<NamedIdentExpr>(c->callee) {
            var *id = cast<NamedIdentExpr>(c->callee)
            self.mark_call_(id->name, id->resolved_decl)
            callee = id->resolved_decl
        } else if isa<ChainExpr>(c->callee) {
            var *ch = cast<ChainExpr>(c->callee)
            if ch->steps.size() > 0 {
                var *last = ch->steps.get(ch->steps.size() - 1)
                if last->name != &null {
                    self.mark_call_(unwrap!(last->name)->name, last->resolved_decl)
                }

                callee = last->resolved_decl
            }
        }

        // `Point(1, 2)` names the type; the constructor it picked is on the call.
        if (callee == &null) || (!isa<Declarations::FunctionDecl>(callee)) {
            callee = c->ctor_decl
        }

        self.param_hints_(c, callee)
        self.mark_amps_(c, callee)

        return true
    }

    // --- literals: what each one is and holds (LiteralHovers.k) -----------

    pub fn visit_integer_literal_expr(self, n: *IntegerLiteralExpr) -> bool {
        self.int_literal_(n)
        return true
    }

    pub fn visit_floating_literal_expr(self, n: *FloatingLiteralExpr) -> bool {
        self.float_literal_(n)
        return true
    }

    pub fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        self.string_literal_(n)
        return true
    }

    pub fn visit_character_literal_expr(self, n: *CharacterLiteralExpr) -> bool {
        self.char_literal_(n)
        return true
    }

    pub fn visit_boolean_literal_expr(self, n: *BooleanLiteralExpr) -> bool {
        self.bool_literal_(n)
        return true
    }

    pub fn visit_null_literal_expr(self, n: *NullLiteralExpr) -> bool {
        self.null_literal_(n)
        return true
    }

    pub fn visit_list_literal_expr(self, n: *Expressions::ListLiteralExpr) -> bool {
        var first: *Expr? = null
        if n->elements.size() > 0 {
            first = *n->elements.get(0)
        }

        self.collection_literal_(n, n->elements.size(), "element", first)
        return true
    }

    pub fn visit_tuple_literal_expr(self, n: *Expressions::TupleLiteralExpr) -> bool {
        var first: *Expr? = null
        if n->elements.size() > 0 {
            first = *n->elements.get(0)
        }

        self.collection_literal_(n, n->elements.size(), "element", first)
        return true
    }

    pub fn visit_set_literal_expr(self, n: *Expressions::SetLiteralExpr) -> bool {
        var first: *Expr? = null
        if n->elements.size() > 0 {
            first = *n->elements.get(0)
        }

        self.collection_literal_(n, n->elements.size(), "element", first)
        return true
    }

    pub fn visit_map_literal_expr(self, n: *Expressions::MapLiteralExpr) -> bool {
        self.collection_literal_(n, n->entries.size(), "entry", null)
        return true
    }

    pub fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        self.user_op_(n->op_token, n->resolved_op)
        return true
    }

    pub fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        self.user_op_(n->op_token, n->resolved_op)
        return true
    }

    pub fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        self.user_op_(n->op_token, n->resolved_op)
        return true
    }

    /// `x[i]` through a user `op []` / `op []=`: the brackets read as a call
    /// of the form Sema selected (a split subscript's read or place form
    /// is the one that runs) and the whole `[i]` jumps to it, except where
    /// the index has a symbol of its own; a place form marks the use
    /// `mutates`. SubscriptExpr keeps no bracket token: the `[` is the byte
    /// after the base, where OperatorLowering puts it too, and the `]` is
    /// the last byte of the node.
    pub fn visit_subscript_expr(self, n: *Expressions::SubscriptExpr) -> bool {
        if (n->resolved_op == &null) || (is_null_addr(n->base)) || n->base->range.is_invalid() {
            return true
        }

        var lb = self.own_off_(n->base->range.end)
        var re = self.own_off_(n->range.end)
        if (lb == u32::MAX) || (re == u32::MAX) || (re < (lb + 2)) {
            return true
        }

        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            n->resolved_op,
        )

        self.subscript_use_(
            lb,
            re - 1,
            n->resolved_op,
            (f != &null) && OperatorFacts::is_subscript_set(f),
        )

        return true
    }

    /// `unsafe &x`, `unsafe *p`: the operator the block permits is bold too.
    pub fn visit_unsafe_expr(self, n: *Expressions::UnsafeExpr) -> bool {
        var *e = n->operand
        if (!is_null_addr(e)) && isa<Expressions::UnaryOperatorExpr>(e) {
            self.op_mod_(
                cast<Expressions::UnaryOperatorExpr>(e)->op_token,
                tm_unsafe(),
            )
        }

        return true
    }

    // --- output ----------------------------------------------------------
}
