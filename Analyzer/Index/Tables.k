/// --- The Kairo Project ---------------------- Analyzer/Index/Tables.k --- ///
///
///   Declaration tables and scope rows: what completion is answered from.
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
    decl_is_ctor,
    decl_is_ffi,
    decl_name_tok,
    decl_own_members,
    decl_requires_clause,
    for_each_unwrapped_decl,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations
import AST::Node::Expressions
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Types
import AST::VisibilityFacts::{
    default_visibility_of,
    tu_module_dir,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Engine::DiagEngine
import DocumentStore::{
    LineMap,
    fnv1a,
}
import Index::Bases::*
import Index::CompletionItems::*
import Index::Hovers::*
import Index::Indexer::*
import Index::Legend::*
import Index::Macros::*
import Index::Primitives::primitive_spelling
import Index::Refs::*
import Index::Snapshot::*
import Index::Tokens::*
import Index::Writer::*
import Json::JsonWriter
import Lexer::Immediate::ImmediateTable
import Lexer::Lexer::Lexer
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Preprocessor::FileImportIndex::FileImportIndex
import Protocol::*
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::MemberLookup::{
    MemberLookup,
    extension_visible,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::SemaDump::sema_dump_decl_name
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import TextScan::is_file_private_name
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_keyword,
}
import Token::TokenText::TokenText

/// `v`, a visibility already resolved, as a VIS_* word.
priv fn vis_word(v: VisibilityKind) -> i64 {
    if v == VisibilityKind::Private {
        return VIS_PRIV
    }

    if (v == VisibilityKind::Protected) || (v == VisibilityKind::Internal) {
        return VIS_PROT
    }

    return VIS_PUB
}

extend IndexWalker {
    // The tables are what completion is answered from with no compile
    // (LanguageServer.md section 8): one per file of the graph, the file's
    // own declarations with what each needs to be offered (kind, signature,
    // visibility) and followed (the record its type is). A file's block
    // adds what its imports bring in (`scope`) and whose extensions it sees
    // (`sees`): the two things that depend on WHO asks. Rows name each
    // other by file and byte offset of the declared name, which costs no
    // line map of the other file.

    /// Index of `fid` among the files this table's rows name.
    fn tfile_(self, fid: u32) -> i64 {
        for var i: usize = 0; i < self.t_fids_.size(); ++i {
            if self.t_fids_[i] == fid {
                return i as i64
            }
        }

        self.t_fids_.push(fid)
        return (self.t_fids_.size() - 1) as i64
    }

    /// `d`'s visibility as a VIS_* word, the default applied: as
    /// AccessCheck reads it (its own reading, `visibility_of`).
    fn vis_of_(self, d: *Decl) -> i64 {
        var v = d->visibility
        if self.t_ac_ != null {
            v = self.t_ac_->visibility_of(d)
        } else if v == VisibilityKind::None {
            v = default_visibility_of(d)
        }

        return vis_word(v)
    }

    /// Whether the walk has written `d` already: a method is in its
    /// class's typed list and in its DeclContext.
    fn t_once_(self, d: *Decl) -> bool {
        var key = (d as usize) as u64
        if self.t_seen_.get(key) != null {
            return false
        }

        self.t_seen_[key] = 1
        return true
    }

    /// Where record `td` is declared, as a table key. False for none.
    fn t_key_(self, td: *Decl?, fi: *i64, off: *i64) -> bool {
        if td == &null {
            return false
        }

        var tn = decl_name_tok(td).range
        if !tn.start.is_valid() {
            return false
        }

        var res = self.sm->resolve(tn.start)
        (*fi)  = self.tfile_(res.fid as u32)
        (*off) = res.offset as i64
        return true
    }

    fn t_put_(self,
              w:            *JsonWriter,
              const name:   string,
              kind:         i64,
              parent:       i64,
              off:          i64,
              vis:          i64,
              flags:        i64,
              const detail: string,
              tfi:          i64,
              toff:         i64,
              efi:          i64,
              eoff:         i64,
              const yields: string = "") -> i64 {
        var line: usize = 0
        var ch:   usize = 0
        if off >= 0 {
            line = self.files[0].lines.line_of(off as usize)
            ch = self.files[0].lines.character(
                self.files[0].text,
                off as usize,
                false,
            )
        }

        // the DC_* columns of Snapshot.k, in that order
        w->begin_array()
        w->str(name)
        w->integer(kind)
        w->integer(parent)
        w->integer(off)
        w->uint(line)
        w->uint(ch)
        w->integer(vis)
        w->integer(flags)
        w->str(detail)
        w->integer(tfi)
        w->integer(toff)
        w->integer(efi)
        w->integer(eoff)
        w->str(yields)
        w->end_array()
        self.t_count_ += 1
        return self.t_count_ - 1
    }

    /// The spelling of the primitive an `extend` block's target is
    /// (`i32`), "" for anything else (a record, `[T]`, `T?`, a pointer).
    fn ext_primitive_(self, t_in: *Type?) -> string {
        if t_in == &null {
            return ""
        }

        var *t? = t_in
        if t->canonical != &null {
            t = t->canonical
        }

        t = canon_unqual(t)
        if (t == &null) || (!isa<BuiltinType>(t)) {
            return ""
        }

        return primitive_spelling(cast<BuiltinType>(t)->builtin)
    }

    /// One declaration's row, and under it what it declares. -1: no row.
    fn t_decl_(self, w: *JsonWriter, d: *Decl?, parent: i64, depth: u32) -> i64 {
        if (d == &null) || (depth > 6) || (!self.t_once_(d)) {
            return -1
        }

        if isa<Declarations::ExtensionDecl>(d) {
            var *e        = cast<Declarations::ExtensionDecl>(d)
            var tfi:  i64 = -1
            var toff: i64 = -1
            self.t_key_(self.type_decl_(e->target, 0), &tfi, &toff)
            // A primitive has no record to point at (`extend i32`): the
            // row's detail spells it, which is how `i32::` finds the
            // block's statics.
            // `DC_EOFF` is the block's own place, the key its verdicts
            // name it by (gates, xb, lxb).
            var xflags: i64 = DF_EXT
            if e->gate != &null {
                xflags = xflags | DF_GATED
            }

            if self.ext_bounded_(e) {
                xflags = xflags | DF_BOUNDED
            }

            var xfid: u32 = 0
            var xoff: i64 = -1
            self.ext_key_(e, &xfid, &xoff)
            var row = self.t_put_(
                w,
                "",
                0,
                parent,
                -1,
                VIS_PUB,
                xflags,
                self.ext_primitive_(e->target),
                tfi,
                toff,
                -1,
                xoff,
            )

            for var i: usize = 0; i < e->methods.size(); ++i {
                self.t_decl_(w, e->methods[i], row, depth + 1)
            }

            return row
        }

        if d->is_implicit {
            return -1
        }

        var *ctx? = NameLookup::ctx_of(d)
        if ctx == &null {
            ctx = self.ast_()
        }

        var name = sema_dump_decl_name(ctx, d)
        if name.is_empty() || name.starts_with("op ") || (name == completion_marker()) {
            return -1
        }

        // Another FILE, bound here as the module it is (`pub import io` in
        // a module.k): the row names the file.
        var *mctx? = NameLookup::ctx_of(d)
        var *md?   = dyn_cast<Declarations::ModuleDecl>(d)
        if md != &null
            && (mctx != &null)
            && (mctx->tu != &null)
            && (unwrap!(mctx->tu)->module_self == md) {
            if mctx->fid == self.fid {
                return -1
            }

            return self.t_put_(
                w,
                name,
                CIK_MODULE,
                parent,
                -1,
                VIS_PUB,
                DF_ALIAS | DF_SCOPE,
                "",
                self.tfile_(mctx->fid),
                -1,
                -1,
                -1,
            )
        }

        var tok = decl_name_tok(d).range
        if !tok.start.is_valid() {
            return -1
        }

        var res  = self.sm->resolve(tok.start)
        var kind = self.item_kind_(d) as i64
        if (res.fid as u32) != self.fid {
            // Bound in this file, declared in another (what an import
            // leaves in the file's own context): the row names it there.
            return self.t_put_(
                w,
                name,
                kind,
                parent,
                -1,
                VIS_PUB,
                DF_ALIAS,
                "",
                self.tfile_(res.fid as u32),
                res.offset as i64,
                -1,
                -1,
            )
        }

        var flags: i64 = DF_STATIC
        if isa<Declarations::FunctionDecl>(d) {
            if cast<Declarations::FunctionDecl>(d)->is_method() {
                flags = DF_METHOD
            }

            if decl_is_ctor(cast<Declarations::FunctionDecl>(d)) {
                flags = flags | DF_CTOR
            }

            if is_virtual_fn_(cast<Declarations::FunctionDecl>(d)) {
                flags = flags | DF_VIRTUAL
            }

            if cast<Declarations::FunctionDecl>(d)->body_kind == Declarations::FnBodyKind::None {
                flags = flags | DF_NOBODY
            }
        } else if isa<Declarations::FieldDecl>(d) {
            if !cast<Declarations::FieldDecl>(d)->is_static() {
                flags = 0
            }
        }

        var *dc? = self.context_of_decl_(d)
        if dc != &null {
            flags = flags | DF_SCOPE
        }

        var tfi:  i64 = -1
        var toff: i64 = -1
        self.t_key_(self.type_decl_(self.value_type_(d), 0), &tfi, &toff)
        var efi:  i64 = -1
        var eoff: i64 = -1
        self.t_key_(
            self.type_decl_(self.elem_type_(self.value_type_(d)), 0),
            &efi,
            &eoff,
        )

        var kids:   [*Decl]
        var yields: string  = ""
        if dc != &null {
            decl_own_members(d, &kids)
            // A type's row: what a subscript of a value of it is, the
            // record its `op []` overloads agree on. Their rows are
            // not in the table (no completion offers an operator).
            var seen = false
            for var i: usize = 0; i < kids.size(); ++i {
                if !isa<Declarations::FunctionDecl>(kids[i]) {
                    continue
                }

                var oper = sema_dump_decl_name(ctx, kids[i])
                if oper == "op in" {
                    // What a loop over a value of the type binds; its
                    // containment `op in` yields nothing.
                    var sig = self.signature_(kids[i])
                    if "-> Yield<" in sig {
                        yields = sig
                    }
                }

                if oper != "op []" {
                    continue
                }

                var ofi:  i64 = -1
                var ooff: i64 = -1
                self.t_key_(
                    self.type_decl_(
                        cast<Declarations::FunctionDecl>(kids[i])->return_type,
                        0,
                    ),
                    &ofi,
                    &ooff,
                )

                if !seen {
                    efi  = ofi
                    eoff = ooff
                    seen = true
                } else if (ofi != efi) || (ooff != eoff) {
                    efi  = -1
                    eoff = -1
                }
            }
        }

        var row = self.t_put_(
            w,
            name,
            kind,
            parent,
            res.offset as i64,
            self.vis_of_(d),
            flags,
            self.signature_(d),
            tfi,
            toff,
            efi,
            eoff,
            yields,
        )

        if dc == &null {
            self.t_bounds_(row, self.value_type_(d))
            return row
        }

        for var i: usize = 0; i < kids.size(); ++i {
            self.t_decl_(w, kids[i], row, depth + 1)
        }

        if isa<Declarations::ClassDecl>(d) {
            var *c = cast<Declarations::ClassDecl>(d)
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var bfi:  i64 = -1
                var boff: i64 = -1
                if self.t_key_(
                    self.type_decl_(c->derives_list[i].base, 0),
                    &bfi,
                    &boff,
                ) {
                    self.t_bases_.push(row)
                    self.t_bases_.push(bfi)
                    self.t_bases_.push(boff)
                    self.t_bases_.push(c->derives_list[i].visibility as i64)
                }
            }
        }

        return row
    }

    /// The row of a decl this file re-exports: t_decl_'s DF_ALIAS row, which
    /// holds the name, kind and the declaring file's key (no offset of its
    /// own, no members), and nothing for a decl declared in this file (its
    /// own row is written by the walk of the file's declarations) or an
    /// `extend` block (it has no name to bind).
    fn t_reexport_(self, w: *JsonWriter, d: *Decl?) {
        if (d == &null) || isa<Declarations::ExtensionDecl>(d) {
            return
        }

        var tok = decl_name_tok(d).range
        if tok.start.is_valid() && ((self.sm->resolve(tok.start).fid as u32) == self.fid) {
            return
        }

        self.t_decl_(w, d, -1, 0)
    }

    /// `macro name!(a, b = d, ...rest)`: its row, the invocation as its detail.
    fn t_macro_(self, w: *JsonWriter, d: *Decl?) {
        if (d == &null) || (!isa<Declarations::MacroDecl>(d)) || (!self.t_once_(d)) {
            return
        }

        var *m   = cast<Declarations::MacroDecl>(d)
        var off  = self.own_off_(m->name.range.start)
        var name = self.ast_()->get_spelling(m->name)
        if name.ends_with("!") {
            name = name[0..name.size() - 1].copy()
        }

        if (off == u32::MAX) || name.is_empty() {
            return
        }

        var use = name.copy() + "!"
        if m->accepts_params {
            use += "("
            for var i: usize = 0; i < m->params_spec.size(); ++i {
                if i > 0 {
                    use += ", "
                }

                var *p = m->params_spec.get(i)
                if p->variadic != 0 {
                    use += "..."
                }

                use += self.ast_()->get_spelling(p->name)
            }

            use += ")"
        }

        // unmarked: the file's default, what MacroTable::find checks
        var v = d->visibility
        if v == VisibilityKind::None {
            v = default_visibility_of(d, unwrap!(self.sc)->tu)
        }

        var vis = vis_word(v)

        self.t_put_(
            w,
            name,
            CIK_SNIPPET,
            -1,
            off as i64,
            vis,
            DF_MACRO | DF_STATIC,
            use,
            -1,
            -1,
            -1,
            -1,
        )
    }

    /// An SK_MIMP row: the file a macro import names, the one macro it
    /// brings, "" for all of them, whether it is re-exported to every
    /// importer (`re`) and whether only to the files of this file's module
    /// (`module_only`, a `prot import`).
    fn t_mimp_(self,
               w:           *JsonWriter,
               const file:  string,
               const name:  string,
               re:          bool,
               module_only: bool) {
        var nm = name.copy()
        if nm.ends_with("!") {
            nm = nm[0..nm.size() - 1].copy()
        }

        w->begin_array()
        w->str(file)
        w->str(nm)
        w->boolean(re)
        w->boolean(module_only)
        w->end_array()
    }

    /// Builds `table`: this file's declarations (Snapshot.k, DC_* / TB_*).
    fn build_table_(self) {
        var *tu? = unwrap!(self.sc)->tu
        var ac   = AccessCheck(unwrap!(self.sc))
        self.t_ac_ = &ac
        finally {
            self.t_ac_ = null
        }

        var w = JsonWriter()
        w.begin_object()
        w.field(SK_PATH, self.files[0].path)
        w.field(SK_MOD, tu_module_dir(tu))
        w.field_bool(
            SK_BUILTIN,
            (!is_null_addr(unwrap!(self.sc)->g)) && unwrap!(self.sc)->g->is_builtin_fid(self.fid),
        )

        w.key(SK_DECLS)
        w.begin_array()
        // Macros first: one that is also among the items is then a macro row.
        for var i: usize = 0; i < unwrap!(tu)->macros.size(); ++i {
            self.t_macro_(&w, *unwrap!(tu)->macros.get(i))
        }

        var all: [*Decl]
        self.tu_decls_(unwrap!(tu), &all)
        for var i: usize = 0; i < all.size(); ++i {
            self.t_decl_(&w, all[i], -1, 0)
        }

        // What the file re-exports to any file (a `pub import`), as rows bound
        // here and declared elsewhere: `file::` names them like its own.
        var ml               = MemberLookup(unwrap!(self.sc))
        var dc: *DeclContext = unwrap!(tu)
        var re: [*Decl]
        ml.reexport_decls(dc, null, &re)
        for var i: usize = 0; i < re.size(); ++i {
            self.t_reexport_(&w, re[i])
        }

        w.end_array()
        w.key(SK_TBASES)
        w.begin_array()
        var b: usize = 0
        while (b + 3) < self.t_bases_.size() {
            w.begin_array()
            w.integer(self.t_bases_[b])
            w.integer(self.t_bases_[b + 1])
            w.integer(self.t_bases_[b + 2])
            w.integer(self.t_bases_[b + 3])
            w.end_array()
            b += 4
        }

        w.end_array()
        w.key(SK_XB)
        w.begin_array()
        var x: usize = 0
        while (x + 3) < self.t_xb_.size() {
            w.begin_array()
            w.integer(self.t_xb_[x])
            w.integer(self.t_xb_[x + 1])
            w.integer(self.t_xb_[x + 2])
            w.integer(self.t_xb_[x + 3])
            w.end_array()
            x += 4
        }

        w.end_array()
        // the macros each import brings into this file and which of them
        // it re-exports, as the compiler decides both
        // (FileImportIndex::imports_macros / reexports_macros /
        // reexports_macros_to_module), so
        // completion offers only what the compiler expands
        w.key(SK_MIMP)
        w.begin_array()
        for var i: usize = 0; i < unwrap!(tu)->import_edges.size(); ++i {
            var *ed = unwrap!(tu)->import_edges.get(i)
            if (is_null_addr(ed)) || (ed->decl == &null) || (ed->target_fid == u32::MAX) {
                continue
            }

            var *id  = unwrap!(ed->decl)
            var file = self.sm->get_filename(ed->target_fid)
            if FileImportIndex::imports_macros(id, -1) {
                var nm = ""
                if !id->is_wildcard && (id->path_segments.size() > 0) {
                    nm = self.ast_()->get_spelling(
                        id->path_segments[id->path_segments.size() - 1],
                    )
                }

                self.t_mimp_(
                    &w,
                    file,
                    nm,
                    FileImportIndex::reexports_macros(id, -1),
                    FileImportIndex::reexports_macros_to_module(id, -1),
                )
            }

            for var k: usize = 0; id->has_items && (k < id->items.size()); ++k {
                if !FileImportIndex::imports_macros(id, k as i64) {
                    continue
                }

                var it = id->items[k]
                var nm = ""
                if !it.is_wildcard && (it.sub_path.size() > 0) {
                    nm = self.ast_()->get_spelling(
                        it.sub_path[it.sub_path.size() - 1],
                    )
                }

                self.t_mimp_(
                    &w,
                    file,
                    nm,
                    FileImportIndex::reexports_macros(id, k as i64),
                    FileImportIndex::reexports_macros_to_module(id, k as i64),
                )
            }
        }

        w.end_array()
        w.key(SK_FILES)
        w.begin_array()
        for var i: usize = 0; i < self.t_fids_.size(); ++i {
            w.str(self.sm->get_filename(self.t_fids_[i]))
        }

        w.end_array()
        w.end_object()
        self.table = w.out.copy()
    }

    /// A walk for the table alone: a file outside the indexed root (the
    /// library) has no rows of its own to ask about, but its types are the
    /// receivers and its names the candidates.
    pub fn run_table(self, fid: u32) {
        self.fid = fid
        var *tu? = unwrap!(self.sc)->tu
        if (tu == &null) || tu->is_foreign {
            return
        }

        var ml = MemberLookup(unwrap!(self.sc))
        self.xb_ml_ = &ml
        finally {
            self.xb_ml_ = null
        }

        self.file_(fid)
        self.build_table_()
    }

    /// Where `extend` block `e` is, as a DF_EXT row's file and `DC_EOFF`
    /// name it. False when it has no place.
    fn ext_key_(self, e: *Declarations::ExtensionDecl?, fid: *u32, off: *i64) -> bool {
        if (e == &null) || (!e->range.start.is_valid()) {
            return false
        }

        var res = self.sm->resolve(e->range.start)
        (*fid) = res.fid as u32
        (*off) = res.offset as i64
        return true
    }

    /// The `xb` rows of table row `row`, whose value has type `vt`.
    fn t_bounds_(self, row: i64, vt: *Type?) {
        var exts:  [*Declarations::ExtensionDecl]
        var holds: [bool]
        self.bounded_verdicts_(
            self.xb_ml_,
            self.inst_type_(vt, 0),
            &exts,
            &holds,
        )

        for var i: usize = 0; i < exts.size(); ++i {
            var efid: u32 = 0
            var eoff: i64 = -1
            if self.ext_key_(exts[i], &efid, &eoff) {
                self.t_xb_.push(row)
                self.t_xb_.push(self.tfile_(efid))
                self.t_xb_.push(eoff)
                self.t_xb_.push(if (holds[i]) => (1 as i64) else => (0 as i64))
            }
        }
    }

    /// The `lxb` rows of the local, parameter or `self` `d` this file
    /// declares at byte `off`.
    fn local_bounds_(self, d: *Decl, off: u32) {
        var exts:  [*Declarations::ExtensionDecl]
        var holds: [bool]
        self.bounded_verdicts_(
            self.xb_ml_,
            self.inst_type_(self.value_type_(d), 0),
            &exts,
            &holds,
        )

        for var i: usize = 0; i < exts.size(); ++i {
            var efid: u32 = 0
            var eoff: i64 = -1
            if !self.ext_key_(exts[i], &efid, &eoff) {
                continue
            }

            var x = XbRow{}
            x.line = self.files[0].lines.line_of(off as usize)
            x.ch = self.files[0].lines.character(
                self.files[0].text,
                off as usize,
                false,
            )

            x.path  = self.sm->get_filename(efid)
            x.off   = eoff
            x.holds = holds[i]
            self.lxb_rows.push(x)
        }
    }

    /// The conditional `extend` blocks of `dc` (file `fid`), with its
    /// modules', that exist in this file (MemberLookup's
    /// extension_visible: the file rule and the block's gate).
    fn gates_of_(self, dc: *DeclContext?, fid: u32, depth: u32) {
        if (dc == &null) || (depth > 8) {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            for_each_unwrapped_decl(
                d,
                fn (x: *Decl) { self.gate_decl_(x, fid, depth) },
            )
        }
    }

    fn gate_decl_(self, d: *Decl, fid: u32, depth: u32) {
        if isa<Declarations::ModuleDecl>(d) {
            self.gates_of_(cast<Declarations::ModuleDecl>(d), fid, depth + 1)

            return
        }

        if !isa<Declarations::ExtensionDecl>(d) {
            return
        }

        var *e = cast<Declarations::ExtensionDecl>(d)
        if (e->gate == &null) || (!extension_visible(unwrap!(self.sc), e, fid)) {
            return
        }

        var efid: u32 = 0
        var eoff: i64 = -1
        if self.ext_key_(e, &efid, &eoff) {
            self.gate_paths.push(self.sm->get_filename(efid))
            self.gate_offs.push(eoff)
        }
    }

    /// What a scope row says of `d` (Snapshot.k, ScopeFact): the same for
    /// every file that imports it.
    fn scope_fact_(self, d: *Decl) -> ScopeFact {
        var f = ScopeFact{}
        if d->is_implicit {
            return f
        }

        var *ctx? = NameLookup::ctx_of(d)
        if ctx != &null {
            f.home = ctx->fid
        } else {
            ctx = self.ast_()
        }

        f.name = sema_dump_decl_name(ctx, d)
        if f.name.is_empty() || f.name.starts_with("op ") || (f.name == completion_marker()) {
            return f
        }

        f.ok   = true
        f.kind = self.item_kind_(d)
        // A file IS a module: the name stands for the file.
        var *mctx? = NameLookup::ctx_of(d)
        if isa<Declarations::ModuleDecl>(d)
            && (mctx != &null)
            && (mctx->tu != &null)
            && (unsafe (unwrap!(mctx->tu)->module_self as *Decl?) == d) {
            f.fid = mctx->fid
            f.off = -1
            return f
        }

        var tok = decl_name_tok(d).range
        if tok.start.is_valid() {
            var res = self.sm->resolve(tok.start)
            f.fid = res.fid as u32
            f.off = res.offset as i64
        }

        // No table has a C or C++ declaration: its row says what it is.
        if decl_is_ffi(d)
            || (!tok.start.is_valid())
            || ((mctx != &null) && (mctx->tu != &null) && unwrap!(mctx->tu)->is_foreign) {
            f.detail = self.signature_(d)
        }

        return f
    }

    /// One name the overlay brings in, as a scope row. The filters are
    /// item_'s: the same names are offered whichever way the list is made.
    fn scope_row_(self, d: *Decl?, sort: u32) {
        if d == &null {
            return
        }

        var f   = ScopeFact{}
        var key = (d as usize) as u64
        var loc = decl_name_tok(d).range.start.id
        var tag = (d->kind as u8) as u32
        if (self.facts == null) || (!self.facts->get(key, loc, tag, &f)) {
            f     = self.scope_fact_(d)
            f.loc = loc
            f.tag = tag
            if self.facts != null {
                self.facts->put(key, f)
            }
        }

        if !f.ok {
            return
        }

        if is_file_private_name(f.name) && (f.home != self.fid) {
            return
        }

        // One row per name, the first: by the name's hash, then the name.
        var h   = fnv1a(f.name)
        var hit = self.scope_seen_.get(h)
        if hit != null {
            if self.scope_rows[(*hit) as usize].name == f.name {
                return
            }

            for var i: usize = 0; i < self.scope_rows.size(); ++i {
                if self.scope_rows[i].name == f.name {
                    return
                }
            }
        }

        var r = ScopeRow{}
        r.name   = f.name.copy()
        r.kind   = f.kind
        r.sort   = sort
        r.off    = f.off
        r.detail = f.detail.copy()
        if f.fid != u32::MAX {
            r.file = self.sfile_(f.fid)
        }

        if hit == null {
            self.scope_seen_[h] = self.scope_rows.size() as u32
        }

        self.scope_rows.push(r)
    }

    /// Builds `scope_rows` and `sees`: what depends on the file that asks.
    fn build_scope_(self) {
        var *tu? = unwrap!(self.sc)->tu
        if unwrap!(tu)->import_overlay != &null {
            self.overlay_rows_(unwrap!(unwrap!(tu)->import_overlay), false)
        }

        if is_null_addr(unwrap!(self.sc)->g) {
            return
        }

        // Every Kairo file it sees, whether or not the file has an
        // `extend` block today (the tables say which do): the list is then
        // the same for a first check and for a re-check in place. In the
        // order of the paths' hashes, which no load order changes.
        var paths: [string]
        var keys:  [u64]
        var fids            = unwrap!(self.sc)->g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            var f = fids[i]
            if (f == self.fid) || unwrap!(self.sc)->g->is_builtin_fid(f) {
                continue // every file sees its own and the builtin library's
            }

            var *ctx? = unwrap!(self.sc)->g->get_context(f)
            if (ctx == &null) || (ctx->tu == &null) || unwrap!(ctx->tu)->is_foreign {
                continue
            }

            if unwrap!(self.sc)->sees_extension_file(f) {
                var path = self.sm->get_filename(f)
                keys.push(
                    (fnv1a(path) << 16) | ((paths.size() as u64) & 0xFFFF),
                )

                paths.push(path.copy())
            }
        }

        sort_u64(&keys)
        for var i: usize = 0; i < keys.size(); ++i {
            self.sees.push(paths[(keys[i] & 0xFFFF) as usize].copy())
        }

        // The conditional blocks that exist here, in the order of the
        // files above (all_fids), each file's in declaration order.
        for var i: usize = 0; i < fids.size(); ++i {
            var *ctx? = unwrap!(self.sc)->g->get_context(fids[i])
            if (ctx == &null)
                || (ctx->tu == &null)
                || unwrap!(ctx->tu)->is_foreign
                || unwrap!(ctx->tu)->no_extensions {
                continue
            }

            self.gates_of_(unwrap!(ctx->tu), fids[i], 0)
        }
    }

    /// Index of `fid` among the files the scope rows name.
    fn sfile_(self, fid: u32) -> i64 {
        for var i: usize = 0; i < self.scope_fids_.size(); ++i {
            if self.scope_fids_[i] == fid {
                return i as i64
            }
        }

        self.scope_fids_.push(fid)
        self.scope_files.push(self.sm->get_filename(fid))
        return (self.scope_fids_.size() - 1) as i64
    }

    /// Writes the block's scope members (Snapshot.k, SCOPE_*).
    fn write_scope_(self, w: *JsonWriter) {
        w->key(SK_SCOPE)
        w->begin_array()
        for var i: usize = 0; i < self.scope_rows.size(); ++i {
            var *r = &self.scope_rows[i]
            w->begin_array()
            w->str(r->name)
            w->uint(r->kind as usize)
            w->uint(r->sort as usize)
            w->integer(r->file)
            w->integer(r->off)
            if !r->detail.is_empty() {
                w->str(r->detail)
            }

            w->end_array()
        }

        w->end_array()
        w->key(SK_SFILES)
        w->begin_array()
        for var i: usize = 0; i < self.scope_files.size(); ++i {
            w->str(self.scope_files[i])
        }

        w->end_array()
        w->key(SK_SEES)
        w->begin_array()
        for var i: usize = 0; i < self.sees.size(); ++i {
            w->str(self.sees[i])
        }

        w->end_array()
        w->key(SK_GATES)
        w->begin_array()
        for var i: usize = 0; i < self.gate_paths.size(); ++i {
            w->begin_array()
            w->str(self.gate_paths[i])
            w->integer(self.gate_offs[i])
            w->end_array()
        }

        w->end_array()
        w->key(SK_LXB)
        w->begin_array()
        for var i: usize = 0; i < self.lxb_rows.size(); ++i {
            var *x = &self.lxb_rows[i]
            w->begin_array()
            w->uint(x->line)
            w->uint(x->ch)
            w->str(x->path)
            w->integer(x->off)
            w->integer(if (x->holds) => (1 as i64) else => (0 as i64))
            w->end_array()
        }

        w->end_array()
    }
}
