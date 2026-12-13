/// --- The Kairo Project ----------------------- Analyzer/Index/Legend.k --- ///
///
///   The semantic-token legend: token types and modifiers, their positions and the names the server advertises.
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
import Index::Inlays::*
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
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::SemaDump::sema_dump_decl_name
import Sema::Type::TypeUtil::TypeUtil
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_keyword,
}
import Token::TokenText::TokenText

// --- the legend -------------------------------------------------------------
//
// Index = position in the `tokenTypes` / `tokenModifiers` arrays the server
// advertises at initialize (Server.k writes them from token_type_names() and
// token_modifier_names(), so the two cannot drift apart).
pub fn tt_namespace()  -> u32 {
    return 0
}

pub fn tt_type()       -> u32 {
    return 1
}

pub fn tt_class()      -> u32 {
    return 2
}

pub fn tt_enum()       -> u32 {
    return 3
}

pub fn tt_interface()  -> u32 {
    return 4
}

pub fn tt_struct()     -> u32 {
    return 5
}

pub fn tt_type_param() -> u32 {
    return 6
}

pub fn tt_parameter()  -> u32 {
    return 7
}

pub fn tt_variable()   -> u32 {
    return 8
}

pub fn tt_property()   -> u32 {
    return 9
}

pub fn tt_enum_member() -> u32 {
    return 10
}

pub fn tt_function()   -> u32 {
    return 11
}

pub fn tt_method()     -> u32 {
    return 12
}

pub fn tt_macro()      -> u32 {
    return 13
}

pub fn tt_keyword()    -> u32 {
    return 14
}

pub fn tt_comment()    -> u32 {
    return 15
}

pub fn tt_string()     -> u32 {
    return 16
}

pub fn tt_number()     -> u32 {
    return 17
}

pub fn tt_operator()   -> u32 {
    return 18
}

pub fn tt_self()       -> u32 {
    return 19
}

pub fn tt_builtin()    -> u32 {
    return 20
}

pub fn tt_type_alias() -> u32 {
    return 21
}

pub fn tt_union()      -> u32 {
    return 22
}

pub fn tt_none()       -> u32 {
    return 255
}

pub fn token_type_names() -> string {
    return "[\"namespace\",\"type\",\"class\",\"enum\",\"interface\",\"struct\",\"typeParameter\",\"parameter\"," + "\"variable\",\"property\",\"enumMember\",\"function\",\"method\",\"macro\",\"keyword\",\"comment\"," + "\"string\",\"number\",\"operator\",\"selfKeyword\",\"builtinType\",\"typeAlias\",\"union\"]"
}

pub fn tm_declaration() -> u32 {
    return 1 << 0
}

pub fn tm_definition()  -> u32 {
    return 1 << 1
}

pub fn tm_readonly()    -> u32 {
    return 1 << 2
}

pub fn tm_static()      -> u32 {
    return 1 << 3
}

pub fn tm_deprecated()  -> u32 {
    return 1 << 4
}

pub fn tm_abstract()    -> u32 {
    return 1 << 5
}

pub fn tm_async()       -> u32 {
    return 1 << 6
}

pub fn tm_modification() -> u32 {
    return 1 << 7
}

pub fn tm_documentation() -> u32 {
    return 1 << 8
}

pub fn tm_default_lib() -> u32 {
    return 1 << 9
}

/// The callee was picked from an overload set, or is a user `op`.
pub fn tm_overloaded()  -> u32 {
    return 1 << 10
}

/// The callee dispatches at run time through `where` guards.
pub fn tm_dispatched()  -> u32 {
    return 1 << 11
}

pub fn tm_unsafe()      -> u32 {
    return 1 << 12
}

/// Declared in C or C++ and reached through `ffi`.
pub fn tm_ffi()         -> u32 {
    return 1 << 13
}

pub fn tm_constant()    -> u32 {
    return 1 << 14
}

pub fn tm_constructor() -> u32 {
    return 1 << 15
}

/// The callee is declared in an `extend` block, not in the type itself.
pub fn tm_extension()   -> u32 {
    return 1 << 16
}

/// The `&` of `f(&x)` when the call may mutate `x`: an `@inout` marker, or
/// the address of a mutable place passed to a `*T` parameter (style table).
pub fn tm_mutates()     -> u32 {
    return 1 << 17
}

/// A `var` binding and its uses, against `const` / immutable ones.
pub fn tm_mutable()     -> u32 {
    return 1 << 18
}

/// A call to a function declared `panic`. Sent only when the client asked
/// (initializationOptions.highlightPanics); the server masks it otherwise.
pub fn tm_panics()      -> u32 {
    return 1 << 19
}

/// The `&` of `f(&x)` bound to an `@inout` parameter (a C++ `T&` too).
pub fn tm_inout()       -> u32 {
    return 1 << 20
}

/// The `&` of `f(&x)` bound to a pointer parameter (`*T`, `unsafe *T`,
/// `*const T`, and those behind `?`); `unsafe` and `readonly` beside it
/// name the pointer's kind.
pub fn tm_pointer()     -> u32 {
    return 1 << 21
}

/// A variable at file or module scope that is not static, thread or eval.
pub fn tm_global()      -> u32 {
    return 1 << 22
}

/// A `thread` variable or field (sent instead of `static`).
pub fn tm_thread_local() -> u32 {
    return 1 << 23
}

pub fn token_modifier_names() -> string {
    return "[\"declaration\",\"definition\",\"readonly\",\"static\",\"deprecated\",\"abstract\",\"async\"," + "\"modification\",\"documentation\",\"defaultLibrary\",\"overloaded\",\"dispatched\",\"unsafe\"," + "\"ffi\",\"constant\",\"constructor\",\"extension\",\"mutates\",\"mutable\",\"panics\"," + "\"inout\",\"pointer\",\"global\",\"threadLocal\"]"
}
