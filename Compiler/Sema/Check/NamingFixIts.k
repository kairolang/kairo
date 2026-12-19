/// --- The Kairo Project ------------------ Sema/Check/NamingFixIts.k --- ///
///
/// Report the naming-convention findings CxxNameCheck held (SC388W), each
/// with the fix-its that rename the declaration and every name in this
/// file bound to it.
///
///   \detail
///     CxxNameCheck runs in Verify, before any use is bound, so it only
///     holds what it finds (SemaContext::naming_pending). After ExprTyper
///     every use, call, member access, type name and explicit generic
///     argument has its declaration, and one walk collects the name tokens
///     spelled like a held name or like its new spelling. A token is renamed
///     when what it is bound to is the same entity (representative): the
///     declaration, its other declarations (a forward declaration, an
///     out-of-line definition), a constructor of a renamed type, the same
///     parameter of the function's other declarations, a named argument or
///     an initializer field bound to it.
///
///     The rename is all or nothing; no fix-it is attached when it could
///     leave the file broken: a same-spelled name nothing is bound to (a
///     dependent use in a generic body, an unresolved named argument), a
///     use a macro expansion made, an override spelled like a renamed
///     method, or the new spelling already naming something else here. Other files are not edited: a use there keeps
///     the old name.
///
///     A run that stops before this pass reports what is held without
///     fix-its (flush, from Sema's stop).
///
///   Phase: CHECK (after ExprTyper)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::{
    decl_is_ctor,
    representative,
}
import AST::ExprFacts::callee_decl
import AST::Node::Base::Decl
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations
import AST::Node::Expressions
import AST::Node::Patterns::BindingPattern
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::SemaContext::{
    NamingPending,
    SemaContext,
}
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// A name token of this file spelled like a held name or its new spelling,
/// and what it is bound to (null: nothing).
class NameRef {
    pub var tok:   Token
    pub var decl:  *Decl? = null
    pub var spell: string = ""
    fn NameRef(self) { }
}

pub class NamingFixIts derives RecursiveASTVisitor<NamingFixIts> {
    pub var  sc:    *SemaContext
    priv var _refs: [NameRef]
    priv var _fns:  [*Declarations::FunctionDecl]
    /// The held names and their new spellings: a token spelled otherwise is
    /// no NameRef.
    priv var _held: {string: usize}
    /// The NameRefs of one spelling: its place in _spells, whose entry
    /// lists their indices in _refs in walk order.
    priv var _spell_at: {string: usize}
    priv var _spells:   [[usize]]

    fn NamingFixIts(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        if self.sc->naming_pending.size() == 0 {
            return
        }

        for var i: usize = 0; i < self.sc->naming_pending.size(); ++i {
            var *p = &self.sc->naming_pending[i]
            self._held.insert(p->orig.copy(), 0)
            if !p->good.is_empty() {
                self._held.insert(p->good.copy(), 0)
            }
        }

        var *tu? = self.sc->tu
        if tu != &null && tu->program != &null {
            self.run(tu)
        }

        for var i: usize = 0; i < self.sc->naming_pending.size(); ++i {
            self._report(&self.sc->naming_pending[i])
        }

        self.sc->naming_pending.clear()
    }

    /// Reports what is held, without fix-its: the run stopped before the
    /// uses were bound.
    pub static fn flush(sc: *SemaContext) {
        for var i: usize = 0; i < sc->naming_pending.size(); ++i {
            var *p = &sc->naming_pending[i]
            sc->diag->report(DiagID::SC388W, p->at.start, p->msg.copy()).first(
                p->at,
            )->emit()
        }

        sc->naming_pending.clear()
    }

    priv fn _report(self, p: *NamingPending) {
        var edits: [SourceRange]
        edits.push(p->at)
        var ok = !p->good.is_empty() && p->decl != &null
        if ok {
            ok = self._edits(p, &edits)
        }

        var b = self.sc->diag->report(
            DiagID::SC388W,
            p->at.start,
            p->msg.copy(),
        )

        b.first(p->at)
        if ok {
            for var i: usize = 0; i < edits.size(); ++i {
                b.fix(edits[i], p->good, f"rename to '{p->good}'")
            }
        }

        b.emit()
    }

    /// Adds to `edits`, in source order, every token to rename with `p`'s
    /// declaration; false when the rename could leave the file broken.
    priv fn _edits(self, p: *NamingPending, edits: *[SourceRange]) -> bool {
        var *key? = representative(p->decl)
        // The same parameter of the function's other declarations.
        var aliases: [*Decl]
        if p->fn_of != &null {
            var *fk? = representative(p->fn_of)
            for var i: usize = 0; i < self._fns.size(); ++i {
                var *f = self._fns[i]
                var pi = p->param_index as usize
                if representative(f) == fk && pi < f->params.size() {
                    aliases.push(f->params[pi])
                }
            }
        }

        // Only a ref spelled like the old or the new name has a say.
        var olds = self._refs_spelled(p->orig)
        for var i: usize = 0; i < olds.size(); ++i {
            var *r = &self._refs[olds[i]]
            if self._same(p, key, &aliases, r->decl) {
                if r->tok.kind == TokenKind::TkMacroExpand {
                    return false
                }

                _add_range(edits, r->tok.range)
            } else if r->decl == &null {
                return false
            }
        }

        // The new spelling already names something else here.
        var news = self._refs_spelled(p->good)
        for var i: usize = 0; i < news.size(); ++i {
            if !self._same(p, key, &aliases, self._refs[news[i]].decl) {
                return false
            }
        }

        return true
    }

    /// `d`, what a ref is bound to, is the entity `p` renames (`key` its
    /// representative, `aliases` the same parameter elsewhere).
    priv fn _same(self, p: *NamingPending, key: *Decl?, aliases: *[*Decl], d: *Decl?) -> bool {
        return d != &null && (d == p->decl || representative(d) == key || self._in(aliases, d))
    }

    /// The indices in _refs of the refs spelled `s`, in walk order.
    priv fn _refs_spelled(self, const s: string) -> [usize] {
        var hit? = self._spell_at.get(s)
        if hit == null {
            return []
        }

        const at: *const usize = hit
        return self._spells[*at].copy()
    }

    priv fn _in(self, list: *[*Decl], d: *Decl?) -> bool {
        for var i: usize = 0; i < list->size(); ++i {
            if (*list)[i] == d {
                return true
            }
        }

        return false
    }

    /// Records `tok` bound to `d` when it is spelled like a held name or
    /// its new spelling. A constructor stands for its type: it is spelled
    /// like it and renamed with it.
    priv fn _add(self, tok: Token, d: *Decl?) {
        if !tok.range.is_valid() || self.sc->ctx->get_ident_imm(tok) == u32::MAX {
            return
        }

        var s = self.sc->ctx->get_spelling(tok)
        if self._held.get(s) == null {
            return
        }

        var *bound? = d
        var *f?     = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if f != &null && decl_is_ctor(f, self.sc->ctx) {
            bound = unwrap!(f->semantic_dc)->dc_owner
        }

        // An override is spelled after its base, which nothing here links
        // it to: as good as unbound, so renaming the base offers no fix-it.
        if f != &null && f->abi == Declarations::AbiKind::Override {
            bound = &null
        }

        var r = NameRef()
        r.tok   = tok
        r.decl  = bound
        r.spell = s.copy()
        var group = self._spells.size()
        var hit?  = self._spell_at.get(s)
        if hit != null {
            const at: *const usize = hit
            group = *at
        } else {
            self._spell_at.insert(s.copy(), group)
            self._spells.push([])
        }

        self._spells[group].push(self._refs.size())
        self._refs.push(r)
    }

    /// ## Declarations: their own names

    fn visit_function_decl(self, n: *Declarations::FunctionDecl) -> bool {
        self._fns.push(n)
        if !n->is_operator {
            self._add(n->name, n)
        }

        return true
    }

    fn visit_param_decl(self, n: *Declarations::ParamDecl) -> bool {
        if !n->is_self && !n->unname {
            self._add(n->name, n)
        }

        return true
    }

    fn visit_variable_decl(self, n: *Declarations::VariableDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_field_decl(self, n: *Declarations::FieldDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_generic_param_decl(self, n: *Declarations::GenericParamDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_struct_decl(self, n: *Declarations::StructDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_class_decl(self, n: *Declarations::ClassDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_interface_decl(self, n: *Declarations::InterfaceDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_enum_decl(self, n: *Declarations::EnumDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_union_decl(self, n: *Declarations::UnionDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_type_alias_decl(self, n: *Declarations::TypeAliasDecl) -> bool {
        self._add(n->name, n)
        return true
    }

    fn visit_binding_pattern(self, n: *BindingPattern) -> bool {
        self._add(n->name, n->decl)
        return true
    }

    /// ## Uses

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        self._add(n->name, n->resolved_decl)
        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if st->name == &null {
                continue
            }

            var *nm = unwrap!(st->name)
            var *d? = st->resolved_decl
            if d == &null {
                d = nm->resolved_decl
            }

            self._add(nm->name, d)
        }

        return true
    }

    fn visit_chain_type(self, n: *Types::ChainType) -> bool {
        for var i: usize = 0; i < n->segments.size(); ++i {
            var *seg = n->segments.get(i)
            if !is_null_addr(seg->name) {
                self._add(seg->name->name, seg->resolved_decl)
            }
        }

        return true
    }

    /// A named argument's label is bound to the parameter the call maps it
    /// to (arg_map); with no callee it is bound to nothing.
    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            callee_decl(n),
        )

        for var a: usize = 0; a < n->args.size(); ++a {
            var *na? = dyn_cast_if_present<Expressions::NamedArgExpr>(
                *n->args.get(a),
            )

            if na == &null {
                continue
            }

            var bound: *Decl? = &null
            if f != &null {
                for var i: usize = 0; i < n->arg_map.size() && i < f->params.size(); ++i {
                    if *n->arg_map.get(i) == (a as i32) {
                        bound = f->params[i]
                    }
                }
            }

            self._add(na->name, bound)
        }

        return true
    }

    fn visit_named_initializer_expr(self, n: *Expressions::NamedInitializerExpr) -> bool {
        for var i: usize = 0; i < n->fields.size(); ++i {
            var *fi = n->fields.get(i)
            self._add(fi->name, fi->field_decl)
        }

        return true
    }

    fn visit_anon_initializer_expr(self, n: *Expressions::AnonInitializerExpr) -> bool {
        for var i: usize = 0; i < n->fields.size(); ++i {
            var *fi = n->fields.get(i)
            self._add(fi->name, fi->field_decl)
        }

        return true
    }
}

/// Inserts `r` into `edits` in source order, once.
priv fn _add_range(edits: *[SourceRange], r: SourceRange) {
    var at = edits->size()
    for var i: usize = 0; i < edits->size(); ++i {
        if (*edits)[i].start == r.start {
            return
        }

        if r.start <= (*edits)[i].start {
            at = i
            break
        }
    }

    edits->insert(at, r)
}
