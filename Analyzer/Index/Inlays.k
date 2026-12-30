/// --- The Kairo Project ----------------------- Analyzer/Index/Inlays.k --- ///
///
///   Parameter-name and default-value inlay hints.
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
    decl_is_ffi,
    decl_name_tok,
    decl_requires_clause,
}
import AST::ExprFacts::object_arg
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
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
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Engine::DiagEngine
import DocumentStore::LineMap
import Index::Bases::*
import Index::CompletionItems::*
import Index::Hovers::*
import Index::Indexer::*
import Index::Legend::*
import Index::Macros::*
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
import Protocol::*
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::SemaDump::sema_dump_decl_name
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_keyword,
}
import Token::TokenText::TokenText

extend IndexWalker {
    /// The start of the literal that begins at byte `off`, prefix included.
    /// A text literal's token (and so the expression's range) starts at its
    /// opening quote; the prefix (`f`, `r`, `b`, two of them) is a token of
    /// its own, touching the quote, that only the bytes show.
    fn with_text_prefix_(self, off: u32) -> u32 {
        if self.files.size() == 0 {
            return off
        }

        var *text = &self.files[0].text
        if ((off as usize) >= text->size())
            || (((text->data()[off as usize]) != ('"' as u8))
                && ((text->data()[off as usize]) != ('\'' as u8))) {
            return off
        }

        // A prefix is a whole word of one or two letters: a longer run
        // touching the quote is not one.
        var at = off as usize
        while (at > 0) && ((off as usize) - at < 3) {
            var c = text->data()[at - 1]
            var is_word = ((c >= ('a' as u8)) && (c <= ('z' as u8)))
                || ((c >= ('A' as u8)) && (c <= ('Z' as u8)))
                || ((c >= ('0' as u8)) && (c <= ('9' as u8)))
                || (c == ('_' as u8))
            if !is_word {
                break
            }

            at -= 1
        }

        var n = (off as usize) - at
        if (n == 0) || (n > 2) {
            return off
        }

        // `b` prefixes a string only: before `'` it is a name.
        var quote_is_char = text->data()[off as usize] == ('\'' as u8)
        for var i: usize = at; i < (off as usize); ++i {
            var c = text->data()[i] | (0x20 as u8)
            if (c != ('f' as u8)) && (c != ('r' as u8)) && (c != ('b' as u8)) {
                return off
            }

            if quote_is_char && (c == ('b' as u8)) {
                return off
            }

            // Two letters are two different prefixes.
            if (n == 2)
                && ((text->data()[at] | (0x20 as u8)) == (text->data()[at + 1] | (0x20 as u8))) {
                return off
            }
        }

        return at as u32
    }

    /// ` = default` after the written type of a variable or field that has no
    /// initializer, where Sema gives its type a default value. Display only:
    /// the hint carries no edit
    fn default_hint_(self, d: *Decl) {
        if d->is_implicit || decl_is_ffi(d) || d->is_poisoned() {
            return
        }

        var t:    *Type? = null
        var name         = Token()
        var noun: string = "variable"
        if isa<Declarations::VariableDecl>(d) {
            var *v = cast<Declarations::VariableDecl>(d)
            if v->init != &null || v->default_init.is_valid() {
                return
            }

            t    = v->type_
            name = v->name
        } else if isa<Declarations::FieldDecl>(d) {
            // A union member and an enum payload's are not built with the record
            var *odc?   = d->semantic_dc
            var *owner? = if (odc != &null) => (odc->owner_decl()) else => &null
            if owner == &null
                || !(isa<Declarations::ClassDecl>(owner)
                    || (isa<Declarations::StructDecl>(owner)
                        && !cast<Declarations::StructDecl>(owner)->is_adt_payload)) {
                return
            }

            var *f = cast<Declarations::FieldDecl>(d)
            if f->init != &null || f->default_init.is_valid() {
                return
            }

            t    = f->type_
            name = f->name
            noun = "field"
        } else {
            return
        }

        // An inferred type has no source range
        if t == &null || !unwrap!(t)->range.is_valid() || unwrap!(t)->canonical == &null {
            return
        }

        // Sema's answer. A record with an unset part (a `bool` field) gets no hint,
        // though `= default` compiles on it: part of its value is not there
        var *c? = unwrap!(t)->canonical
        var s   = Substitution(unwrap!(self.sc))
        if !s.why_param_default_refused(c).is_empty()
            || !s.why_no_default(c).is_empty()
            || !s.collect_unset(c, "")
            || s.unset.paths.size() > 0 {
            return
        }

        var off = self.own_off_(unwrap!(t)->range.end)
        if (off == u32::MAX)
            || (self.own_off_(self.ast_()->unwrap_token(name).range.start) == u32::MAX) {
            return
        }

        var value: string = ""
        if self.tu_.is_integer(c) {
            value = "0"
        } else if self.tu_.is_float(c) {
            value = "0.0"
        } else if self.tu_.is_string(c) {
            value = "\"\""
        } else if (self.tu_.nullable_inner(c) != &null) || self.tu_.is_unsafe_ptr(c) {
            value = "null"
        }

        var row = InlayRow{}
        row.off      = off
        row.label    = "= default"
        row.kind     = 0
        row.pad_left = true
        row.tooltip  = "The " + noun + " starts with the default value of its type"
        if !value.is_empty() {
            row.tooltip = row.tooltip.copy() + ": `" + value + "`"
        }

        row.tooltip = row.tooltip.copy() + "."
        self.inlays.push(row)
    }

    /// `name:` before each argument of a call to `d`, as an editor shows a
    /// parameter hint. Not where it would say nothing: an argument that is
    /// already named, or is a variable called what the parameter is.
    fn param_hints_(self, c: *Expressions::CallExpr, d: *Decl?) {
        if (d == &null) || (!isa<Declarations::FunctionDecl>(d)) {
            return
        }

        var *f = cast<Declarations::FunctionDecl>(d)
        if f->is_operator {
            return
        }

        var *ctx? = NameLookup::ctx_of(d)
        if ctx == &null {
            return
        }

        // A receiver is an argument the caller writes only in `Type::m(obj, ...)`.
        var skip: usize = 0
        if (f->params.size() > 0) && f->params[0]->is_self && (object_arg(c, f) == &null) {
            skip = 1
        }

        for var i: usize = 0; i < c->args.size(); ++i {
            var *arg = c->args[i]
            if (is_null_addr(arg)) || isa<Expressions::NamedArgExpr>(arg) {
                continue
            }

            var pi = i + skip
            if pi >= f->params.size() {
                break
            }

            var *p = f->params[pi]
            if p->is_self || p->unname || p->is_pack || (!p->name.range.start.is_valid()) {
                continue
            }

            var pn = ctx->get_spelling(p->name)
            if pn.is_empty() || pn.starts_with("$") || pn.starts_with("_") {
                continue
            }

            if isa<NamedIdentExpr>(arg)
                && (self.ast_()->get_spelling(cast<NamedIdentExpr>(arg)->name) == pn) {
                continue
            }

            var off = self.own_off_(arg->range.start)
            if off == u32::MAX {
                continue
            }

            off = self.with_text_prefix_(off)

            var row = InlayRow{}
            row.off       = off
            row.label     = pn + ":"
            row.kind      = IHK_PARAMETER as u32
            row.pad_right = true
            self.inlays.push(row)
        }
    }
}
