/// --- The Kairo Project --------------------- AST/Printer/UnsafeUses.k --- ///
///
/// The list --print-unsafe prints: every place a program writes `unsafe` or
/// reaches a foreign function, one line each.
///
///   \detail
///     Four steps, all on the driver thread:
///
///       collect   after the parse, before Sema folds `eval if`: every
///                 branch is still in the tree, taken or not.
///       settle    after a TU's checks, before its lowerings rewrite it:
///                 which overload an ungrouped prefix selected, and which
///                 calls reach a foreign function.
///       scan      at the end of the run, over each listed file's tokens: an
///                 `unsafe` that no use covers is unchecked. The tree cannot
///                 show them all (a macro never expanded, a branch dropped as
///                 text), so the list is complete because of this step.
///       print     over every TU.
///
///     A node is read by settle and never after it: a tree can be released
///     once its TU is done. A TU whose Sema never ran keeps what syntax said.
///
///     A place is where the text is written. A macro body's `unsafe` is
///     listed once, in the body, however often the macro expands; two
///     expansions that disagree keep the first of prefix, unchecked, select.
///
///   Layer: AST. Imports AST, Config, Lexer, Location and Token.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ASTSupport::FrozenList
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_builtin_id,
    decl_has_ffi_linkage,
    decl_is_cxx_instance,
    decl_is_imported,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    callee_name,
}
import AST::Mixin::TypeQual::TypeQualFlags
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ImportDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::Statements::{
    Binding,
    BindingShorthand,
    UnsafeBlockStmt,
}
import AST::Node::Types::{
    FunctionPointerType,
    NullableType,
    PackExpansionType,
    PointerType,
}
import AST::VisibilityFacts::is_library_tu
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Config::Frontend::PrintUnsafe
import Config::ResourceLayout::ResourceLayout
import Lexer::Immediate::string_hole_tokens
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenKind::TokenKind
import Token::TokenText::unwrap_expansion
import std::io

/// The first three are in the order two expansions of one spelling merge in
enum UseKind derives u8 {
    Prefix,
    Unchecked,
    Select,
    Block,
    Expr,
    Address,
    PointerType,
    Fn,
    Ffi,
}

fn kind_word(k: UseKind) -> string {
    match k {
        case UseKind::Prefix {
            return "prefix"
        } case UseKind::Unchecked {
            return "unchecked"
        } case UseKind::Select {
            return "select"
        } case UseKind::Block {
            return "block"
        } case UseKind::Expr {
            return "expr"
        } case UseKind::Address {
            return "address"
        } case UseKind::PointerType {
            return "pointer-type"
        } case UseKind::Fn {
            return "fn"
        } case UseKind::Ffi {
            return "ffi"
        }
    }
}

/// A use syntax cannot settle. `prefix` is the `unsafe` whose operand is
/// `operand`; null for a call that may reach a foreign function
struct Pending {
    var at:      SourceRange
    var prefix:  *UnsafeExpr?
    var operand: *Expr
}

struct Use {
    var at:   SourceRange
    var kind: UseKind
}

/// `at` is the raw source location: `@line` can report two places as one
struct Row {
    var at:     u32
    var path:   string
    var line:   usize
    var column: usize
    var kind:   UseKind
    var text:   string
}

/// One TU's part of the list
class FileUses {
    var fid:     u32       = 0
    var uses:    [Use]
    var pending: [Pending]
    var unread:  [Unread]
}

/// An untaken import. `fid` is the file it names, u32::MAX when it resolved
/// to none; `library`: that file is the bundled library's
struct Unread {
    var at:      SourceRange
    var fid:     u32
    var library: bool
}

/// The bodiless declaration of an `ffi` prefix or block, or what an ffi
/// import brings in: a function, a method or a constructor. A clang builtin
/// is neither, and a function defined here under `ffi "c"` is Kairo code
fn is_foreign_callee(d: *Decl?) -> bool {
    var *f? = dyn_cast_if_present<FunctionDecl>(d)
    if f == &null || decl_builtin_id(f) != 0 {
        return false
    }

    return decl_is_imported(f)
        || decl_is_cxx_instance(f)
        || (decl_has_ffi_linkage(f) && !f->has_definition())
}

fn callee_of(c: *CallExpr) -> *Decl? {
    var opts: FlagSet<CalleeOpt, u8>
    opts.set(CalleeOpt::CtorDecl)
    opts.set(CalleeOpt::FunctorOp)
    opts.set(CalleeOpt::CandidateCell)
    opts.set(CalleeOpt::StepName)
    return callee_decl(c, opts)
}

/// Lists one TU's uses as the parser left them
class UnsafeWalk derives RecursiveASTVisitor<UnsafeWalk> {
    priv var _tu:  *TranslationUnit
    priv var _out: *FileUses

    fn UnsafeWalk(self, tu: *TranslationUnit, out: *FileUses) {
        self._tu  = tu
        self._out = out
    }

    /// Where the `unsafe` of the node at `node` is spelled; `shown` is what
    /// the node says (TranslationUnit::unsafe_at)
    priv fn _spelled(self, node: usize, shown: SourceRange) -> SourceRange {
        const *at? = self._tu->unsafe_at.get(node as u64)
        return if (at != &null) => (*at) else => shown
    }

    priv fn _add(self, kind: UseKind, node: usize, shown: SourceRange) {
        self._out->uses.push(Use { at: self._spelled(node, shown), kind: kind })
    }

    fn visit_unsafe_block_stmt(self, n: *UnsafeBlockStmt) -> bool {
        self._add(UseKind::Block, unsafe (n as usize), n->range)
        return true
    }

    fn visit_unsafe_expr(self, n: *UnsafeExpr) -> bool {
        var node = unsafe (n as usize)
        if n->grouped {
            self._add(UseKind::Expr, node, n->range)
            return true
        }

        var *e0 = n->operand
        if isa<CallExpr>(e0) || isa<SubscriptExpr>(e0) {
            self._out->pending.push(
                Pending { at: self._spelled(node, n->range), prefix: n, operand: e0 },
            )

            return true
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e0)
        var addr = u != &null && u->is_prefix() && u->op_token.kind == TokenKind::OpAmp
        self._add(
            if (addr) => (UseKind::Address) else => UseKind::Prefix,
            node,
            n->range,
        )

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        self._out->pending.push(
            Pending { at: self._callee_range(n), prefix: null, operand: n },
        )

        return true
    }

    /// The name a call is written with, as spelled: `f` in `a::f(x)`. A call
    /// whose callee ends in no name (`make()(2)`, `s.op+(t)`) is at its `(`
    priv fn _callee_range(self, n: *CallExpr) -> SourceRange {
        var *id? = callee_name(n->callee)
        if id == &null {
            return self._spelled(unsafe (n as usize), n->range)
        }

        return unwrap_expansion(id->name, self._tu->ctx->tcm).def_range
    }

    fn visit_pointer_type(self, n: *PointerType) -> bool {
        if n->is_unsafe_ptr {
            self._add(
                UseKind::PointerType,
                unsafe (n as usize),
                n->qual_range(TypeQualFlags::IsUnsafe),
            )
        }

        return true
    }

    fn visit_function_pointer_type(self, n: *FunctionPointerType) -> bool {
        if n->is_raw {
            self._add(
                UseKind::PointerType,
                unsafe (n as usize),
                n->qual_range(TypeQualFlags::IsUnsafe),
            )
        }

        return true
    }

    /// `unsafe *T?` and `unsafe *T...` keep the `unsafe` on the outer node
    priv fn _add_outer(self, n: *Type, inner: *Type) {
        var at = n->qual_range(TypeQualFlags::IsUnsafe)
        if at.is_valid() && (isa<PointerType>(inner) || isa<FunctionPointerType>(inner)) {
            self._add(UseKind::PointerType, unsafe (n as usize), at)
        }
    }

    fn visit_nullable_type(self, n: *NullableType) -> bool {
        self._add_outer(n, n->inner)
        return true
    }

    fn visit_pack_expansion_type(self, n: *PackExpansionType) -> bool {
        self._add_outer(n, n->pattern)
        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if n->pointer_unsafe {
            self._add(
                UseKind::PointerType,
                unsafe (n as usize),
                n->pointer_range,
            )
        }

        return true
    }

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if n->is_unsafe() && n->unsafe_at.is_valid() {
            self._add(UseKind::Fn, unsafe (n as usize), n->unsafe_at)
        }

        return true
    }

    fn traverse_binding_types(self, list: *FrozenList<Binding>) {
        for var i: usize = 0; i < list->size(); ++i {
            var *b = list->get(i)
            if is_null_addr(b) {
                continue
            }

            if b->shorthand.has(BindingShorthand::Unsafe) && b->decl != &null {
                self._add(
                    UseKind::PointerType,
                    unsafe (unwrap!(b->decl) as usize),
                    b->range,
                )
            }

            if b->type_ != &null {
                self.dispatch_type(b->type_)
            }
        }
    }
}

pub class UnsafeUses {
    priv var _files: [FileUses]
    priv var _index: {u32: usize} ///< fid -> its place in _files

    /// Lists `tu`, once however many inputs reach it
    pub fn collect(self, tu: *TranslationUnit) {
        var fid = tu->ctx->fid
        if fid in self._index {
            return
        }

        self._index[fid] = self._files.size()

        var f = FileUses()
        f.fid = fid
        for *r in tu->dropped_ffi {
            f.uses.push(Use { at: *r, kind: UseKind::Ffi })
        }

        for *r in tu->dropped_imports {
            f.unread.push(Unread { at: *r, fid: u32::MAX, library: false })
        }

        for var i: usize = 0; i < tu->imports.size(); ++i {
            var *d?  = *tu->imports.get(i)
            var *id? = dyn_cast_if_present<ImportDecl>(d)
            if id == &null || id->is_prelude {
                continue
            }

            if id->has_ffi_linkage() {
                f.uses.push(Use { at: id->range, kind: UseKind::Ffi })
            } else if id->untaken {
                var found = id->file_seg_count > 0
                f.unread.push(
                    Unread {
                        at:      id->range,
                        fid:     if (found) => (id->resolved_fid) else => u32::MAX,
                        library: found
                            && ResourceLayout::is_library_file(
                                tu->ctx->ci,
                                tu->ctx->sm->get_filename(id->resolved_fid),
                            ),
                    },
                )
            }
        }

        UnsafeWalk(tu, &f).run(tu)
        self._files.push(std::move(f))
    }

    /// Settles what `tu`'s checks decided
    pub fn settle(self, tu: *TranslationUnit) {
        const *at? = self._index.get(tu->ctx->fid)
        if at == &null {
            return
        }

        var *f = &self._files[*at]
        for *p in f->pending {
            if p->prefix != &null {
                f->uses.push(
                    Use { at: p->at, kind: UnsafeUses::_prefix_kind(p) },
                )

                continue
            }

            var *c? = dyn_cast<CallExpr>(p->operand)
            if c != &null && is_foreign_callee(callee_of(c)) {
                f->uses.push(Use { at: p->at, kind: UseKind::Ffi })
            }
        }

        f->pending.clear()
    }

    /// What an ungrouped prefix on a call or a subscript is once Sema has
    /// typed it: a select when the overload is an unsafe one. A node nothing
    /// typed (a dropped branch, a body no check reached, an error) and a
    /// dependent one with several candidates stay unchecked
    priv static fn _prefix_kind(p: *Pending) -> UseKind {
        var *e0 = p->operand
        if unwrap!(p->prefix)->operand != e0 {
            return UseKind::Prefix
        }

        var deferred = e0->expr_flags.has(
            Expr::ExprFlags::IsInstantiationDependent,
        )

        if e0->poisoned || (e0->type_ == &null && !deferred) {
            return UseKind::Unchecked
        }

        var d:  *Decl? = null
        var *c?        = dyn_cast<CallExpr>(e0)
        if c != &null {
            d = callee_of(c)
        } else {
            d = unwrap!(dyn_cast<SubscriptExpr>(e0))->resolved_op
        }

        var *fd? = dyn_cast_if_present<FunctionDecl>(d)
        if fd != &null {
            return if (fd->is_unsafe()) => (UseKind::Select) else => UseKind::Prefix
        }

        return if (deferred) => (UseKind::Unchecked) else => UseKind::Prefix
    }

    /// Adds each `unsafe` token of `f` that is at no place in `covered`
    priv static fn _scan(tcm: *TokenCacheManager, f: *FileUses, covered: *{u32}) {
        var stream = tcm->open_scan_stream(f->fid)
        if stream.lexer == &null {
            return
        }

        finally {
            tcm->close_scan_stream(&stream)
        }

        var *lexer         = unwrap!(stream.lexer)
        var toks:  [Token]
        var tok:   Token
        while lexer->next(&tok) && tok.kind != TokenKind::TkEof {
            toks.clear()
            toks.push(tok)
            if tok.kind == TokenKind::LitString {
                string_hole_tokens(lexer->get_imm_tbl(), tok, &toks)
            }

            for *t in toks {
                if t->kind == TokenKind::KwUnsafe && !(t->range.start.raw() in *covered) {
                    f->uses.push(Use { at: t->range, kind: UseKind::Unchecked })
                }
            }
        }
    }

    /// Prints the list and its last line. `which` is Own or All
    pub fn print(self,
                 sm:    *SourceManager,
                 gs:    *GlobalDisambigTable,
                 tcm:   *TokenCacheManager,
                 which: PrintUnsafe) {
        var rows:   [Row]
        var unread: {u32}
        // Of every file, before any is scanned: an expansion in one file
        // covers what the macro's file spells
        var covered: {u32}
        for *f in self._files {
            // Never settled: Sema did not get to this file
            for *p in f->pending {
                if p->prefix != &null {
                    f->uses.push(Use { at: p->at, kind: UseKind::Unchecked })
                }
            }

            for *u in f->uses {
                covered.insert(u->at.start.raw())
            }
        }

        for *f in self._files {
            if UnsafeUses::_shown(gs, f->fid, which) {
                UnsafeUses::_scan(tcm, f, &covered)
            }

            for *u in f->uses {
                var fid = sm->resolve(u->at.start).fid as u32
                if !UnsafeUses::_shown(gs, fid, which) {
                    continue
                }

                var lc = sm->reported(u->at.start)
                rows.push(
                    Row {
                        at:     u->at.start.raw(),
                        path:   lc.path.copy(),
                        line:   lc.line,
                        column: lc.column,
                        kind:   u->kind,
                        text:   sm->get_line_text(fid, lc.actual as u32).trim().copy(),
                    },
                )
            }

            if !UnsafeUses::_shown(gs, f->fid, which) {
                continue
            }

            for *i in f->unread {
                if !(i->fid in self._index) && (which == PrintUnsafe::All || !i->library) {
                    unread.insert(i->at.start.raw())
                }
            }
        }

        rows.sort_by(
            fn (a: *const Row, b: *const Row) -> Ordering {
                if a->path != b->path {
                    return a->path <=> b->path
                }

                if a->line != b->line {
                    return a->line <=> b->line
                }

                if a->column != b->column {
                    return a->column <=> b->column
                }

                if a->at != b->at {
                    return a->at <=> b->at
                }

                return (a->kind as u8) <=> (b->kind as u8)
            },
        )

        var n:         usize = 0
        var unchecked: usize = 0
        for var i: usize = 0; i < rows.size(); ++i {
            var *r = &rows[i]
            if i > 0 && rows[i - 1].at == r->at {
                continue
            }

            n += 1
            if r->kind == UseKind::Unchecked {
                unchecked += 1
            }

            io::println(
                f"{r->path}:{r->line}:{r->column}: {kind_word(r->kind)}: {r->text}",
            )
        }

        io::println(
            f"{n} unsafe uses, {unchecked} unchecked, {unread.size()} imports not read on this target",
        )
    }

    /// Whether the text of file `fid` is listed: `own` leaves out the
    /// bundled library, except a file of it that is an input
    priv static fn _shown(gs: *GlobalDisambigTable, fid: u32, which: PrintUnsafe) -> bool {
        if which == PrintUnsafe::All {
            return true
        }

        var *ctx? = gs->get_context(fid)
        var *tu?  = if (ctx != &null) => (ctx->tu) else => &null
        return tu == &null || tu->root_input || !is_library_tu(tu)
    }
}
