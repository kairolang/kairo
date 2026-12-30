/// --- The Kairo Project ------------------- Sema/Resolve/AccessCheck.k --- ///
///
/// Enforce pub/priv/prot visibility on every resolved reference.
///
///   \detail
///     Runs after expression typing so it checks what was actually chosen
///     (the overload, the constructor), not what was visible. The rule
///     (classes.mdx Visibility, modules.mdx Visibility Scopes):
///
///       pub    everywhere.
///       priv   the file that declares the member: every function in it,
///              free ones included, and the member's own class.
///       prot   what priv allows, plus every file of the declaring file's
///              module (the tree under the nearest module.k), plus every
///              class deriving from the member's class, in any file. A
///              file in no module shares a `prot` with no other file, and
///              a refused use of one says so (SC272W, chained).
///
///     An unmarked declaration is `priv`, or `prot` in a module
///     (AST/VisibilityFacts.k has the exceptions and the old rule that
///     -fdefault-visibility=pub, builtin and std keep). An extension member
///     follows the same rule from the extension's file, so an `extend C`
///     in another file of C's module reaches C's `prot` members.
///
///     Top-level declarations are checked here when reached through a
///     module (`geo::area()`, `geo::Shape`) or named as a type; a bare name
///     folded by an import is N's (NameResolution::_overlay_access_ok).
///
///     Inheritance visibility (`derives priv Base`) narrows what is reached
///     through the derived class: a base member found through an edge
///     marked `priv` is private to the file (and class) that wrote the
///     edge, through one marked `prot` protected to it.
///     The derived class is the type of the object (`d.x`) or the class a
///     `::` path names (`Der::make()`, `Der::LIMIT`, `Der::Inner`): one
///     rule, so a static member, a nested type and an enumerator are as
///     narrowed as a field.
///
///     What is checked: every `.` / `->` / `::` step of an expression chain
///     (fields, methods, statics, nested types named in an expression), the
///     constructor a construction selected, a `priv` or `prot` constructor of
///     no arguments that building something from nothing runs (`var x: T`),
///     the fields a named initializer fills, the nested types a type path
///     names, and the user operator an operator expression or a cast selected.
///     Imported C++ members are clang's to judge, and compiler-made ones have
///     no user to answer.
///
///     The emitted C++ carries the same rule (InterfaceEmitter::_cxx_vis):
///     `priv` members are `private:`, `prot` ones `protected:` (`public:`
///     in a module, which C++ cannot say), and every record befriends the
///     entities of its own file, which is how C++ says "this file". What
///     this pass admits clang must admit too, so two corners of `prot` are
///     C++'s own ([class.protected]) for a subclass outside the module:
///
///       - a subclass in another file reaches an instance member of its
///         base only through an object of its own class (or one deriving
///         from it), never through a bare `*Base` or a sibling class;
///       - it calls a `prot` constructor only as a base initializer
///         (`Base::Base(self, ...)`), never to build a standalone `Base`.
///
///     And an extension written in another file is not its target's class
///     here (extends.mdx): its members read what their own file may, and
///     its C++ scope struct is no friend of the target.
///
///     SC242E, the label at the use, a note at the member,
///     and a fix-it that makes the member `pub`; SC272W chained to it when
///     a `prot` failed only for want of a module.k.
///
///   Phase: CHECKS, after ExprTyper, before InitCheck.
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
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"

import AST::Context::DeclContext::DeclContextKind
import AST::Context::InstantiationRegistry::{
    ExtentLiteral,
    InstanceEntry,
}
import AST::Context::SymbolTable::DeclName
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_fields,
    decl_instantiated_from,
    decl_is_imported,
    decl_name_tok,
    decl_pattern,
    field_has_init,
    fields_by_name,
    visibility_decl,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    AstPattern,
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
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FieldDecl,
    FunctionDecl,
    HiddenReach,
    InheritEdge,
    InterfaceDecl,
    ModuleDecl,
    StorageClass,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    NamedInitializerExpr,
    OffsetOfExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    DeclStmt,
    RangedForStmt,
}
import AST::Node::Types::{
    ChainType,
    GenericParamType,
}
import AST::VisibilityFacts::{
    default_visibility_of,
    same_module,
    tu_module_dir,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::Init::init_is_implicit_construction
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::{
    DefaultRun,
    DefaultRuns,
    Substitution,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::Tuning::DERIVES_WALK_DEPTH_MAX

/// One `derives` edge on a path from a class up to a base of it, with the
/// class that wrote the edge.
pub class DerivesStep {
    pub var edge:   *InheritEdge? = null
    pub var holder: *Decl?        = null
    fn DerivesStep(self) { }
    fn DerivesStep(self, edge: *InheritEdge, holder: *Decl) {
        self.edge   = edge
        self.holder = holder
    }
}

pub class AccessCheck derives RecursiveASTVisitor<AccessCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The functions being walked, innermost last: their classes are the
    /// use site's (a method's own class, a subclass for `prot`).
    priv var _fns: [*FunctionDecl]
    /// The records being walked lexically: a field default is in its class.
    priv var _recs: [*Decl]
    /// The canonical types met, and whether each names a hidden nested type
    priv var _hidden_types: llvm::DenseMap<u64, bool>
    /// The constructor being judged when no word names it (_check_runs)
    priv var _run: *DefaultRun? = null
    /// refuses(): a refusal is recorded, not reported.
    priv var _quiet:   bool = false
    priv var _refused: bool = false
    /// check_instance: the use site is a generic body in another file, at
    /// one instance. Its file stands in for the TU being checked, and the
    /// refusal names the instance it was found at.
    priv var _site_tu: *TranslationUnit?     = null
    priv var _inst:    *InstanceEntry?       = null
    priv var _cc:      *ConformanceChecking? = null

    pub fn AccessCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    /// `d`'s visibility as this pass reads it: the keyword it or an
    /// earlier redeclaration wrote, else the default of where it is
    /// declared. For tooling that records it (the language server's
    /// declaration tables).
    pub fn visibility_of(self, d: *Decl?) -> VisibilityKind {
        if d == &null {
            return VisibilityKind::Public
        }

        return self._effective(d, self._owner(d))
    }

    /// Whether a use of `d` written inside `f` (null: outside every
    /// function), reached through a value or type `through` (null: by a
    /// bare name), is one this pass refuses. Reports nothing. For tooling
    /// that offers names before they are written (the language server's
    /// completion list): what it offers is then what this pass admits, by
    /// this pass's own rule. `construction`: `d` is a constructor that makes
    /// an object of its own.
    pub fn refuses(self,
                   d:            *Decl,
                   through:      *Type?,
                   f:            *FunctionDecl?,
                   construction: bool = false) -> bool {
        var fns = self._fns.copy()
        self._fns.clear()
        if f != &null {
            self._fns.push(f)
        }

        var no = self._would_refuse(d, through, construction)
        self._fns = fns
        return no
    }

    /// The same at the use site this pass stands at
    priv fn _would_refuse(self, d: *Decl, through: *Type?, construction: bool) -> bool {
        self._quiet   = true
        self._refused = false
        self._check(d, SourceRange(), through, construction)
        self._quiet = false
        return self._refused
    }

    /// The type step `i` of `n` reaches its member through when nothing in
    /// this tree binds that member: the step is unresolved and names a
    /// member of a type parameter (`x->f` with `x: *T`, `T: type`). A
    /// bounded parameter binds at the template and an opaque one is
    /// R051E, so what is left is the instance's, judged by check_instance.
    pub fn deferred_through(self, n: *ChainExpr, i: usize) -> *Type? {
        var *st = n->steps.get(i)
        if is_null_addr(st)
            || st->resolved_decl != &null
            || st->name == &null
            || unwrap!(st->name)->is_poisoned()
            || st->access_kind == ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var *t? = self._step_through(n, i)
        if t == &null || !isa_and_present<GenericParamType>(self._strip(t)) {
            return &null
        }

        return canon_unqual(t)
    }

    /// The access rule for the member `site` names, at one instance of the
    /// generic whose body wrote it: `through` is the receiver's type with
    /// the instance's arguments in. The use site is the body's own file
    /// and classes, not the TU this pass runs for, so a class that derives a
    /// mixin cannot be reached by the mixin's body through its `priv`
    /// members. A member overloaded by name is refused only where every
    /// overload is: which one the backend binds depends on the arguments.
    /// True when it reported.
    pub fn check_instance(self,
                          site:    *ExtentLiteral,
                          through: *Type,
                          e:       *InstanceEntry,
                          cc:      *ConformanceChecking) -> bool {
        var *rt? = self._strip(through)
        if site->access == &null || site->owner == &null || !isa_and_present<RecordType>(rt) {
            return false
        }

        var *octx? = NameLookup::ctx_of(site->owner)
        if octx == &null {
            return false
        }

        // The body may be another file's, and this TU may never have spelled
        // the name: interned, not probed, or the access goes unjudged.
        var imm = self.sc->imm_table()->intern_ident_copy(
            unwrap!(octx)->get_spelling(unwrap!(site->access)->name),
        )

        var cands: [*Decl]
        if !MemberLookup(self.sc).lookup(rt, DeclName::ident(imm), &cands) {
            return false
        }

        self._fns.clear()
        self._recs.clear()
        var *at_decl? = site->use_site
        if isa_and_present<FunctionDecl>(at_decl) {
            self._fns.push(cast<FunctionDecl>(unwrap!(at_decl)))
        } else if at_decl != &null {
            self._recs.push(unwrap!(at_decl))
        }

        // The file the body is written in: a function opens no scope that
        // context_of answers, and the TU judging the instance may be the
        // member's own, which would admit every access.
        var *written = unwrap!(if (at_decl != &null) => (at_decl) else => site->owner)
        self._site_tu = NameLookup::tu_of(written->lexical_dc)

        self._quiet = true
        var all = true
        for var i: usize = 0; all && i < cands.size(); ++i {
            self._refused = false
            self._check(cands[i], site->at, through)
            all = self._refused
        }

        self._quiet   = false
        self._refused = false
        if !all {
            return false
        }

        self._inst = e
        self._cc   = cc
        self._check(cands[0], site->at, through)
        self._inst = null
        self._cc   = null
        return true
    }

    /// The TU the use is in: the one being checked, or a generic body's
    /// file when check_instance judges one of its instances.
    priv fn _here(self) -> *TranslationUnit? {
        return if (self._site_tu != &null) => (self._site_tu) else => self.sc->tu
    }

    /// Ends a refusal's diagnostic: with the part a constructor nothing names
    /// builds; at an instance, with the use that made it, as the other
    /// instance diagnostics are reported
    priv fn _emit(self, b: *DiagBuilder) {
        if self._run != &null {
            var *r = unwrap!(self._run)
            if r->field != &null {
                var *fd = unwrap!(r->field)
                b->note(
                    DiagCode(DiagID::SC242N),
                    fd->range.start,
                    f"field '{self._name(fd)}' is declared here {fd->no_value_text()}, so this constructor builds it",
                )->child_first(fd->range)
            } else if r->is_base {
                b->note(
                    "a base that no base initializer builds is built by its constructor of no arguments",
                )
            }
        }

        if self._inst != &null && self._cc != &null {
            var *e   = unwrap!(self._inst)
            var *cc  = unwrap!(self._cc)
            var inst = cc->inst_name(e)
            if e->use_at.start.is_valid() {
                b->note(e->use_at.start, f"'{inst}' is instantiated here")->child_first(
                    e->use_at,
                )
            } else {
                b->note(f"the access is judged in '{inst}'")
            }

            cc->chain_notes(b, e)
        }

        b->emit()
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        self.run(self.sc->tu)
    }

    /// # where the use is

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        self._fns.push(n)
        var *r = RecursiveASTVisitor<AccessCheck>::traverse_function_decl(
            self,
            n,
        )

        self._note_type(n->return_type)
        self._note_type(n->panic_result)
        for var i: usize = 0; i < n->params.size(); ++i {
            self._note_type(n->params[i]->type_)
            self._note_type(n->params[i]->pack_type)
        }

        self._fns.pop()
        var *of? = self._reach_of(n)
        if of != &null
            && of->hidden_reach == HiddenReach::Unknown
            && (n->body_block != &null || n->body_expr != &null) {
            of->hidden_reach = HiddenReach::None
        }

        return r
    }

    /// # what a function reaches
    ///
    /// A record befriends the functions of its file that reach what it hides
    /// (FunctionDecl::hidden_reach). A form this pass does not judge, and one
    /// that only an instance binds, counts as such a reach: a friend too many
    /// costs time, a missing one stops the build

    /// Where `f`'s HiddenReach is kept: the representative its friend line is
    /// written from. Null when that is another file's, whose own check writes it
    priv fn _reach_of(self, f: *Decl?) -> *FunctionDecl? {
        var *r? = dyn_cast_if_present<FunctionDecl>(
            NameLookup::representative(f),
        )

        return if (r != &null && NameLookup::tu_of(r->semantic_dc) == self.sc->tu) => (r)
               else => &null
    }

    /// The functions being walked reach a hidden member, or may
    priv fn _reached(self) {
        if self._quiet || self._site_tu != &null {
            return
        }

        for var f: *FunctionDecl in self._fns {
            var *of? = self._reach_of(f)
            if of != &null {
                of->hidden_reach = HiddenReach::Some
            }

            // a friend template names every specialization of it
            var *prim? = self._reach_of(decl_instantiated_from(f))
            if prim != &null {
                prim->hidden_reach = HiddenReach::Some
            }
        }
    }

    /// What the walked function calls or reads with no name in the source
    priv fn _note(self, d: *Decl?) {
        if d != &null && !d->is_implicit && !decl_is_imported(d) {
            var *owner? = self._owner(d)
            if owner != &null && self._hidden(d, owner) {
                self._reached()
            }
        }
    }

    /// A type the walked function has a value of: C++ spells it there
    priv fn _note_type(self, t: *Type?) {
        if t == &null || t->canonical == &null || self._fns.is_empty() {
            return
        }

        var key = unwrap!(t->canonical) as usize as u64
        var it  = self._hidden_types.find(key)
        if it == self._hidden_types.end() {
            self._hidden_types[key] = Speller::names_nested(t, true)
            it                      = self._hidden_types.find(key)
        }

        if it->second {
            self._reached()
        }
    }

    /// # what is built from nothing
    ///
    /// `var x: T`, `T()` of a type that declares no constructor, braces that
    /// leave a field out, and a constructor that leaves a field or a base to
    /// its default run constructors of no arguments that nothing names. A
    /// `priv` or `prot` on one counts as at a call

    /// Reports at `at` the first constructor of `runs` that is out of reach.
    /// True when there is one
    priv fn _check_runs(self, runs: *DefaultRuns, at: SourceRange) -> bool {
        for var i: usize = 0; i < runs->declared.size(); ++i {
            var *r = &runs->declared[i]
            if self._hidden(r->ctor, self._owner(r->ctor)) {
                self._reached()
            }

            if self._run_refused(r) {
                self._run = r
                self._check(r->ctor, at, &null, !r->is_base)
                self._run = null
                return true
            }
        }

        return false
    }

    /// `r`'s constructor is out of the use site's reach, and out of the reach
    /// of every record it is run for: a record's implicit constructor stands
    /// in the record's file. Where only one of the two may reach it, the
    /// backend judges. One that C++ has as public is not refused here: an
    /// unmarked one, and in a module every `prot` one (Speller::written_vis)
    priv fn _run_refused(self, r: *DefaultRun) -> bool {
        if !self._would_refuse(r->ctor, &null, !r->is_base) {
            return false
        }

        var v      = self._written(r->ctor)
        var *home? = self._home(r->ctor, unwrap!(self._owner(r->ctor)))
        if v == VisibilityKind::None
            || v == VisibilityKind::Protected && !tu_module_dir(home).is_empty() {
            return false
        }

        var fns    = self._fns.copy()
        var recs   = self._recs.copy()
        var *site? = self._site_tu
        var all    = true
        self._fns.clear()
        for var i: usize = 0; all && i < r->via.size(); ++i {
            self._recs.clear()
            self._recs.push(r->via[i])
            self._site_tu = NameLookup::tu_of(NameLookup::context_of(r->via[i]))
            all           = self._would_refuse(r->ctor, &null, !r->is_base)
        }

        self._fns     = fns
        self._recs    = recs
        self._site_tu = site
        return all
    }

    /// The same for constructor `f`, which leaves `field` of its record, or
    /// for a null one the base of type `t`, to its default. For the passes
    /// that know what a constructor builds (BaseInitCheck, CtorInitCheck)
    pub fn check_left_out(self, f: *FunctionDecl, t: *Type?, field: *FieldDecl?) -> bool {
        self._fns.clear()
        self._fns.push(f)
        self._site_tu = NameLookup::tu_of(f->lexical_dc)
        var runs    = DefaultRuns()
        var is_base = field == &null
        Substitution(self.sc).add_default_runs(t, &runs, 0, field, is_base)
        return self._check_runs(&runs, f->name.range)
    }

    priv fn _check_default(self, t: *Type?, at: SourceRange) {
        var runs = DefaultRuns()
        Substitution(self.sc).add_default_runs(t, &runs)
        self._check_runs(&runs, at)
    }

    /// Only a statement's variable: a binder of a loop, a `catch` or a
    /// pattern has no initializer either, and is bound
    fn visit_decl_stmt(self, s: *DeclStmt) -> bool {
        var *n? = dyn_cast_if_present<VariableDecl>(s->decl)
        if n != &null
            && n->init == &null
            && !n->is_poisoned()
            && n->type_ != &null
            && !n->starts_empty {
            self._check_default(n->type_, n->name.range)
        }

        return true
    }

    /// A static field with no initializer is built where its class is written
    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        if n->storage == StorageClass::Static
            && !field_has_init(n)
            && !n->is_poisoned()
            && n->type_ != &null {
            self._check_default(n->type_, n->name.range)
        }

        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        self._note(n->iter_op)
        return true
    }

    fn visit_pattern(self, n: *AstPattern) -> bool {
        self._note(n->field_decl)
        return true
    }

    fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        for var i: usize = 0; i < n->fmt_holes.size(); ++i {
            self._note(n->fmt_holes[i].conv)
        }

        return true
    }

    fn traverse_class_decl(self, n: *ClassDecl) -> *ClassDecl {
        self._recs.push(n)
        var *r = RecursiveASTVisitor<AccessCheck>::traverse_class_decl(self, n)

        self._recs.pop()
        return r
    }

    fn traverse_struct_decl(self, n: *StructDecl) -> *StructDecl {
        self._recs.push(n)
        var *r = RecursiveASTVisitor<AccessCheck>::traverse_struct_decl(self, n)

        self._recs.pop()
        return r
    }

    fn traverse_union_decl(self, n: *UnionDecl) -> *UnionDecl {
        self._recs.push(n)
        var *r = RecursiveASTVisitor<AccessCheck>::traverse_union_decl(self, n)

        self._recs.pop()
        return r
    }

    /// Every class the use site is inside, as pattern representatives: the
    /// records being walked, and the scopes enclosing the innermost
    /// function: an out-of-line method's class too, which is not its
    /// lexical parent; an extension member's target, when the extension is
    /// written in the target's own file. One written anywhere else reads
    /// only what its own file may (extends.mdx: an `extend ... impl` in the
    /// interface's file cannot read the type's private members); its scope
    /// struct is not among the target's C++ friends either.
    priv fn _use_classes(self) -> [*Decl] {
        var out: [*Decl]
        for var i: usize = 0; i < self._recs.size(); ++i {
            out.push(unwrap!(self._rep(self._recs[i])))
        }

        if self._fns.size() == 0 {
            return out
        }

        var *f         = self._fns[self._fns.size() - 1]
        var *dc?       = f->semantic_dc
        var depth: u32 = 0
        while dc != &null && depth < 64 {
            depth += 1
            if dc->dc_kind == DeclContextKind::Extension {
                var *ext? = dyn_cast_if_present<ExtensionDecl>(dc->owner_decl())
                if ext != &null && ext->target != &null && unwrap!(ext->target)->canonical != &null {
                    var *rd? = self._tu.record_decl(
                        canon_unqual(unwrap!(ext->target)->canonical),
                    )

                    var *tgt? = if (rd != &null) => (self._rep(rd)) else => &null
                    if tgt != &null
                        && NameLookup::tu_of(dc) == NameLookup::tu_of(
                            NameLookup::context_of(tgt),
                        ) {
                        out.push(tgt)
                    }
                }
            } else if dc->is_type_scope() && dc->owner_decl() != &null {
                out.push(unwrap!(self._rep(dc->owner_decl())))
            }

            dc = dc->dc_parent
        }

        return out
    }

    priv fn _rep(self, d: *Decl?) -> *Decl? {
        if d == &null {
            return &null
        }

        return NameLookup::representative(
            decl_pattern(NameLookup::representative(d)),
        )
    }

    /// # the references

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if is_null_addr(st) {
                continue
            }

            if st->resolved_decl == &null {
                self._reached()
                continue
            }

            self._note_type(st->resolved_type)
            self._check(
                st->resolved_decl,
                st->range,
                self._step_through(n, i),
                false,
                self._step_via(n, i),
            )
        }

        return true
    }

    /// The type step `i` of `n` is reached through. A member found through
    /// one `@implicit op as` (ConversionHop) is reached through the
    /// conversion's result; the conversion itself is checked with the other
    /// implicit ones (visit_expr). A fixed array's member is reached through
    /// its slice view.
    priv fn _step_through(self, n: *ChainExpr, i: usize) -> *Type? {
        var *st = n->steps.get(i)
        if st->hop_type != &null {
            return st->hop_type
        }

        if i == 0 {
            return self._chain_head_type(n->base)
        }

        return n->steps.get(i - 1)->resolved_type
    }

    /// The record step `i` of `n` is named through (`Der` in `Der::make()`),
    /// null for a step reached through a value or a conversion.
    priv fn _step_via(self, n: *ChainExpr, i: usize) -> *Decl? {
        if n->steps.get(i)->hop_type != &null {
            return &null
        }

        if i == 0 {
            return self._head_record(n->base)
        }

        return self._named_record(n->steps.get(i - 1)->resolved_decl)
    }

    /// The type form of `offsetof` names its fields through no object and is
    /// out of the walk once typed (OffsetOfExpr); its path is checked here
    /// as the object form's is through `&operand`.
    fn visit_offset_of_expr(self, n: *OffsetOfExpr) -> bool {
        var *ch? = dyn_cast<ChainExpr>(n->operand)
        if n->addr == &null && ch != &null {
            self.visit_chain_expr(unwrap!(ch))
        }

        return true
    }

    /// The type of the value a chain starts at. Null for a head that is no
    /// value (`Acc::hidden` names a type): that member is reached through
    /// no object, and _head_record names the record its path starts at.
    priv fn _chain_head_type(self, e: *Expr?) -> *Type? {
        if e == &null {
            return &null
        }

        return e->type_
    }

    /// The record a chain's head names when the head is a type
    /// (`Der::make()`, `Der::LIMIT`); null for a value head.
    priv fn _head_record(self, e: *Expr?) -> *Decl? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(e)
        if id == &null {
            return &null
        }

        return self._named_record(id->resolved_decl)
    }

    /// The record `d` names as a type, as a pattern representative: a
    /// class itself, or the class an alias stands for. Null for every other
    /// declaration, so a value step (a field, a variable) names none.
    priv fn _named_record(self, d: *Decl?) -> *Decl? {
        if d == &null {
            return &null
        }

        if isa<ClassDecl>(d) {
            return self._rep(d)
        }

        var *ta? = dyn_cast<TypeAliasDecl>(d)
        if ta == &null || ta->aliased == &null || unwrap!(ta->aliased)->canonical == &null {
            return &null
        }

        var *rd? = self._tu.record_decl(canon_unqual(unwrap!(ta->aliased)->canonical))

        if rd == &null || !isa<ClassDecl>(rd) {
            return &null
        }

        return self._rep(rd)
    }

    /// A construction (`Base(5)`), never a base initializer: that form
    /// names the constructor through `::` and is a chain step.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        if n->ctor_decl != &null {
            self._check(n->ctor_decl, n->range, &null, true)
        } else if init_is_implicit_construction(&self._tu, n) {
            self._check_default(n->type_, n->range)
        }

        return true
    }

    // An operator expression is a call of the member operator X selected,
    // reached through its left (or only) operand, as `a.op+(b)` would be.
    // A free operator found by ADL is no member: nothing to check here.

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if n->is_poisoned() || n->resolved_op == &null || n->op_via_free {
            return true
        }

        self._check(n->resolved_op, n->op_token.range, self._type_of(n->lhs))
        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n->is_poisoned() || n->resolved_op == &null || n->op_via_free {
            return true
        }

        self._check(n->resolved_op, n->op_token.range, self._type_of(n->lhs))
        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->is_poisoned() || n->resolved_op == &null || n->op_via_free {
            return true
        }

        self._check(
            n->resolved_op,
            n->op_token.range,
            self._type_of(n->operand),
        )

        return true
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        if n->is_poisoned() || n->resolved_op == &null || n->op_via_free {
            return true
        }

        self._check(n->resolved_op, n->range, self._type_of(n->base))
        return true
    }

    /// `x as T` through a conversion operator of x's class, or a
    /// converting constructor of T's: a construction like any other.
    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        if n->resolved_op != &null && !n->op_via_free {
            self._check(n->resolved_op, n->range, self._type_of(n->operand))
        }

        if n->resolved_ctor != &null {
            self._check(n->resolved_ctor, n->range, &null, true)
        }

        return true
    }

    /// An expression converted implicitly through an `@implicit op as`
    /// (SemaContext::implicit_convs) calls it as `x as T` would, so a
    /// `priv` one is refused outside its reach here too.
    fn visit_expr(self, n: *Expr) -> bool {
        if n->is_poisoned() {
            return true
        }

        self._note_type(n->type_)
        var conv: *FunctionDecl? = self.sc->implicit_conv_of(n)
        if conv == &null {
            return true
        }

        self._check(conv, n->range, n->type_)
        return true
    }

    priv fn _type_of(self, e: *Expr?) -> *Type? {
        return if (e != &null) => (e->type_) else => &null
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        self._check_omitted(n)
        if n->is_poisoned() || n->type_ == &null {
            return true
        }

        var *rd? = self._tu.record_decl(canon_unqual(n->type_))
        if rd == &null {
            return true
        }

        var *body? = self.sc->record_body(canon_unqual(n->type_))
        if body == &null {
            body = decl_pattern(rd)
        }

        var fields = decl_fields(body)
        var *fctx? = NameLookup::ctx_of(body)
        if fctx == &null {
            return true
        }

        var names: llvm::StringMap<u64>
        fields_by_name(fields, unwrap!(fctx), &names)
        for var i: usize = 0; i < n->fields.size(); ++i {
            var *fi = n->fields.get(i)
            if is_null_addr(fi) {
                continue
            }

            var want = self.sc->ctx->get_spelling(fi->name)
            var it   = names.find(kairo::sref(want))
            if it != names.end() {
                self._check(fields[it->second as usize], fi->range, &null)
            }
        }

        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        self._check_omitted(n)
        return true
    }

    /// The parts that the braces `n` leave out are built from nothing
    priv fn _check_omitted(self, n: *Expr) {
        if n->is_poisoned() || n->type_ == &null {
            return
        }

        var runs = DefaultRuns()
        Substitution(self.sc).add_brace_runs(n, &runs)
        self._check_runs(&runs, n->range)
    }

    fn visit_chain_type(self, n: *ChainType) -> bool {
        if n->is_poisoned() {
            return true
        }

        // The first segment is a bare type name: in this file, or folded by
        // an import, whose file's visibility it keeps. Only the top-level
        // rule: a member type named bare is in its class's own scope.
        if n->segments.size() > 0 {
            var *s0 = n->segments.get(0)
            if !is_null_addr(s0)
                && s0->resolved_decl != &null
                && self._owner(unwrap!(s0->resolved_decl)) == &null {
                self._check(s0->resolved_decl, s0->range, &null)
            }
        }

        for var i: usize = 1; i < n->segments.size(); ++i {
            var *seg = n->segments.get(i)
            if is_null_addr(seg) || seg->resolved_decl == &null {
                continue
            }

            var *prev = n->segments.get(i - 1)
            var *via? = if (!is_null_addr(prev)) => (self._named_record(
                            prev->resolved_decl,
                        ))
                        else => &null
            self._check(seg->resolved_decl, seg->range, &null, false, via)
        }

        return true
    }

    /// # the rule

    /// Report `d` used at `at` when the use site may not see it; `through`
    /// is the type it was reached through (inheritance visibility, and the
    /// object a subclass reaches a `prot` member through), or null.
    /// `construction`: `d` is the constructor a construction selected.
    /// `via`: the record a `::` path names `d` through (`Der` in
    /// `Der::make()`), or null. It is judged for inheritance visibility
    /// only: a path through a type reaches no object, so the `prot`
    /// own-object rule never reads it.
    priv fn _check(self,
                   d_in:         *Decl?,
                   at:           SourceRange,
                   through:      *Type?,
                   construction: bool = false,
                   via:          *Decl? = null) {
        var *d? = d_in
        if d == &null || d->is_implicit || d->is_poisoned() {
            return
        }

        if decl_is_imported(d) {
            // a `priv` edge to a C++ base hides it, which the backend judges
            if self._through_record(through, via) != &null {
                self._reached()
            }

            return
        }

        var *owner? = self._owner(d)
        if owner == &null {
            self._check_top(d, at)
            return
        }

        if decl_is_imported(owner) {
            return
        }

        if !self._hidden(d, owner) {
            self._check_edges(d, owner, at, through, via)
            return
        }

        self._reached()
        var v   = self._effective(d, owner)
        var why = self._may_see(d, owner, v, through, construction)
        if why != 0 {
            if why == 2 {
                self._report_prot_object(d, owner, at, through)
            } else if why == 3 {
                self._report_prot_ctor(d, owner, at)
            } else {
                self._report(d, owner, v, at)
            }

            return
        }

        self._check_edges(d, owner, at, through, via)
    }

    /// Whether the use site may see a member of `owner` at visibility `v`
    /// whose home is `d`'s file: 0 it may; 1 it is outside the member's
    /// reach; 2 a subclass reaches an instance `prot` member through an
    /// object that is not of its own class; 3 a subclass builds a
    /// standalone object through a `prot` constructor.
    priv fn _may_see(self,
                     d:            *Decl,
                     owner:        *Decl,
                     v:            VisibilityKind,
                     through:      *Type?,
                     construction: bool) -> u8 {
        var *home? = self._home(d, owner)
        if home == &null || home == self._here() {
            return 0
        }

        var users = self._use_classes()
        for var i: usize = 0; i < users.size(); ++i {
            if users[i] == owner {
                return 0
            }
        }

        if v != VisibilityKind::Protected {
            return 1
        }

        // A file of the module: `prot` is emitted `public:` there
        // (InterfaceEmitter::_cxx_vis), so no C++ corner applies.
        if same_module(home, self._here()) {
            return 0
        }

        var why: u8 = 1
        for var i: usize = 0; i < users.size(); ++i {
            var seen: [*Decl]
            if !self._derives(users[i], owner, &seen, 0) {
                continue
            }

            // [class.protected]: the C++ a subclass is emitted as reaches
            // the base's protected constructor only from its own
            // mem-initializer, and an instance member only through its own
            // kind of object. Kairo's rule is C++'s here, or the emitted
            // `protected:` refuses what this pass admitted.
            if construction && self._is_ctor(d) {
                why = 3
                continue
            }

            if !self._prot_object_ok(d, users[i], through) {
                why = 2
                continue
            }

            return 0
        }

        return why
    }

    /// `d` is reached by subclass `user` through a `through` that C++
    /// lets it reach a protected member by: a static member, a nested type
    /// or a constructor named by `::` need no object; an instance member
    /// needs one whose class is `user` or derives from it.
    priv fn _prot_object_ok(self, d: *Decl, user: *Decl, through: *Type?) -> bool {
        if through == &null || !self._is_instance_member(d) {
            return true
        }

        var *rd? = self._tu.record_decl(
            canon_unqual(self._tu.as_value(self._strip(through))),
        )

        if rd == &null {
            return true
        }

        var *from? = self._rep(rd)
        if from == &null || from == user {
            return true
        }

        var seen: [*Decl]
        return self._derives(from, user, &seen, 0)
    }

    priv fn _is_instance_member(self, d: *Decl) -> bool {
        if isa<FieldDecl>(d) {
            return !cast<FieldDecl>(d)->is_static()
        }

        if isa<FunctionDecl>(d) {
            var *f = cast<FunctionDecl>(d)
            return f->is_method() && !self._is_ctor(d)
        }

        return false
    }

    priv fn _is_ctor(self, d: *Decl) -> bool {
        if (!isa<FunctionDecl>(d)) || cast<FunctionDecl>(d)->is_operator {
            return false
        }

        var *dc? = d->semantic_dc
        return dc != &null
            && dc->owner_decl() != &null
            && self._name(d) == self._tu.decl_name(dc->owner_decl())
    }

    /// The record (or extension target) `d` is a member of, as a pattern
    /// representative; null for anything that is not a member.
    priv fn _owner(self, d: *Decl) -> *Decl? {
        if d->semantic_dc == &null {
            return &null
        }

        var *dc? = d->semantic_dc
        var *od? = unwrap!(dc)->owner_decl()
        if od == &null {
            return &null
        }

        if unwrap!(dc)->dc_kind == DeclContextKind::Extension {
            var *ext? = dyn_cast<ExtensionDecl>(od)
            if ext == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
                return &null
            }

            var *rd? = self._tu.record_decl(
                canon_unqual(unwrap!(ext->target)->canonical),
            )

            if rd == &null {
                return &null
            }

            return self._rep(rd)
        }

        if isa<ClassDecl>(od) || isa<StructDecl>(od) || isa<UnionDecl>(od) || isa<EnumDecl>(od) {
            return self._rep(od)
        }

        return &null
    }

    /// `d`'s own visibility, the default applied (AST/VisibilityFacts.k):
    /// `priv`, or `prot` in a module; under the old rule a class's
    /// variables `priv` and everything else `pub`.
    priv fn _effective(self, d: *Decl, owner: *Decl?) -> VisibilityKind {
        var v = self._written(d)
        if v != VisibilityKind::None {
            return v
        }

        var *home? = if (owner != &null) => (self._home(d, owner)) else => &null
        return default_visibility_of(d, home)
    }

    /// `d`, a member of `owner`, is no `pub` one
    priv fn _hidden(self, d: *Decl, owner: *Decl?) -> bool {
        var v = self._effective(d, owner)
        return v == VisibilityKind::Private || v == VisibilityKind::Protected
    }

    /// The keyword `d`'s redeclaration chain wrote, or None.
    priv fn _written(self, d: *Decl) -> VisibilityKind {
        return unwrap!(visibility_decl(d))->visibility
    }

    /// # top-level declarations

    /// A function, variable, type or `module` block declared at a file's
    /// top level (or in a `module` block in it), reached from another file:
    /// through a module (`geo::area`), or by a bare type name an import
    /// folded. `priv` is its file's, `prot` its module's. A block is a step
    /// of the path (`cache` in `pa::cache::f`): a `pub` member doesn't lift
    /// it, so a hidden block refuses the path there.
    priv fn _check_top(self, d_in: *Decl, at: SourceRange) {
        var *d? = self._rep(d_in)
        if d == &null {
            d = d_in
        }

        if !(isa<FunctionDecl>(d)
            || isa<ModuleDecl>(d)
            || isa<VariableDecl>(d)
            || isa<ClassDecl>(d)
            || isa<StructDecl>(d)
            || isa<UnionDecl>(d)
            || isa<EnumDecl>(d)
            || isa<InterfaceDecl>(d)
            || isa<TypeAliasDecl>(d)) {
            return
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return
        }

        if dc->dc_kind != DeclContextKind::TranslationUnit
            && dc->dc_kind != DeclContextKind::Module {
            return
        }

        var *home? = NameLookup::tu_of(dc)
        if home == &null || home == self._here() || home->is_foreign {
            return
        }

        var v = self._written(d)
        if v == VisibilityKind::None {
            v = default_visibility_of(d, home)
        }

        if v != VisibilityKind::Private && v != VisibilityKind::Protected {
            return
        }

        if v == VisibilityKind::Protected && same_module(home, self._here()) {
            return
        }

        if self._quiet {
            self._refused = true
            return
        }

        var nm   = self._tu.decl_name(d)
        var word = if (v == VisibilityKind::Private) => ("private") else => "protected"
        var msg  = f"'{nm}' is private to its file"
        if v == VisibilityKind::Protected {
            msg = if (tu_module_dir(
                      home,
                  ).is_empty()) => (f"'{nm}' is protected, and its file is in no module, so it is visible only in its file")
                  else => f"'{nm}' is protected to its module"
        }

        if isa<ModuleDecl>(d) {
            msg.push_string(", so nothing in it is accessible here")
        }

        var b = self.sc->diag->report(DiagID::SC242E, at.start, msg.copy())
        b.first(at, "not accessible here")
        var tok_r   = self._name_range(d)
        var written = d->visibility_range()
        if written.is_valid() {
            b.note(
                DiagCode(DiagID::SC242N),
                tok_r.start,
                f"'{nm}' is declared {word} here",
            )->child_first(tok_r)
        } else {
            b.note(
                DiagCode(DiagID::SC242N),
                tok_r.start,
                f"'{nm}' is {word} by default: {self._default_why(home)}",
            )->child_first(tok_r)
        }

        self._pub_fix(&b, d, nm)
        self._no_module_warning(&b, v, home, at, nm)
        self._emit(&b)
    }

    /// Why an unmarked declaration of `home` is what it is.
    priv fn _default_why(self, home: *TranslationUnit) -> string {
        if tu_module_dir(home).is_empty() {
            return "a declaration with no visibility keyword is 'priv' when its file has no module.k above it"
        }

        return "a declaration with no visibility keyword is 'prot', visible in the files of its module (the directory of the nearest module.k)"
    }

    /// SC272W, chained to a refusal: `v` is `prot` and its file is in no
    /// module, so the use failed only for want of a module.k.
    priv fn _no_module_warning(self,
                               b:        *DiagBuilder,
                               v:        VisibilityKind,
                               home:     *TranslationUnit?,
                               at:       SourceRange,
                               const nm: string) {
        if v != VisibilityKind::Protected || !tu_module_dir(home).is_empty() {
            return
        }

        b->warning(
            DiagCode(DiagID::SC272W),
            at.start,
            f"'{nm}' is 'prot', but its file has no module.k above it, so it is shared with no other file; add a module.k to the directory that should share it",
        )->child_first(at)
    }

    /// The file `d`'s visibility is relative to: its class's, read off the
    /// pattern (an instance's members are minted wherever it is used), or
    /// an extension's own.
    priv fn _home(self, d: *Decl, owner: *Decl) -> *TranslationUnit? {
        var *dc? = d->semantic_dc
        if unwrap!(dc)->dc_kind == DeclContextKind::Extension {
            return NameLookup::tu_of(dc)
        }

        return NameLookup::tu_of(NameLookup::context_of(owner))
    }

    /// `d` reaches `base` through `derives` edges, by pattern entity.
    priv fn _derives(self, d: *Decl?, base: *Decl?, seen: *[*Decl], depth: u32) -> bool {
        if d == &null || depth > DERIVES_WALK_DEPTH_MAX || !isa<ClassDecl>(d) {
            return false
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == d {
                return false
            }
        }

        seen->push(d)
        var *cd = cast<ClassDecl>(d)
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *bd? = self._edge_rep(cd->derives_list.get(i))

            if bd == &null {
                continue
            }

            if bd == base {
                return true
            }

            if self._derives(bd, base, seen, depth + 1) {
                return true
            }
        }

        return false
    }

    priv fn _edge_rep(self, e: *InheritEdge?) -> *Decl? {
        if e == &null || is_null_addr(e->base) || e->base->canonical == &null {
            return &null
        }

        var *r? = dyn_cast_if_present<RecordType>(
            canon_unqual(e->base->canonical),
        )

        if r == &null || r->decl == &null {
            // A base that is a type parameter stands for the class its
            // bound names: the members a path through it reaches are that
            // class's.
            var pds = self._tu.param_edge_decls(&null, e)
            return if (pds.size() > 0) => (self._rep(pds[0])) else => &null
        }

        return self._rep(r->decl)
    }

    /// # inheritance visibility

    /// A member of `owner` reached through a record that derives it with a
    /// `priv` or `prot` edge on the way: the edge's class is the member's
    /// home for this use, at the edge's visibility. The record is the one
    /// `through` is a value of, or `via` for a member named through a
    /// type (a static, a nested type, an enumerator): one rule for both.
    priv fn _check_edges(self,
                         d:       *Decl,
                         owner:   *Decl,
                         at:      SourceRange,
                         through: *Type?,
                         via:     *Decl?) {
        var *from? = self._through_record(through, via)
        if from == &null || from == owner {
            return
        }

        var seen: [*Decl]
        var path: [DerivesStep]
        if !self._path(from, owner, &path, &seen, 0) {
            return
        }

        var priv_edge = VisibilityKind::Private as u8
        var prot_edge = VisibilityKind::Protected as u8
        for var i: usize = 0; i < path.size(); ++i {
            var *e? = path[i].edge
            var ev  = unwrap!(e)->visibility
            if ev != priv_edge && ev != prot_edge { // none and pub are public.
                continue
            }

            self._reached()
            var *holder? = path[i].holder
            var users    = self._use_classes()
            var *htu?    = NameLookup::tu_of(NameLookup::context_of(holder))
            var ok = htu == self._here() || ev == prot_edge && same_module(htu, self._here())
            for var k: usize = 0; k < users.size() && !ok; ++k {
                if users[k] == holder {
                    ok = true
                }

                var s2: [*Decl]
                if ev == prot_edge && self._derives(users[k], holder, &s2, 0) {
                    ok = true
                }
            }

            if ok {
                continue
            }

            if self._quiet {
                self._refused = true
                return
            }

            var nm   = self._name(d)
            var hn   = self._tu.decl_name(holder)
            var bn   = self._tu.decl_name(owner)
            var word = if (ev == priv_edge) => ("private") else => "protected"
            var kw   = if (ev == priv_edge) => ("priv") else => "prot"
            var b = self.sc->diag->report(
                DiagID::SC242E,
                at.start,
                f"'{nm}' is inaccessible through '{hn}': '{hn}' derives '{bn}' as {word}",
            )

            b.first(at, "not accessible here")
            b.note(
                DiagCode(DiagID::SC242N),
                unwrap!(e)->range.start,
                f"'{hn}' declares its base '{bn}' '{kw}' here, so the members of '{bn}' are {word} to '{hn}' and its file",
            )->child_first(e->range)
            self._emit(&b)
            return
        }
    }

    /// The Kairo record a member is reached through: the one `through` is a
    /// value of, else `via`; null for a C++ one
    priv fn _through_record(self, through: *Type?, via: *Decl?) -> *Decl? {
        var *from? = via
        if through != &null {
            var *rd? = self._tu.record_decl(
                canon_unqual(self._tu.as_value(self._strip(through))),
            )

            if rd != &null {
                from = self._rep(rd)
            }
        }

        return if (decl_is_imported(from)) => (&null) else => from
    }

    priv fn _strip(self, t: *Type?) -> *Type? {
        var *c? = canon_unqual(t)
        var *p? = self._tu.pointee(c)
        if p != &null {
            c = canon_unqual(p)
        }

        var *n? = self._tu.nullable_inner(c)
        if n != &null {
            c = canon_unqual(n)
        }

        p = self._tu.pointee(c)
        if p != &null {
            c = canon_unqual(p)
        }

        return c
    }

    /// One `derives` path from `d` up to `base`: the edges, and for each
    /// the class that wrote it.
    priv fn _path(self,
                  d:     *Decl?,
                  base:  *Decl,
                  path:  *[DerivesStep],
                  seen:  *[*Decl],
                  depth: u32) -> bool {
        if d == &null || depth > DERIVES_WALK_DEPTH_MAX || !isa<ClassDecl>(d) {
            return false
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == d {
                return false
            }
        }

        seen->push(d)
        var *cd = cast<ClassDecl>(d)
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e   = cd->derives_list.get(i)
            var *bd? = self._edge_rep(e)
            if bd == &null {
                continue
            }

            path->push(DerivesStep(e, unwrap!(d)))
            if bd == base {
                return true
            }

            // Through a base that is a type parameter, a member an argument
            // declares (a class deriving the bound) is reached by the same
            // edge as the bound's own.
            var below: [*Decl]
            if self._tu.param_edge(e) != &null && self._derives(base, bd, &below, 0) {
                return true
            }

            if self._path(bd, base, path, seen, depth + 1) {
                return true
            }

            path->pop()
        }

        return false
    }

    /// # the diagnostic

    /// SC242E's message for member `d` of `owner` being `v`: what a refused
    /// use is told, and what a near miss of a hidden member is told instead
    /// of "did you mean" (NameSuggest).
    priv fn _refusal_message(self, d: *Decl, owner: *Decl, v: VisibilityKind) -> string {
        var nm   = self._name(d)
        var on   = self._tu.decl_name(owner)
        var word = if (v == VisibilityKind::Private) => ("private") else => "protected"
        var kind = self._kind_word(d)
        if kind == "constructor" {
            return f"this constructor of '{on}' is {word}"
        }

        return f"{kind} '{nm}' of '{on}' is {word}"
    }

    /// The SC242E message for member `d` when it is `priv` or `prot`, else
    /// "": a member a file other than its type's may not name, by the
    /// file-and-module half of the rule (a derived class's `prot` access is
    /// not asked).
    pub fn hidden_member_message(self, d: *Decl, from: *TranslationUnit?) -> string {
        var *owner? = self._owner(d)
        if owner == &null || decl_is_imported(owner) {
            return ""
        }

        var v = self._effective(d, owner)
        if v != VisibilityKind::Private && v != VisibilityKind::Protected {
            return ""
        }

        var *home? = self._home(d, owner)
        if v == VisibilityKind::Private && home == from {
            return ""
        }

        if v == VisibilityKind::Protected && same_module(home, from) {
            return ""
        }

        return self._refusal_message(d, owner, v)
    }

    priv fn _report(self, d: *Decl, owner: *Decl, v: VisibilityKind, at: SourceRange) {
        if self._quiet {
            self._refused = true
            return
        }

        var nm   = self._name(d)
        var on   = self._tu.decl_name(owner)
        var word = if (v == VisibilityKind::Private) => ("private") else => "protected"
        var msg  = self._refusal_message(d, owner, v)

        var b = self.sc->diag->report(DiagID::SC242E, at.start, msg.copy())
        b.first(at, "not accessible here")
        // The declaration a keyword is, or would be, written on: the
        // in-class one for a member defined out of line.
        var *r? = visibility_decl(d)

        var *home?    = self._home(d, owner)
        var in_module = !tu_module_dir(home).is_empty()
        var why       = f"accessible only in the file that declares '{on}'"
        if v == VisibilityKind::Protected {
            why = f"accessible only in the file that declares '{on}' and in classes that derive from it"
            if in_module {
                why = f"accessible only in the module of the file that declares '{on}' and in classes that derive from it"
            }
        }

        var written = unwrap!(r)->visibility_range()
        var tok_r   = self._name_range(r)
        if written.is_valid() {
            b.note(
                DiagCode(DiagID::SC242N),
                tok_r.start,
                f"'{nm}' is declared {word} here: {why}",
            )->child_first(tok_r)
            b.fix(written, "pub", f"make '{nm}' public")
        } else {
            // The old rule's one default, kept word for word where the new
            // rule agrees (a class's variable outside a module).
            var *odc? = d->semantic_dc
            var class_var = odc != &null
                && odc->owner_decl() != &null
                && isa_and_present<ClassDecl>(odc->owner_decl())
                && (isa<FieldDecl>(d) || isa<VariableDecl>(d))
            var dflt = "a variable of a class is 'priv' unless marked"
            if !class_var || in_module {
                dflt = if (in_module) => ("a member with no visibility keyword is 'prot' in a module")
                       else => "a member with no visibility keyword is 'priv' when its file has no module.k above it"
            }

            b.note(
                DiagCode(DiagID::SC242N),
                tok_r.start,
                f"'{nm}' is {word} by default ({dflt}): {why}",
            )->child_first(tok_r)
            b.insert(unwrap!(r)->range.start, "pub ", f"make '{nm}' public")
        }

        self._extension_note(&b, v, home, owner, nm, on)
        self._no_module_warning(&b, v, home, at, nm)
        self._emit(&b)
    }

    /// The `extend` block the use site's innermost function is a member
    /// of, or null when the use is not in one.
    priv fn _use_extension(self) -> *ExtensionDecl? {
        if self._fns.size() == 0 {
            return &null
        }

        var *dc?       = self._fns[self._fns.size() - 1]->semantic_dc
        var depth: u32 = 0
        while dc != &null && depth < 64 {
            depth += 1
            if dc->dc_kind == DeclContextKind::Extension {
                return dyn_cast_if_present<ExtensionDecl>(dc->owner_decl())
            }

            dc = dc->dc_parent
        }

        return &null
    }

    /// A refused `prot` use inside an `extend` of a class deriving from the
    /// member's class: the extension is outside code, not a class
    /// deriving from it, so subclass reach does not apply, and the one way
    /// in is the module of the file that declares the member. Says so and
    /// names that module's root, because the error alone reads as if the
    /// extended class's own access should have carried.
    priv fn _extension_note(self,
                            b:        *DiagBuilder,
                            v:        VisibilityKind,
                            home:     *TranslationUnit?,
                            owner:    *Decl,
                            const nm: string,
                            const on: string) {
        if v != VisibilityKind::Protected {
            return
        }

        var *ext? = self._use_extension()
        if ext == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
            return
        }

        var *rd? = self._tu.record_decl(canon_unqual(unwrap!(ext->target)->canonical))

        var *tgt?         = if (rd != &null) => (self._rep(rd)) else => &null
        var seen: [*Decl]
        if tgt == &null || tgt == owner || !self._derives(tgt, owner, &seen, 0) {
            return
        }

        var tn    = self._tu.decl_name(tgt)
        var dir   = tu_module_dir(home)
        var reach = f"the file that declares '{on}', which has no module.k above it"
        if !dir.is_empty() {
            reach = f"a file of the module '{on}' is declared in, rooted at '{dir}' (the directory of its module.k)"
        }

        b->note(
            ext->range.start,
            f"an 'extend' of '{tn}' is not a class deriving from '{on}', so it does not get '{on}'s 'prot' members through '{tn}': it can use '{nm}' only from {reach}",
        )
    }

    /// A subclass reached an instance `prot` member through an object that
    /// is not of its own kind (`b->hits` with `b: *Base`, or a sibling).
    priv fn _report_prot_object(self, d: *Decl, owner: *Decl, at: SourceRange, through: *Type?) {
        if self._quiet {
            self._refused = true
            return
        }

        var nm    = self._name(d)
        var on    = self._tu.decl_name(owner)
        var kind  = self._kind_word(d)
        var ts    = self._tu.str(self._tu.as_value(self._strip(through)))
        var un    = "the class it is used in"
        var users = self._use_classes()
        for var i: usize = 0; i < users.size(); ++i {
            var seen: [*Decl]
            if self._derives(users[i], owner, &seen, 0) {
                un = f"'{self._tu.decl_name(users[i])}'"
                break
            }
        }

        var b = self.sc->diag->report(
            DiagID::SC242E,
            at.start,
            f"protected {kind} '{nm}' of '{on}' is reached here through a '{ts}', not through {un} or a class deriving from it",
        )

        b.first(at, "not accessible through this object")
        var *r?   = visibility_decl(d)
        var tok_r = self._name_range(r)
        b.note(
            DiagCode(DiagID::SC242N),
            tok_r.start,
            f"'{nm}' is protected: outside the file that declares '{on}', a class deriving from it reaches it only through an object of its own class (as C++ does, [class.protected])",
        )->child_first(tok_r)
        self._pub_fix(&b, unwrap!(r), nm)
        self._emit(&b)
    }

    /// A subclass built a standalone object through a `prot` constructor.
    priv fn _report_prot_ctor(self, d: *Decl, owner: *Decl, at: SourceRange) {
        if self._quiet {
            self._refused = true
            return
        }

        var on = self._tu.decl_name(owner)
        var b = self.sc->diag->report(
            DiagID::SC242E,
            at.start,
            f"this constructor of '{on}' is protected: a class deriving from '{on}' calls it only as a base initializer, not to build a separate '{on}'",
        )

        b.first(at, "not accessible here")
        var *r?   = visibility_decl(d)
        var tok_r = self._name_range(r)
        b.note(
            DiagCode(DiagID::SC242N),
            tok_r.start,
            f"declared protected here: outside the file that declares '{on}', a subclass calls it only as '{on}::{on}(self, ...)' at the start of its own constructor",
        )->child_first(tok_r)
        self._pub_fix(&b, unwrap!(r), on)
        self._emit(&b)
    }

    /// The fix-it every refusal offers: make the member `pub`.
    priv fn _pub_fix(self, b: *DiagBuilder, r: *Decl, const nm: string) {
        var written = r->visibility_range()
        if written.is_valid() {
            b->fix(written, "pub", f"make '{nm}' public")
        } else {
            b->insert(r->range.start, "pub ", f"make '{nm}' public")
        }
    }

    priv fn _kind_word(self, d: *Decl) -> string {
        if isa<FieldDecl>(d) {
            return if (cast<FieldDecl>(d)->is_static()) => ("static member") else => "field"
        }

        if isa<VariableDecl>(d) {
            return "static member"
        }

        if isa<FunctionDecl>(d) {
            if cast<FunctionDecl>(d)->is_operator {
                return "operator"
            }

            if self._is_ctor(d) {
                return "constructor"
            }

            return "method"
        }

        return "type"
    }

    /// A member's name as the user wrote it: `op +` for an operator, whose
    /// name token is not an identifier.
    priv fn _name(self, d: *Decl) -> string {
        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null || !f->is_operator {
            return self._tu.decl_name(d)
        }

        var *ctx? = NameLookup::ctx_of(d)
        var s     = "op "
        for var i: usize = 0; i < f->op_token.size(); ++i {
            s += unwrap!(ctx)->get_spelling(f->op_token[i])
        }

        return s
    }

    /// Where a member's name is written, for the note: an operator's symbol.
    priv fn _name_range(self, d: *Decl?) -> SourceRange {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f != &null && f->is_operator && f->op_token.size() > 0 {
            return f->op_token[0].range
        }

        return decl_name_tok(d).range
    }
}
