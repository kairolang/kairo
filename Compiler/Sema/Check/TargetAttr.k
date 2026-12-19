/// --- The Kairo Project -------------------- Sema/Check/TargetAttr.k --- ///
///
/// The function target attribute `@target("avx2,fma")`:
/// its string, where it may stand, and every use of a function built with
/// it.
///
///   \detail
///     `FS(f)` is the file's level `B` plus what `f`'s `@target` adds and
///     what that implies (Sema/Type/TargetFeatures.k). For a call from `c`
///     to `d`, `need = FS(d) - FS(c)`: running `d` on a CPU without those
///     features is an illegal instruction, so
///
///       a written call with `need` not empty stands in an unsafe context,
///       where the programmer states the CPU was checked;
///       an imported function the backend must inline (the vendor
///       intrinsics) is never called with `need` not empty: no `unsafe`
///       can make the inlined body valid; nor is an `@always_inline` one
///       (SC401E, always_inline_target_call);
///       an implicit call (operator syntax, a constructor, a global's
///       initializer) has no place to write `unsafe`;
///       a function value erases the features, so taking one whose
///       features exceed `B` stands in an unsafe context.
///
///     Lane vectors by value: a direct call passes one only between sides
///     whose keys for it are equal. The by-value
///     occurrences are LaneLevelCheck's (lane_occurrences), which also
///     refuses a function value type with one beyond `B`.
///
///     On wasm32 a module is validated whole when it loads, so every
///     feature a `@target` adds must already be in `B`.
///
///   Phase: CHECK (after ExprTyper: callees, operators and `is_generator`).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/DenseSet.h"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_clang,
    decl_generic_params,
    decl_is_imported,
    decl_is_instance,
    decl_origin_fid,
    fn_body_in_dependents,
    fn_body_is_template,
    is_global_storage,
    tu_of,
}
import AST::ExprFacts::strip_parens
import AST::LangItems::{
    HandlerKind,
    LangAttrs,
}
import AST::Mixin::Annotation::{
    AnnotationEntry,
    AnnotationKind,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    LaneVectorType,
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
    ExtensionDecl,
    FieldDecl,
    FnBodyKind,
    FnModifier,
    FunctionDecl,
    InterfaceDecl,
    ParamDecl,
    StorageClass,
    StructDecl,
    TransferKind,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    ExpressionStmt,
    UnsafeBlockStmt,
}
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::decl_in_library
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::Subtarget::{
    TargetFamily,
    expand_target_text,
    find_target_level,
    parse_target_text,
    subtarget_feature_names,
    target_arch_name,
    target_family,
    target_level_names,
    target_levels,
}
import Location::SourceManager::FileID
import Location::SourceRange::SourceRange
import Sema::Check::AlwaysInline::always_inline_target_call
import Sema::Check::CallConv::entered_by_runtime_kind
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::Check::LaneLevel::{
    LaneOcc,
    lane_by_value,
    lane_key_diff,
    lane_occurrences,
}
import Sema::Check::ScriptRules::ScriptRules
import Sema::SemaContext::SemaContext
import Sema::Type::LaneRules::{
    LaneArch,
    held_lanes,
    held_parts,
    lane_arch,
    lane_elem_of,
    lane_key_features,
    lane_layout_features,
}
import Sema::Type::TargetFeatures::{
    file_line_adds,
    file_line_text,
    fn_set,
    has_target,
    imported_target,
    level_set,
    level_set_with_words,
    line_level_set,
    quoted_list,
    set_minus,
    target_adds,
    target_words,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class TargetCheck derives RecursiveASTVisitor<TargetCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The functions the walk is inside, innermost last; null for a
    /// closure, which is its own function built at `B`.
    priv var _fns: [*FunctionDecl?]
    /// Unsafe blocks and `unsafe` operands the walk is inside.
    priv var _unsafe: u32 = 0
    /// The field whose initializer the walk is inside, null elsewhere.
    priv var _init_of: *FieldDecl?
    /// Callee expressions (and a callee chain's last name) of the calls
    /// seen: a name there is called, not taken as a value.
    priv var _callees: llvm::DenseSet<u64>
    /// `FS` of the functions asked so far, by function (null: `B`).
    priv var _fs_of:  [*FunctionDecl?]
    priv var _fs_val: [[string]]
    /// Functions whose `@target` was refused: no use of one is checked.
    priv var _bad: [*FunctionDecl]
    /// The file has a `@set_file_target` line.
    priv var _has_line: bool = false
    /// `B` of other files by their line string (_level_of_file).
    priv var _file_txt: [string]
    priv var _file_set: [[string]]
    /// _line_in_closure's answer once asked: 0 unknown, 1 no, 2 yes.
    priv var _closure_line: u8 = 0

    fn TargetCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        var line = unwrap!(tu)->file_target.copy()
        if !unwrap!(tu)->file_target_at.is_invalid() {
            self._has_line = true
            var at = unwrap!(tu)->file_target_at
            if self._check_text(line, at, f"'@set_file_target(\"{line}\")'") {
                self.sc->ctx->target_fns = true
            }
        }

        self.run(tu)
    }

    /// The target-line placement error: what a file with a `@set_file_target` line cannot declare,
    /// since every function of the file is built with the line's features
    /// and `what` is entered with no call that could check the CPU.
    priv fn _not_in_line_file(self, at: SourceRange, const what: string) {
        var *tu = unwrap!(self.sc->tu)
        var b = self.sc->diag->report(
            DiagID::SC431E,
            at.start,
            f"{what} cannot be declared in a file with '@set_file_target'",
        )

        b.first(at)
        b.note(
            tu->file_target_at.start,
            f"every function of this file is built with '{tu->file_target}'",
        )

        b.note(at.start, "it is entered with no call that could check the CPU")
        b.emit()
    }

    /// Declared by the file being checked, not imported into it. A local
    /// has no context to ask (no scope table indexes it), and is always
    /// the checked file's own.
    priv fn _declared_here(self, d: *Decl) -> bool {
        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v != &null && unwrap!(v)->storage != StorageClass::Eval && !is_global_storage(v) {
            return true
        }

        var *tu? = tu_of(d->semantic_dc)
        if tu == &null {
            tu = tu_of(d->lexical_dc)
        }

        return tu != &null && tu == self.sc->tu
    }

    fn visit_variable_decl(self, v: *VariableDecl) -> bool {
        if !v->is_poisoned()
            && !self._fns.is_empty()
            && v->storage != StorageClass::Static
            && v->type_ != &null {
            self._lifecycle_use(unwrap!(v->type_)->canonical, v->range)
        }

        if !v->is_poisoned()
            && !v->is_eval()
            && (self._fns.is_empty() || v->storage == StorageClass::Static)
            && v->type_ != &null
            && (!self._fns.is_empty() || self._declared_here(v)) {
            var who = if (v->storage == StorageClass::Static) => ("the code that destroys a static")
                      else => "the code that destroys a global"
            // built at the file's level, whatever function declares the static
            self._fns.push(null)
            self._lifecycle_use(unwrap!(v->type_)->canonical, v->range, who, true)
            self._fns.pop()
        }

        if !v->is_poisoned() && (!self._fns.is_empty() || self._declared_here(v)) {
            self._lv8_type(v->type_, v->range)
        }

        // A local's context may not lead back to its file; the walk inside
        // a function is this file's code either way.
        var here = !self._fns.is_empty() || self._declared_here(v)
        if !self._has_line || v->is_poisoned() || v->is_eval() || !here {
            return true
        }

        // A global, or a `static` local: storage that outlives every call.
        var is_static = v->storage == StorageClass::Static
        if !self._fns.is_empty() && !is_static {
            return true
        }

        var what = if (is_static) => ("a static") else => "a global"
        if ScriptRules(self.sc).defers(v) {
            self._not_in_line_file(
                v->range,
                what + " with a run-time initializer",
            )

            return true
        }

        if v->type_ != &null && self._destroys(unwrap!(v->type_)->canonical) {
            self._not_in_line_file(v->range, what + " with a destructor")
        }

        return true
    }

    /// A parameter taken by value is copied or moved in and destroyed.
    fn visit_param_decl(self, p: *ParamDecl) -> bool {
        if !p->is_poisoned() && !p->is_self && p->mode != ParamMode::Inout && p->type_ != &null {
            self._lifecycle_use(unwrap!(p->type_)->canonical, p->range)
        }

        if !p->is_poisoned() && !self._fns.is_empty() && self._caller() != &null && self._declared_here(unwrap!(self._caller())) {
            self._lv8_type(p->type_, p->range)
        }

        return true
    }

    /// The implicit-call feature error for a value of type `t` the code here holds at `at`: it is
    /// destroyed, and copied or moved in, by the record's written
    /// `op finally` and `@copy` / `@move` constructors, which are functions
    /// of the record's file and carry its line's features. `who` names the
    /// code that runs them when it is not the function here (a holding
    /// record's, a global's); `dtor_only` for a value only destroyed here.
    /// What `t` holds by value goes with it, the elements of a list, a set
    /// and a map too; the first type with such code is reported.
    /// shortcut: another container's elements behind a pointer it owns are
    /// not seen, ask its instance's destructor when that is checked.
    priv fn _lifecycle_use(self,
                           t:         *Type?,
                           at:        SourceRange,
                           const who: string = "",
                           dtor_only: bool   = false) {
        var seen: [*Type]
        self._lifecycle_held(t, at, who, dtor_only, &seen)
    }

    /// _lifecycle_use's walk; `seen` are the records asked. True once one
    /// is reported.
    priv fn _lifecycle_held(self,
                            t:         *Type?,
                            at:        SourceRange,
                            const who: string,
                            dtor_only: bool,
                            seen:      *[*Type]) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || unwrap!(c)->is_dependent() {
            return false
        }

        var parts: [*Type]
        var *rd?           = self._tu.record_decl(c)
        if rd != &null {
            if decl_is_imported(rd) {
                return false
            }

            for *s in *seen {
                if *s == c {
                    return false
                }
            }

            seen->push(unwrap!(c))
            var name = self._tu.decl_name(rd)
            // an instance's methods are its pattern's
            var *bd? = self.sc->record_body(c)
            if isa_and_present<ClassDecl>(bd) {
                if self._lifecycle_in(&cast<ClassDecl>(unwrap!(bd))->methods, name, at, who, dtor_only) {
                    return true
                }
            } else if isa_and_present<StructDecl>(bd) {
                if self._lifecycle_in(&cast<StructDecl>(unwrap!(bd))->methods, name, at, who, dtor_only) {
                    return true
                }
            }

            // a field written in a file without a line has its own error
            if !decl_is_instance(rd) && file_line_text(rd).is_empty() {
                return false
            }

            if self._tu.is_vector_like(c) || self._tu.is_set_like(c) || self._tu.is_map_like(c) {
                var args = self._tu.record_args(c)
                for var i: usize = 0; i < args.size(); ++i {
                    parts.push(args[i])
                }
            }
        }

        // every record a file can name is in its import closure
        if !self._line_in_closure() {
            return false
        }

        held_parts(self.sc, c, &parts)
        for *p in parts {
            if self._lifecycle_held((*p)->canonical, at, who, dtor_only, seen) {
                return true
            }
        }

        return false
    }

    /// The destructor first, which runs for every such value, then a
    /// written transfer constructor. True when one is reported.
    priv fn _lifecycle_in(self,
                          methods:    *FrozenList<*FunctionDecl>,
                          const name: string,
                          at:         SourceRange,
                          const who:  string,
                          dtor_only:  bool) -> bool {
        var passes: u32 = if (dtor_only) => (1) else => 2
        for var pass: u32 = 0; pass < passes; ++pass {
            for var i: usize = 0; i < methods->size(); ++i {
                var *m = (*methods)[i]
                if is_null_addr(m) || m->body_kind == FnBodyKind::Delete {
                    continue
                }

                var dtor = m->is_operator
                    && m->op_token.size() > 0
                    && m->op_token[0].kind == TokenKind::KwFinally
                if ((pass == 0) != dtor) || ((!dtor) && m->transfer == TransferKind::NotTransfer) {
                    continue
                }

                if self._need(m).is_empty() {
                    continue
                }

                var what = f"the destructor of '{name}'"
                if m->transfer == TransferKind::Copy {
                    what = f"the '@copy' constructor of '{name}'"
                } else if m->transfer == TransferKind::Move {
                    what = f"the '@move' constructor of '{name}'"
                }

                self._implicit(m, at, what, who)
                return true
            }
        }

        return false
    }

    /// A class's `static`: the same as a global. Any other field is
    /// destroyed, copied and moved by its record's lifecycle code, built
    /// at this file's level.
    fn visit_field_decl(self, f: *FieldDecl) -> bool {
        if !f->is_poisoned() && self._declared_here(f) {
            self._lv8_type(f->type_, f->range)
        }

        if !f->is_poisoned() && f->type_ != &null && self._declared_here(f) {
            var *t? = unwrap!(f->type_)->canonical
            if f->storage == StorageClass::Static {
                self._lifecycle_use(
                    t,
                    f->range,
                    "the code that destroys a static",
                    true,
                )
            } else {
                var holder = "its record"
                var *dc?   = f->semantic_dc
                if dc != &null && unwrap!(dc)->owner_decl() != &null {
                    holder = "'" + self._tu.decl_name(unwrap!(dc)->owner_decl()) + "'"
                }

                self._lifecycle_use(t, f->range, holder)
            }
        }

        if !self._has_line
            || f->is_poisoned()
            || f->storage != StorageClass::Static
            || f->type_ == &null
            || !self._declared_here(f) {
            return true
        }

        var *t? = unwrap!(f->type_)->canonical
        if f->init != &null && !unwrap!(f->init)->is_poisoned() && !ScriptRules(self.sc).constant(f->init, t) {
            self._not_in_line_file(
                f->range,
                "a static with a run-time initializer",
            )

            return true
        }

        if self._destroys(t) {
            self._not_in_line_file(f->range, "a static with a destructor")
        }

        return true
    }

    /// Destroying a value of `t` runs code: its destructor is not trivial,
    /// written or not (a held string or array counts).
    priv fn _destroys(self, t: *Type?) -> bool {
        if t == &null || unwrap!(t)->is_dependent() {
            return false
        }

        return lifecycle_of(self.sc)->facts_of_type(t).trivial_dtor == LifecycleTri::No
    }

    /// # scopes

    fn traverse_function_decl(self, f: *FunctionDecl) -> *FunctionDecl {
        var outer = self._unsafe
        self._unsafe = 0
        self._fns.push(f)
        var *r = RecursiveASTVisitor<TargetCheck>::traverse_function_decl(
            self,
            f,
        )

        self._fns.pop()
        self._unsafe = outer
        return r
    }

    fn traverse_field_decl(self, n: *FieldDecl) -> *FieldDecl {
        var outer = self._init_of
        self._init_of = n
        var *r = RecursiveASTVisitor<TargetCheck>::traverse_field_decl(self, n)
        self._init_of = outer
        return r
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        self._fns.push(null)
        var *r = RecursiveASTVisitor<TargetCheck>::traverse_closure_expr(
            self,
            n,
        )

        self._fns.pop()
        return r
    }

    fn traverse_unsafe_expr(self, n: *UnsafeExpr) -> *UnsafeExpr {
        self._unsafe += 1
        var *r = RecursiveASTVisitor<TargetCheck>::traverse_unsafe_expr(self, n)
        self._unsafe -= 1
        return r
    }

    fn traverse_unsafe_block_stmt(self, n: *UnsafeBlockStmt) -> *UnsafeBlockStmt {
        self._unsafe += 1
        var *r = RecursiveASTVisitor<TargetCheck>::traverse_unsafe_block_stmt(
            self,
            n,
        )

        self._unsafe -= 1
        return r
    }

    /// The function code at this point of the walk belongs to: null for a
    /// closure body and for code outside every function.
    priv fn _caller(self) -> *FunctionDecl? {
        if self._fns.is_empty() {
            return null
        }

        return self._fns[self._fns.size() - 1]
    }

    /// Code outside every function: a global's, a static's or a field's
    /// initializer.
    priv fn _at_file_scope(self) -> bool {
        return self._fns.is_empty()
    }

    /// What code outside every function is called in a message: a global's
    /// initializer, or a field's or a static field's when the walk is inside
    /// one.
    priv fn _file_scope_who(self) -> string {
        var *f? = self._init_of
        if f == &null {
            return "a global's initializer"
        }

        return if (unwrap!(f)->storage == StorageClass::Static) => ("a static's initializer")
               else => "a field's initializer"
    }

    /// Inside an unsafe block or operand, or an unsafe function's body.
    priv fn _in_unsafe(self) -> bool {
        if self._unsafe > 0 {
            return true
        }

        var *c? = self._caller()
        return c != &null && unwrap!(c)->is_unsafe()
    }

    /// `FS(f)`, `B` for null; asked of the backend once per function.
    priv fn _fs(self, f: *FunctionDecl?) -> [string] {
        for var i: usize = 0; i < self._fs_of.size(); ++i {
            if self._fs_of[i] == f {
                return self._fs_val[i].copy()
            }
        }

        var v = fn_set(self.sc, f)
        self._fs_of.push(f)
        self._fs_val.push(v.copy())
        return v
    }

    /// What `f`'s own target adds, empty for a function refused here.
    priv fn _adds(self, f: *FunctionDecl?) -> [string] {
        var none: [string]
        if f == &null {
            return none
        }

        for *b in self._bad {
            if *b == unwrap!(f) {
                return none
            }
        }

        var a = target_adds(self.sc, f)
        if !a.is_empty() && !decl_is_imported(f) {
            self.sc->ctx->target_fns = true
        }

        return a
    }

    /// `f` as a message names it; `the closure` for null.
    priv fn _name(self, f: *FunctionDecl?) -> string {
        if f == &null {
            return "the closure"
        }

        return "'" + self._tu.decl_name(f) + "'"
    }

    /// The written `@target` of `f` for a note: `'@target("avx2")'`.
    priv fn _written(self, f: *FunctionDecl?) -> string {
        var t    = AttrFacts::target_text(f)
        var line = file_line_text(f)
        if t.is_empty() && !line.is_empty() {
            return "the features of its file's '@set_file_target(\"" + line + "\")'"
        }

        if t.is_empty() {
            var forced = false
            t = quoted_list(imported_target(f, &forced))
            return "a target attribute naming " + t
        }

        return "'@target(\"" + t + "\")'"
    }

    /// # the attribute

    fn visit_function_decl(self, f: *FunctionDecl) -> bool {
        if is_null_addr(f) || f->is_poisoned() {
            return true
        }

        if self._declared_here(f) {
            self._lv8_type(f->return_type, f->range)
        }

        // An `eval fn` runs in the compiler and is unaffected by the line.
        if self._has_line && self._declared_here(f) && !f->is_eval() {
            var kind = self._refused_kind(f)
            if !kind.is_empty() {
                self._not_in_line_file(f->range, kind.copy())
                self._bad.push(f)
            }
        }

        if !f->has_attribute() {
            return true
        }

        var first: *AnnotationEntry? = null
        for var i: usize = 0; i < f->annotations.size(); ++i {
            var *e = f->annotations.get(i)
            if is_null_addr(e)
                || e->kind != AnnotationKind::Attribute
                || self.sc->imm_table()->get_ident(e->name) != LangAttrs::target() {
                continue
            }

            if first != &null {
                var b = self.sc->diag->report(
                    DiagID::SC144E,
                    e->range.start,
                    "'@target' takes one string of feature names",
                )

                b.first(e->range)
                b.note(unwrap!(first)->range.start, "the function's '@target' is here")
                b.remove(e->range, "remove this '@target'")
                b.emit()
                continue
            }

            first = e
            if !self._check_string(f, e) || !self._check_place(f, e) {
                self._bad.push(f)
            } else {
                self.sc->ctx->target_fns = true
            }
        }

        return true
    }

    /// The string: grammar, arch level, wasm level. False when it is refused.
    priv fn _check_string(self, f: *FunctionDecl, e: *AnnotationEntry) -> bool {
        var *sl? = if (e->args.size() == 1) => (dyn_cast_if_present<StringLiteralExpr>(
                       e->args[0],
                   ))
                   else => null
        if sl == &null || unwrap!(sl)->is_format() || unwrap!(sl)->is_bytes() {
            self._bad_string(
                e->range,
                "'@target' takes one string of feature names",
            )

            return false
        }

        var text = AttrFacts::string_text(sl)
        return self._check_text(text, unwrap!(sl)->range, f"'@target(\"{text}\")'")
    }

    /// The target string `text` written at `at` in `what` (the attribute or
    /// the file's line, as a message quotes it): the target string grammar, every name
    /// the target's, an `arch=` level of the table, and on wasm32 nothing
    /// beyond the build's level. False when it is refused.
    priv fn _check_text(self, const text: string, at: SourceRange, const what: string) -> bool {
        var p  = parse_target_text(text)
        var ok = p.errors.is_empty()
        for const *m in p.errors {
            self._bad_string(at, *m)
        }

        if p.twice_arch {
            self._bad_string(at, "'@target' names 'arch=' twice")
            ok = false
        }

        var w = target_words(self.sc)
        if !w.ok {
            return ok
        }

        var arch  = target_arch_name(w.triple)
        var known = subtarget_feature_names(w.triple)
        if known.is_empty() {
            return ok
        }

        for const *n in p.names {
            if !(*n in known) {
                self._bad_string(
                    at,
                    f"unknown target feature '{*n}' for {arch}",
                )

                ok = false
            }
        }

        var fam = target_family(w.triple)
        if !p.level.is_empty() {
            if target_levels(fam).is_empty() {
                self._bad_string(
                    at,
                    f"{arch} has no 'arch=' levels; name the features",
                )

                ok = false
            } else if find_target_level(fam, p.level) == null {
                var b = self.sc->diag->report(
                    DiagID::SC144E,
                    at.start,
                    f"unknown arch level '{p.level}' for {arch}",
                )

                b.first(at)
                b.note(at.start, f"the levels are {target_level_names(fam)}")
                b.emit()
                ok = false
            }
        }

        if !ok || fam != TargetFamily::Wasm {
            return ok
        }

        // On wasm a module is validated whole when it loads, so a
        // feature the build's level lacks fails the load, called or not.
        var adds: [string]
        for var n in expand_target_text(text, w.triple) {
            if n in known {
                adds.push(n.copy())
            }
        }

        var miss = set_minus(
            level_set_with_words(self.sc, adds),
            line_level_set(self.sc),
        )

        if miss.is_empty() {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC432E,
            at.start,
            f"{what} needs {quoted_list(self._named_of(adds, miss))} in the build's level on wasm32",
        )

        b.first(at)
        b.note(
            at.start,
            "a module that contains the instruction does not load on an engine without it, called or not",
        )

        b.note(at.start, "build with the feature instead")
        b.emit()
        return false
    }

    /// The names of `named` in `need`, else all of `need`.
    priv fn _named_of(self, const named: [string], const need: [string]) -> [string] {
        var out: [string]
        for const *n in named {
            if *n in need {
                out.push(n->copy())
            }
        }

        return if (out.is_empty()) => (need.copy()) else => out
    }

    priv fn _bad_string(self, at: SourceRange, const msg: string) {
        var b = self.sc->diag->report(DiagID::SC144E, at.start, msg.copy())
        b.first(at)
        b.emit()
    }

    /// What may carry the attribute. False when `f` may not.
    priv fn _check_place(self, f: *FunctionDecl, e: *AnnotationEntry) -> bool {
        var kind = self._refused_kind(f)
        if kind.is_empty() {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC143E,
            e->range.start,
            f"'@target' cannot be on {kind}",
        )

        b.first(e->range)
        b.note(
            f->range.start,
            "it is entered with no call that could check the CPU",
        )

        b.remove(e->range, "remove '@target'")
        b.emit()
        return false
    }

    /// What `f` is when the attribute is refused on it, as a message
    /// names it; "" when it may carry one.
    priv fn _refused_kind(self, f: *FunctionDecl) -> string {
        var kind = entered_by_runtime_kind(self.sc, f)
        if !kind.is_empty() {
            return kind
        }

        if f->abi == AbiKind::Virtual || f->abi == AbiKind::Override || f->overrides_virtual {
            return "a virtual method or an override"
        }

        if self._implements_requirement(f) {
            return "a method that implements an interface requirement"
        }

        var hk = AttrFacts::handler_of(f)
        if hk != HandlerKind::COUNT {
            var nm = LangAttrs::handler_spelling(hk)
            var an = if (hk == HandlerKind::Oom) => ("an") else => "a"
            return f"{an} '@{nm}' function"
        }

        return ""
    }

    /// A method whose record or extension implements an interface that
    /// requires a method of the same name: an interface call reaches it
    /// through the witness, with no call site to mark.
    priv fn _implements_requirement(self, f: *FunctionDecl) -> bool {
        var *dc? = f->semantic_dc
        if dc == &null || !f->is_method() {
            return false
        }

        var *owner? = unwrap!(dc)->owner_decl()
        if owner == &null {
            return false
        }

        var nm   = self._tu.decl_name(f)
        var *cd? = dyn_cast_if_present<ClassDecl>(owner)
        if cd != &null {
            for var i: usize = 0; i < unwrap!(cd)->implements.size(); ++i {
                if self._iface_requires(unwrap!(cd)->implements.get(i)->base, nm) {
                    return true
                }
            }
        }

        var *sd? = dyn_cast_if_present<StructDecl>(owner)
        if sd != &null {
            for var i: usize = 0; i < unwrap!(sd)->implements.size(); ++i {
                if self._iface_requires(unwrap!(sd)->implements.get(i)->base, nm) {
                    return true
                }
            }
        }

        var *xd? = dyn_cast_if_present<ExtensionDecl>(owner)
        if xd != &null {
            for var i: usize = 0; i < unwrap!(xd)->implements.size(); ++i {
                if self._iface_requires(unwrap!(xd)->implements.get(i)->base, nm) {
                    return true
                }
            }
        }

        return false
    }

    /// Whether the interface `t` names requires a method named `nm`.
    priv fn _iface_requires(self, t: *Type?, const nm: string) -> bool {
        if t == &null {
            return false
        }

        var *id? = dyn_cast_if_present<InterfaceDecl>(self._tu.record_decl(unwrap!(t)->canonical))
        if id == &null {
            return false
        }

        for var i: usize = 0; i < unwrap!(id)->methods.size(); ++i {
            if self._tu.decl_name(*unwrap!(id)->methods.get(i)) == nm {
                return true
            }
        }

        return false
    }

    /// # uses

    /// The features of `d` the code at this point lacks (`need`), or none
    /// when `d` adds nothing.
    priv fn _need(self, d: *FunctionDecl?) -> [string] {
        var none: [string]
        if d == &null || self._adds(d).is_empty() {
            return none
        }

        return set_minus(self._fs(d), self._fs(self._caller()))
    }

    /// The names of `need` a message gives: the features `d`'s attribute
    /// names that the caller lacks, else all of `need`.
    priv fn _named_need(self, d: *FunctionDecl?, const need: [string]) -> [string] {
        var out: [string]
        for const *n in self._adds(d) {
            if *n in need {
                out.push(n->copy())
            }
        }

        if out.is_empty() {
            return need.copy()
        }

        return out
    }

    /// `names` as a target string: `avx2,fma`.
    priv fn _joined(self, const names: [string]) -> string {
        var out = ""
        for const *n in names {
            if !out.is_empty() {
                out += ","
            }

            out += *n
        }

        return out
    }

    priv fn _feature_phrase(self, const names: [string]) -> string {
        var s = if (names.size() == 1) => ("target feature ") else => "target features "
        return s + quoted_list(names)
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        var *ce? = strip_parens(n->callee)
        if ce != &null {
            self._callees.insert((unwrap!(ce) as usize) as u64)
            var *ch? = dyn_cast_if_present<ChainExpr>(ce)
            if ch != &null && unwrap!(ch)->steps.size() > 0 {
                var *nm? = unwrap!(ch)->steps.get(unwrap!(ch)->steps.size() - 1)->name
                if nm != &null {
                    self._callees.insert((unwrap!(nm) as usize) as u64)
                }
            }
        }

        // A constructor runs with no call the programmer can mark.
        var *ctor? = dyn_cast_if_present<FunctionDecl>(n->ctor_decl)
        if ctor != &null {
            var owner = self._tu.decl_name(unwrap!(ctor))
            self._lv8_fn(unwrap!(ctor), n->range)
            self._lv3(unwrap!(ctor), n->range)
            self._implicit(unwrap!(ctor), n->range, f"the constructor of '{owner}'")
            return true
        }

        var *d? = dyn_cast_if_present<FunctionDecl>(self._callee(n))
        if d == &null {
            return true
        }

        self._lv8_fn(unwrap!(d), n->range)
        self._lv3(unwrap!(d), n->range, n)
        var need = self._need(d)
        if need.is_empty() {
            return true
        }

        var forced = false
        imported_target(d, &forced)
        if forced {
            self._report_forced(unwrap!(d), n->range, need)
            return true
        }

        var who = if (self._at_file_scope()) => (self._file_scope_who())
                  else => self._name(self._caller())
        if always_inline_target_call(
            self.sc,
            &self._tu,
            n->range,
            unwrap!(d),
            self._feature_phrase(self._named_need(d, need)),
            who,
        ) {
            return true
        }

        if self._at_file_scope() {
            self._implicit(unwrap!(d), n->range, self._name(d))
            return true
        }

        if self._in_unsafe() {
            return true
        }

        var *c?   = self._caller()
        var named = self._named_need(d, need)
        var b = self.sc->diag->report(
            DiagID::SC433E,
            n->range.start,
            f"call to {self._name(d)} needs {self._feature_phrase(named)}, which {self._name(c)} is not built with",
        )

        b.first(n->range)
        b.insert(n->range.start, "unsafe ", "prefix the call with 'unsafe'")
        b.note(unwrap!(d)->range.start, f"{self._name(d)} has {self._written(d)} here")
        if c != &null {
            b.note(
                n->range.start,
                f"check the CPU first, or add '@target(\"{self._joined(named)}\")' to {self._name(c)}",
            )
        } else {
            b.note(n->range.start, "check the CPU first")
        }

        b.emit()
        return true
    }

    /// The function a call reaches: its callee, or the method behind a
    /// functor call.
    priv fn _callee(self, n: *CallExpr) -> *Decl? {
        if n->functor_op != &null {
            return n->functor_op
        }

        var *ce? = strip_parens(n->callee)
        if ce == &null {
            return null
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(ce)
        if ni != &null {
            return unwrap!(ni)->resolved_decl
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(ce)
        if ch != &null && unwrap!(ch)->steps.size() > 0 {
            return unwrap!(ch)->steps.get(unwrap!(ch)->steps.size() - 1)->resolved_decl
        }

        return null
    }

    /// The forced-inline feature error: an imported function the backend must inline, called
    /// from code without its features.
    priv fn _report_forced(self, d: *FunctionDecl, at: SourceRange, const need: [string]) {
        var *c?   = self._caller()
        var named = self._named_need(d, need)
        var who   = if (c != &null) => (self._name(c)) else => "this code"
        var b = self.sc->diag->report(
            DiagID::SC433E,
            at.start,
            f"'{self._tu.decl_name(d)}' needs {self._feature_phrase(named)}; {who} is not built with it",
        )

        b.first(at)
        if c != &null {
            var *te? = AttrFacts::target_entry(c)
            var text = AttrFacts::target_text(c)
            if te != &null {
                // the caller's own string takes the feature: a second
                // `@target` on it is SC144E
                if !text.is_empty() {
                    b.fix(
                        unwrap!(te)->args[0]->range,
                        f"\"{text},{self._joined(named)}\"",
                        f"build {who} with the feature",
                    )
                }
            } else if !has_target(c) {
                b.insert(
                    unwrap!(c)->range.start,
                    f"@target(\"{self._joined(named)}\")\n",
                    f"build {who} with the feature",
                )
            }
        }

        b.note(
            at.start,
            "this function is always inlined, so 'unsafe' cannot make the call valid",
        )

        b.emit()
    }

    /// The implicit-call feature error when `d` reached by an implicit call (`what`) needs
    /// features the code here lacks.
    /// `holder` names the code that makes the call when it is not the
    /// function here: it holds the value, so the fix is in what it holds.
    priv fn _implicit(self,
                      d:            *FunctionDecl,
                      at:           SourceRange,
                      const what:   string,
                      const holder: string = "") {
        var need = self._need(d)
        if need.is_empty() {
            return
        }

        var *c?   = self._caller()
        var named = self._named_need(d, need)
        var who = if (self._at_file_scope()) => (self._file_scope_who()) else => self._name(c)
        if !holder.is_empty() {
            who = holder.copy()
        }

        var b = self.sc->diag->report(
            DiagID::SC433E,
            at.start,
            f"{what} needs {self._feature_phrase(named)}, which {who} is not built with, and an implicit call cannot be marked 'unsafe'",
        )

        b.first(at)
        b.note(d->range.start, f"built with {quoted_list(named)} here")
        var fix = if (c != &null) => (f"add '@target(\"{self._joined(named)}\")' to {who}, or call a named function inside 'unsafe'")
                  else => "call a named function inside 'unsafe' from a function instead"
        if !holder.is_empty() {
            fix = "hold a pointer instead, or declare the type in a file without '@set_file_target'"
        }

        b.note(at.start, fix)
        b.emit()
    }

    priv fn _operator(self, od: *Decl?, at: SourceRange) {
        var *d? = dyn_cast_if_present<FunctionDecl>(od)
        if d == &null {
            return
        }

        var owner = ""
        var *dc?  = unwrap!(d)->semantic_dc
        if dc != &null && unwrap!(dc)->owner_decl() != &null {
            owner = f" of '{self._tu.decl_name(unwrap!(dc)->owner_decl())}'"
        }

        self._lv3(unwrap!(d), at)
        self._implicit(unwrap!(d), at, f"'{self._tu.decl_name(d)}'{owner}")
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        self._operator(n->resolved_op, n->range)
        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        self._operator(n->resolved_op, n->range)
        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        self._operator(n->resolved_op, n->range)
        return true
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        self._operator(n->resolved_op, n->range)
        return true
    }

    /// # function values

    priv fn _is_callee(self, e: *Expr) -> bool {
        return self._callees.contains((e as usize) as u64)
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        self._line_only_use(n->resolved_decl, n->range)
        if self._is_callee(n) {
            return true
        }

        self._lv8_use(n->resolved_decl, n->range)
        self._value(
            dyn_cast_if_present<FunctionDecl>(n->resolved_decl),
            n->range,
            n->type_,
        )

        return true
    }

    /// A call's result that a chain reads from or a statement drops is a
    /// temporary the code here destroys.
    priv fn _temporary(self, e: *Expr?) {
        var *x? = strip_parens(e)
        while x != &null && isa<UnsafeExpr>(x) {
            x = strip_parens(cast<UnsafeExpr>(x)->operand)
        }

        var *call? = dyn_cast_if_present<CallExpr>(x)
        // a constructor's own error covers a constructed temporary
        if call == &null || unwrap!(call)->is_poisoned() || unwrap!(call)->ctor_decl != &null || unwrap!(call)->type_ == &null {
            return
        }

        self._lifecycle_use(unwrap!(unwrap!(call)->type_)->canonical, unwrap!(call)->range, "", true)
    }

    fn visit_expression_stmt(self, n: *ExpressionStmt) -> bool {
        self._temporary(n->expr)
        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        self._temporary(n->base)
        if self._is_callee(n) || n->steps.size() == 0 {
            return true
        }

        var *last = n->steps.get(n->steps.size() - 1)
        if last->name != &null {
            // its name is visited too, and must not report again
            self._callees.insert((unwrap!(last->name) as usize) as u64)
        }

        self._lv8_use(last->resolved_decl, n->range)
        self._value(
            dyn_cast_if_present<FunctionDecl>(last->resolved_decl),
            n->range,
            n->type_,
        )

        return true
    }

    /// `d` taken as a value at `at`: its features are erased, so a value of
    /// a function built beyond `B` is made in an unsafe context only
    /// (else refused).
    priv fn _value(self, d: *FunctionDecl?, at: SourceRange, vt: *Type?) {
        if d != &null && self._has_line && decl_is_imported(d) {
            self._line_only_value(unwrap!(d), at)
        }

        if d == &null || self._adds(d).is_empty() {
            return
        }

        for var o in lane_occurrences(self.sc, unwrap!(d)) {
            if self._lv5_convert(d, o, at, vt) {
                break
            }
        }

        var b_set   = self._fs(null)
        var dropped = set_minus(self._fs(d), b_set)
        if !dropped.is_empty() && !self._in_unsafe() {
            var named = self._named_need(d, dropped)
            var b = self.sc->diag->report(
                DiagID::SC434E,
                at.start,
                f"taking {self._name(d)} as a value drops its target features ({quoted_list(named)})",
            )

            b.first(at)
            b.insert(at.start, "unsafe ", "take it inside 'unsafe'")
            b.note(unwrap!(d)->range.start, f"{self._name(d)} has {self._written(d)} here")
            b.emit()
        }
    }

    /// The imported `d`, taken as a value at `at` in a line file, is a
    /// function only the line's level of its headers declares: no other
    /// file of the program has it, so its address could be no one function.
    priv fn _line_only_value(self, d: *FunctionDecl, at: SourceRange) {
        var header = self._line_only_header(d)
        if header.is_empty() {
            return
        }

        var *tu = unwrap!(self.sc->tu)
        var b = self.sc->diag->report(
            DiagID::SC471E,
            at.start,
            f"cannot take the address of {self._name(d)}: '{header}' declares it only at this file's '@set_file_target' level",
        )

        b.first(at)
        b.note(d->range.start, f"{self._name(d)} is declared here")
        b.note(
            tu->file_target_at.start,
            f"this file reads its headers with '{tu->file_target}'; the rest of the program does not have {self._name(d)}",
        )

        b.emit()
    }

    /// The header that declares the imported `d` only at this line file's
    /// level (its compile-line parse lacks it), "" for every other `d`.
    priv fn _line_only_header(self, d: *Decl) -> string {
        var *tu = unwrap!(self.sc->tu)
        if tu->header_set == &null {
            return ""
        }

        var unsafe *hs = unsafe (tu->header_set as unsafe *HeaderSet)
        if !hs->line_only(decl_clang(d)) {
            return ""
        }

        var hfid = decl_origin_fid(d)
        if hfid == 0 {
            return "its header"
        }

        return Path(self.sc->ctx->sm->get_filename(hfid)).filename()
    }

    /// `d` named at `at` inside a body built in every object that uses it
    /// (fn_body_in_dependents), where `d` is a header name only this line
    /// file's level declares. Importers parse the headers at the compile
    /// line's level and have no `d`, so such a body cannot be built there.
    /// An `inline` function whose signature passes nothing level-dependent
    /// by value stops being `inline`: it is built once, in this file's own
    /// object at the line's level, and importers call it like any other
    /// function of the file. A generic body is built per instance in each
    /// user, and a by-value vector's form follows the object's level, so
    /// those are refused (SC473E).
    priv fn _line_only_use(self, d: *Decl?, at: SourceRange) {
        if !self._has_line || d == &null || !decl_is_imported(d) {
            return
        }

        var inner: *FunctionDecl? = null
        var inl:   *FunctionDecl? = null
        for *f in self._fns {
            if *f == &null {
                continue
            }

            inner = *f
            if inl == &null && unwrap!(*f)->is_inline() {
                inl = *f
            }
        }

        if inner == &null || !fn_body_in_dependents(inner) {
            return
        }

        var header = self._line_only_header(unwrap!(d))
        if header.is_empty() {
            return
        }

        // the reason a body that is not generic stays shared: a by-value
        // vector whose form the compile line's level changes
        var form = ""
        if !fn_body_is_template(inner) && inl != &null {
            for var o in lane_occurrences(self.sc, unwrap!(inl)) {
                if !self._key_diff(o, self._fs(inl), line_level_set(self.sc)).is_empty() {
                    form = f"{self._name(inl)} {o.verb} '{self._tu.str(o.ty)}' by value, which a caller at the compile line's level passes in another form"
                    break
                }
            }

            if form.is_empty() {
                var *f = unwrap!(inl)
                f->modifiers = ((f->modifiers as u16) & ~(FnModifier::IsInline as u16)) as FnModifier
                return
            }
        }

        var *tu  = unwrap!(self.sc->tu)
        var name = self._tu.decl_name(d)
        var *who = if (form.is_empty()) => (unwrap!(inner)) else => unwrap!(inl)
        var what = if (form.is_empty()) => ("generic function") else => ("inline function")
        var b = self.sc->diag->report(
            DiagID::SC473E,
            at.start,
            f"{what} {self._name(who)} names '{name}', which '{header}' declares only at this file's '@set_file_target' level",
        )

        b.first(at)
        b.note(unwrap!(d)->range.start, f"'{name}' is declared here")
        if form.is_empty() {
            b.note(
                who->range.start,
                f"{self._name(who)} is built in every file that uses one of its instances",
            )
        } else {
            b.note(who->range.start, form)
        }

        b.note(
            tu->file_target_at.start,
            f"this file reads its headers with '{tu->file_target}'; the rest of the program does not have '{name}'",
        )

        b.emit()
    }

    /// The function value conversion: `who`, built with
    /// `FS(who)`, becomes a function value whose signature passes `o`'s
    /// lane types by value. Code calling through a function value passes
    /// at the file's level `B`: a line file is built at its line's level.
    /// True when reported.
    priv fn _lv5_convert(self,
                         who:     *FunctionDecl?,
                         const o: LaneOcc,
                         at:      SourceRange,
                         vt:      *Type?) -> bool {
        var diff = self._key_diff(o, self._fs(who), self._fs(null))
        if diff.is_empty() {
            return false
        }

        var ty = if (vt != &null) => (self._tu.str(vt)) else => self._tu.str(o.ty)
        var b = self.sc->diag->report(
            DiagID::SC435E,
            at.start,
            f"{self._name(who)} is built with {quoted_list(diff)} and cannot convert to '{ty}', which passes its argument at the file's level",
        )

        b.first(at)
        b.note(at.start, "take the vector by pointer")
        b.emit()
        return true
    }

    /// # lane vectors by value

    /// `d` is compiled in its own file and called from others: not
    /// `inline`, not generic.
    priv fn _crosses(self, d: *FunctionDecl) -> bool {
        return !d->is_inline() && decl_generic_params(d).is_empty() && !decl_is_imported(d)
    }

    /// The name of the file declaring `d`, or of the file being checked.
    priv fn _file_name(self, d: *Decl?) -> string {
        var *tu? = if (d != &null) => (tu_of(unwrap!(d)->semantic_dc)) else => self.sc->tu
        if tu == &null {
            return "this file"
        }

        return Path(self.sc->ctx->sm->get_filename(unwrap!(tu)->fid as FileID)).filename()
    }

    /// The by-value rule across two files whose levels are both visible: `d`,
    /// declared in a file with its own line, takes or returns a lane
    /// vector whose key differs between that file's level and this one's.
    priv fn _lv4_across(self, d: *FunctionDecl, at: SourceRange) {
        var here  = self._fs(null)
        var there = level_set_with_words(self.sc, file_line_adds(self.sc, d))
        for var o in lane_occurrences(self.sc, d) {
            var diff = self._key_diff(o, here, there)
            if diff.is_empty() {
                continue
            }

            var with = if (diff[0] in there) => (self._file_name(d)) else => self._file_name(null)
            var without = if (diff[0] in there) => (self._file_name(null))
                          else => self._file_name(d)
            var b = self.sc->diag->report(
                DiagID::SC436E,
                at.start,
                f"{self._name(d)} {o.verb} '{self._tu.str(o.ty)}' by value, which needs {quoted_list(diff)} at the calling file's CPU level: '{with}' is built with {quoted_list(diff)} and '{without}' without",
            )

            b.first(at)
            b.note(
                d->range.start,
                "mark it 'inline' or 'priv', or pass a pointer",
            )

            b.emit()
            return
        }
    }

    /// The by-value occurrences of a call of `d`: its signature's, or for a
    /// generic `d`, whose signature names its parameters, the instance's,
    /// read from the call's argument and result types.
    priv fn _occurrences(self, d: *FunctionDecl, call: *CallExpr?) -> [LaneOcc] {
        if call == &null || decl_generic_params(d).is_empty() {
            return lane_occurrences(self.sc, d)
        }

        var out: [LaneOcc]
        var ai             = 0 as usize
        for var i: usize = 0; i < d->params.size(); ++i {
            var *p = d->params[i]
            if p->is_self {
                continue
            }

            if ai >= unwrap!(call)->args.size() {
                break
            }

            var *a = unwrap!(call)->args[ai]
            ai += 1
            if p->mode == ParamMode::Inout || is_null_addr(a) {
                continue
            }

            var o = lane_by_value(self.sc, a->type_, a->range, "takes")
            if o.held.size() > 0 {
                out.push(o)
            }
        }

        var r = lane_by_value(self.sc, unwrap!(call)->type_, unwrap!(call)->range, "returns")
        if r.held.size() > 0 {
            out.push(r)
        }

        return out
    }

    /// The key features of `o`'s lane types that are in exactly one of
    /// `a` and `b`: where the two sides pass it differently.
    priv fn _key_diff(self, const o: LaneOcc, const a: [string], const b: [string]) -> [string] {
        return lane_key_diff(self.sc, o, a, b)
    }

    /// The by-value rule: a call from the function here to `d`, both built in this file,
    /// passes a lane vector by value only where both sides' keys for it
    /// are equal; only `@target` can make them differ inside a file.
    priv fn _lv3(self, d: *FunctionDecl, at: SourceRange, call: *CallExpr? = null) {
        var *c? = self._caller()
        if self._adds(d).is_empty() && self._adds(c).is_empty() && !self._has_line {
            return
        }

        // A library `__builtin_` function is the backend's builtin, spelled
        // at the call: no call is made.
        if decl_in_library(d) && self._tu.decl_name(d).starts_with("__builtin_") {
            return
        }

        // a vendor intrinsic the backend must inline crosses no call; its
        // features are the forced-inline call rule's
        var forced = false
        imported_target(d, &forced)
        if forced {
            return
        }

        if !self._declared_here(d) && self._crosses(d) {
            self._lv4_across(d, at)
            return
        }

        var fc = self._fs(c)
        var fd = self._fs(d)
        for var o in self._occurrences(d, call) {
            var diff = self._key_diff(o, fc, fd)
            if diff.is_empty() {
                continue
            }

            // `hi` is the side built with the differing features.
            var c_has = diff[0] in fc
            var *hi?  = if (c_has) => (c) else => d
            var *lo?  = if (c_has) => (d) else => c
            if call != &null && c_has && self._adapts(d) {
                unwrap!(call)->lane_adapt = true
                return
            }

            var b = self.sc->diag->report(
                DiagID::SC436E,
                at.start,
                f"'{self._tu.str(o.ty)}' is passed by value between {self._name(hi)} (built with {quoted_list(diff)}) and {self._name(lo)} (built without)",
            )

            b.first(at)
            if hi != &null {
                b.note(unwrap!(hi)->range.start, f"{self._name(hi)} has {self._written(hi)} here")
            }

            if lo != &null && !self._adds(lo).is_empty() {
                b.note(unwrap!(lo)->range.start, f"{self._name(lo)} has {self._written(lo)} here")
            } else if lo != &null && self._declared_here(unwrap!(lo)) {
                b.note(unwrap!(lo)->range.start, f"{self._name(lo)} is built at the file's level")
            } else if lo != &null {
                b.note(unwrap!(lo)->range.start, f"{self._name(lo)} is built at its own file's level")
            }

            b.note(at.start, "pass a pointer, or give both the same '@target'")
            b.emit()
            return
        }
    }

    /// `d` adapts to a caller with more features: an `inline` or generic
    /// function with no `@target` of its own, which the caller's features
    /// can lower (it is made inside the caller, CallExpr::lane_adapt).
    priv fn _adapts(self, d: *FunctionDecl) -> bool {
        return (d->is_inline() || decl_generic_params(d).size() > 0) && self._adds(d).is_empty()
    }

    /// # level-dependent layout

    /// `B` of the file declaring `d`: the compile line plus that file's
    /// line, asked once per line string.
    priv fn _level_of_file(self, d: *Decl) -> [string] {
        var text = file_line_text(d)
        for var i: usize = 0; i < self._file_txt.size(); ++i {
            if self._file_txt[i] == text {
                return self._file_set[i].copy()
            }
        }

        var v = level_set_with_words(self.sc, file_line_adds(self.sc, d))
        self._file_txt.push(text.copy())
        self._file_set.push(v.copy())
        return v
    }

    /// This file, or a file it reaches through imports, has a
    /// `@set_file_target` line. A record or function this file can name is
    /// declared in its import closure, so without one the layout rule
    /// (_lv8) has no level to compare.
    priv fn _line_in_closure(self) -> bool {
        if self._closure_line == 0 {
            self._closure_line = 1
            var me = self.sc->ctx->fid
            if self._has_line {
                self._closure_line = 2
            } else if !is_null_addr(self.sc->g) {
                for var fid: u32 in self.sc->g->all_fids() {
                    var *tu? = self.sc->tu_of_fid(fid)
                    if tu != &null
                        && !unwrap!(tu)->file_target_at.is_invalid()
                        && (fid == me || self.sc->imports_reach(me, fid, false)) {
                        self._closure_line = 2
                        break
                    }
                }
            }
        }

        return self._closure_line == 2
    }

    /// The layout error: `d`, declared in another file, has type `t`, which
    /// mentions (by value, behind a pointer, as a field or a generic
    /// argument) a lane type whose layout and alignment on this target
    /// depend on a feature one file's level has and the other's lacks.
    /// Both levels are visible only through a `@set_file_target` line.
    /// True when reported.
    priv fn _lv8(self, d: *Decl?, t: *Type?, at: SourceRange) -> bool {
        if d == &null || t == &null || !self._line_in_closure() || self._declared_here(unwrap!(d)) {
            return false
        }

        if !self._has_line && file_line_text(d).is_empty() {
            return false
        }

        var arch                     = lane_arch(self.sc)
        var lanes: [*LaneVectorType]
        var seen:  [*Type]
        held_lanes(self.sc, t, &lanes, 0, &seen)
        if lanes.is_empty() {
            return false
        }

        var here  = self._fs(null)
        var there = self._level_of_file(unwrap!(d))
        for *v in lanes {
            var diff: [string]
            if arch == LaneArch::Unknown {
                diff = set_minus(here, there)
                for var n in set_minus(there, here) {
                    diff.push(n.copy())
                }
            } else {
                for var f in lane_layout_features(arch, (*v)->width_bits()) {
                    if (f.name in here) != (f.name in there) {
                        diff.push(f.name.copy())
                    }
                }
            }

            if diff.is_empty() {
                continue
            }

            var with = if (diff[0] in there) => (self._file_name(d)) else => self._file_name(null)
            var without = if (diff[0] in there) => (self._file_name(null))
                          else => self._file_name(d)
            var name = self._tu.decl_name(d)
            var verb = if (isa<FunctionDecl>(d) || isa<VariableDecl>(d)) => ("mentions")
                       else => "holds"
            var b = self.sc->diag->report(
                DiagID::SC438E,
                at.start,
                f"'{name}' {verb} '{(*v)->spelling()}', whose alignment on this target depends on {quoted_list(diff)}: '{with}' is built with it and '{without}' without",
            )

            b.first(at)
            b.note(unwrap!(d)->range.start, f"'{name}' is declared here")
            b.note(
                at.start,
                f"share a '*{self._tu.str(lane_elem_of(self.sc, *v))}' and a length, or build both files at one level",
            )

            b.emit()
            return true
        }

        return false
    }

    /// The layout rule for a function or variable another file declares, used here.
    priv fn _lv8_use(self, d: *Decl?, at: SourceRange) {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f != &null {
            self._lv8_fn(unwrap!(f), at)
            return
        }

        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v != &null {
            self._lv8(v, unwrap!(v)->type_, at)
        }
    }

    /// The layout rule for a function `d` used here: every type of its signature.
    priv fn _lv8_fn(self, d: *FunctionDecl, at: SourceRange) {
        for var i: usize = 0; i < d->params.size(); ++i {
            if self._lv8(d, d->params[i]->type_, at) {
                return
            }
        }

        self._lv8(d, d->return_type, at)
    }

    /// The layout rule for a type written in this file: each record it mentions that
    /// another file declares, at that file's level.
    priv fn _lv8_type(self, t: *Type?, at: SourceRange) {
        // the walk reaches every record behind every pointer: skipped
        // whole when no file _lv8 could name has a line
        if t == &null || !self._line_in_closure() {
            return
        }

        var lanes: [*LaneVectorType]
        var seen:  [*Type]
        held_lanes(self.sc, t, &lanes, 0, &seen)
        for *r in seen {
            var *rd? = self._tu.record_decl(*r)
            if rd != &null && !decl_is_imported(rd) && self._lv8(rd, *r, at) {
                return
            }
        }
    }
}
