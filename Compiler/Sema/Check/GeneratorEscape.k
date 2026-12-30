/// --- The Kairo Project ----------------- Sema/Check/GeneratorEscape.k --- ///
///
/// A generator, or a closure that captures by pointer, kept past the life
/// of what it borrows.
///
///   \detail
///     A generator's suspended body keeps references to `self` and to its
///     `@inout`, `@move` and by-reference `const` arguments after the call
///     that made it returns (functions-generators.mdx, Generator lifetimes).
///     A `for` over the call keeps them alive for the loop; a generator value
///     kept longer reads them after they are destroyed. This pass reports one
///     that visibly is:
///
///       over a temporary (`make().gen()`, `L().gen()`), and it initializes
///         a variable, is assigned, or is returned: the temporary dies at
///         the end of its statement;
///       over a local or a by-value parameter, and it is returned, stored
///         to a static, stored through a parameter, or stored to a variable
///         declared outside the local's block;
///       handed to a call that stores it past the call (ParamEscapes): over
///         a temporary, unless it is stored into a temporary that dies with
///         it; over a local, when it is stored to a static or into an
///         object that outlives the local's block.
///
///     "Over" is direct only: the call of a generator, a local holding one
///     (initialized or assigned from such a call or from another such
///     local), or the call of a generator handed such a value as a plain
///     argument, which its frame then owns. A call's result is followed
///     through the callee's summary (ParamEscapes): a function that returns
///     a generator over such an argument, a view of a vector or an array the
///     argument owns (`make().view()`), or the value of a parameter, passes
///     the argument's borrow on, so a slice or another value kept from such a
///     call is judged like a generator. A temporary also stands behind a slice argument made from a slice
///     literal, a temporary array or a temporary vector, and behind the
///     receiver of a method found through a conversion (`v.windows(2)` on
///     a vector runs on the `[T;]` view, a temporary). Otherwise a value
///     handed into a call is not followed. A pointer ends the walk: a
///     generator over `p->x` or `(*p).x` borrows a pointee whose life is
///     not known here, and so does one over a `const` or reference
///     parameter of the walked function.
///
///     A plain address of a local or a by-value parameter (`return &n`,
///     `return const &s.n`), and a vector or an array that lands as a
///     slice (`return v`), borrow it too. Either is often stored and taken
///     back in one function, so it is reported only where nothing can undo
///     it: returned, itself or held by a local untouched since, or left in
///     a container that outlives it (PendingStore). So is a range of a string
///     (`s[6..11]`, a view of the bytes of `s`) that lands in a string, when
///     `s` is known to own its bytes: a by-value parameter, or a local built
///     by `+`, an f-string or `.copy()`, or written since. A string another
///     call returned may be a view of what outlives this function, and is not
///     followed. Assigning to such a string a view of itself (`s = s[2..]`,
///     `s = s.trim()`) frees the bytes first, and is reported too. The string
///     is judged as it stood before the assignment, and may own its bytes when
///     it does on any path to it, a loop's earlier rounds included.
///     A plain read or write of a number (`n += 1`, `*p = 1`, `p->n`) touches
///     nothing: no code runs that could undo the store. A `finally` counts
///     at the end of its block, when it assigns the pointer or gives either
///     side away as writable.
///
///     A range of a vector or an array that is a temporary, and a range,
///     `trim`, `view` or another view of a temporary string, die with the
///     statement: such a view kept past it is reported wherever a generator
///     over a temporary is. A temporary string counts when it is known to own
///     its bytes (ParamEscapes::makes_text), since one that is a view itself
///     leaves nothing behind.
///
///     A closure that captures a local or a by-value parameter by pointer
///     (`|*x|`, `|const *x|`, `|*|`, as ClosureCaptures decided) borrows it
///     the same way, so the rules above report it when it leaves the
///     local's block (closures.mdx, Tether and Lifetime Safety). A copy
///     of a local brings what that local borrows; `self`, a static, and a name an enclosing closure already
///     holds as a pointer borrow nothing here. A closure's body is judged as
///     a function of its own: what the enclosing function declares is not its
///     to destroy.
///
///   Phase: CHECK (after ExprTyper: reads resolved callees, `is_generator`
///          and `arg_map`; after ClosureCaptures: reads each closure's
///          `held`; before every lowering, so it sees only what the user
///          wrote)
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
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
    decl_is_ctor,
    decl_is_imported,
    decl_is_instance,
    decl_name_tok,
    decl_type_owner,
    is_global_storage,
    param_may_write,
}
import AST::ExprFacts::{
    is_temporary,
    strip_place,
    value_arms_of,
}
import AST::LangItems::WellKnownType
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
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    FunctionDecl,
    InheritEdge,
    ParamDecl,
    StorageClass,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    CallExpr,
    CaptureMode,
    ClosureExpr,
    CxxNewExpr,
    DeleteExpr,
    IfExpr,
    InitField,
    ListLiteralExpr,
    MatchExpr,
    NamedInitializerExpr,
    SubscriptExpr,
    TryCatchExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::Patterns::BindingPattern
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    BreakStmt,
    CompoundStmt,
    ConditionalStmt,
    ContinueStmt,
    DeclStmt,
    FinallyStmt,
    IndexedForStmt,
    LoopStmt,
    MatchStmt,
    RangedForStmt,
    ReturnStmt,
    TryCatchStmt,
    WhileLoopStmt,
}
import AST::Node::Types::FunctionPointerType
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::BaseInit::{
    base_init_builds,
    base_init_ctor_of,
    base_init_ctors,
    base_init_rep,
}
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::Check::ControlFlowAnalysis::FallThrough
import Sema::Check::Init::init_is_implicit_construction
import Sema::Check::ParamEscape::{
    ParamEscapes,
    ParamFlow,
    SINK_NONE,
    SINK_STATIC,
    call_param_arg,
    called_fn,
    param_borrows,
    param_by_ref,
    range_base,
    self_index,
}
import Sema::Check::ScopePlace::{
    BlockLocal,
    PlaceHome,
    PlaceRoot,
    PlaceRules,
    address_operand,
    atomic_stored,
    end_block_locals,
    local_index,
    own_copy,
    place_home,
    place_root_decl,
    pointee_home,
    store_outlives,
}
import Sema::Check::ValueSlot::ValueSlot
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    bind_temp_edit,
    written_range,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What a generator value borrows that dies first: a temporary (`temp`),
/// or else what dies with the block at depth `origin`; nothing when
/// neither. `at` is the borrowed expression, where the note goes; `made`
/// is the type a receiver converts to when the temporary is that
/// conversion's result.
struct GenBorrow {
    pub var temp:   bool   = false
    pub var origin: u32    = 0
    pub var at:     *Expr? = null
    pub var made:   *Type? = null
    /// The range or view method that reads the temporary, when one does.
    pub var view: *Expr? = null
    /// A plain address or a view. It is often stored and put back within
    /// one function, so only a `return` and a container's keep report it.
    pub var soft: bool = false
    /// Held in a record literal's field, which a later store can replace.
    pub var in_literal: bool = false
    /// A closure holds it by copy, not as a pointer capture.
    pub var copied: bool = false
    /// The temporary is a default's: the default's range, and where its
    /// argument is left out. Invalid for any other borrow.
    pub var dflt: SourceRange = SourceRange::invalid()
    pub var left: SourceRange = SourceRange::invalid()
}

/// What GeneratorEscapeCheck::_default_view answered for a default used as a
/// `to`: a generic function's is asked about once for each type.
struct JudgedDefault {
    pub var to: *Type?      = null
    pub var at: SourceRange = SourceRange::invalid()
}

/// A view of a local that a container outliving it took (`out.push(v)`):
/// an error once the local's block ends, unless the local or the
/// container is used again before that, which may take the view out (_plain
/// says which uses cannot).
struct PendingStore {
    pub var at:   *Expr?    = null
    pub var ty:   *Type?    = null
    pub var what: string    = ""
    pub var held: GenBorrow = GenBorrow {}
    pub var into: *Decl?    = null
    /// What is stored, for the message, when neither `at` nor `ty` says.
    pub var kind: string = ""
}

/// The root of the plain place being walked (_plain), and the calls and `&`
/// around that place: a name deeper than that is in an index's own call.
struct PlainRoot {
    pub var decl:  *Decl? = null
    pub var reach: u32    = 0
}

/// A string local or by-value parameter that may hold bytes of its own,
/// which die with it: one that is a literal or a view of another's text on
/// every path is not listed. `got` is the expression that gave it them, for
/// a note; null for a parameter, which arrives with them.
struct TextOwner {
    pub var decl: *Decl? = null
    pub var got:  *Expr? = null
}

/// The strings that code run again, a loop's body, leaves with bytes of their
/// own: a line meets what a later one wrote in the round before. A block
/// that leaves the loop does not come round.
class TextGains derives RecursiveASTVisitor<TextGains> {
    pub var  found:  [TextOwner]
    priv var _check: *GeneratorEscapeCheck
    priv var _depth: u32                   = 0

    fn TextGains(self, check: *GeneratorEscapeCheck) {
        self._check = check
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if is_null_addr(n) || self._depth > 0 && !self._check->comes_round(n) {
            return n
        }

        self._depth += 1
        var *out = RecursiveASTVisitor<TextGains>::traverse_compound_stmt(
            self,
            n,
        )

        self._depth -= 1
        return out
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        return false
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        var *d? = self._check->named_local(n->lhs)
        if d != &null && self._check->gives_text(n) {
            own_text(&self.found, TextOwner { decl: d, got: n })
        } else if self._depth == 1 && n->op_token.kind == TokenKind::OpEqual {
            // Every round ends with the string a literal or a view again.
            drop_text(&self.found, d)
        }

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *d? = self._check->named_local(self._check->_esc.written_text(n))
        if d != &null {
            own_text(&self.found, TextOwner { decl: d, got: n })
        }

        return true
    }
}

/// The index of `d` in `owners`, owners.size() when it is none of them.
fn text_index(const owners: [TextOwner], d: *Decl?) -> usize {
    for var i: usize = 0; i < owners.size(); ++i {
        if owners[i].decl == d {
            return i
        }
    }

    return owners.size()
}

fn own_text(@inout owners: [TextOwner], const o: TextOwner) {
    if text_index(owners, o.decl) == owners.size() {
        owners.push(o)
    }
}

fn drop_text(@inout owners: [TextOwner], d: *Decl?) {
    var i = text_index(owners, d)
    if i < owners.size() {
        owners.swap_remove(i)
    }
}

/// One function ReleaseWalk went into, and whether its `self` was the dying
/// object or a local.
struct ReleaseSeen {
    pub var f:   *FunctionDecl
    pub var own: bool
}

/// Whether a destructor may take back a borrow of its object that a static
/// holds. It may when it, or a function it runs, names a global that can hold
/// one, stores outside the object, destroys something else with a destructor
/// of its own, or runs a body that is not followed.
class ReleaseWalk derives RecursiveASTVisitor<ReleaseWalk> {
    priv var _tu:   TypeUtil
    priv var _seen: [ReleaseSeen]
    /// `self` of the walked body dies with the object: a store in it
    /// releases nothing.
    priv var _own:   bool = true
    priv var _found: bool = false

    fn ReleaseWalk(self, sc: *SemaContext) {
        self._tu = TypeUtil(sc)
    }

    fn may_release(self, dtor: *FunctionDecl) -> bool {
        self._enter(dtor, true)
        return self._found
    }

    priv fn _hit(self) {
        self._found = true
        self.stop   = true
    }

    priv fn _enter(self, f: *FunctionDecl, own: bool) {
        for var i: usize = 0; i < self._seen.size(); ++i {
            if self._seen[i].f == f && self._seen[i].own == own {
                return
            }
        }

        // shortcut: past 64 functions the answer is "may", raise it when a real destructor needs more
        if self._seen.size() >= 64 || !ParamEscapes::followed(f) {
            self._hit()
            return
        }

        self._seen.push(ReleaseSeen { f: f, own: own })
        var s_own = self._own
        self._own = own
        if f->body_block != &null {
            self.dyn()->traverse_block(unwrap!(f->body_block))
        } else {
            self.dyn()->dispatch_expr(f->body_expr)
        }

        self._own = s_own
    }

    /// Place `e` is storage of the dying object, of a local, or of a global:
    /// _global judges whether that one can hold a borrow.
    priv fn _inside(self, e: *Expr?) -> bool {
        var none: [*Decl?] = []
        var r              = place_home(&self._tu, e, none, PlaceRules {})
        var *p?            = dyn_cast_if_present<ParamDecl>(r.decl)
        return !r.via_pointer
            && !r.borrowed
            && (r.home == PlaceHome::Inner
                || r.home == PlaceHome::Static
                || (self._own && p != &null && p->is_self))
    }

    /// A value of type `t` runs a destructor when it dies.
    priv fn _dies(self, t: *Type?) {
        if ValueSlot::user_dtor(self._tu.record_decl(self._tu.object_of(t))) != &null {
            self._hit()
        }
    }

    /// `d` is a global that can hold a borrow: anything but a number.
    priv fn _global(self, d: *Decl?) {
        var *v?        = dyn_cast_if_present<VariableDecl>(d)
        var *f?        = dyn_cast_if_present<FieldDecl>(d)
        var t:  *Type? = null
        if v != &null && is_global_storage(v) {
            t = v->type_
            var *vi? = v->init
            if t == &null && vi != &null {
                t = vi->type_
            }
        } else if f != &null && f->storage == StorageClass::Static {
            t = f->type_
        } else {
            return
        }

        if !isa_and_present<BuiltinType>(self._tu.object_of(t)) {
            self._hit()
        }
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        self._global(n->resolved_decl)
        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        for var i: usize = 0; i < n->steps.size(); ++i {
            self._global(n->steps.get(i)->resolved_decl)
        }

        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        var *vi? = n->init
        self._dies(n->type_)
        if vi != &null {
            self._dies(vi->type_)
        }

        return true
    }

    fn visit_delete_expr(self, n: *DeleteExpr) -> bool {
        self._hit()
        return false
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if !self._inside(n->lhs) {
            self._hit()
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        var k = n->op_token.kind
        if (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus)
            && !self._inside(n->operand) {
            self._hit()
        }

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *f? = called_fn(n)
        if f == &null {
            self._hit()
            return false
        }

        self._dies(n->type_)
        var recv  = false
        var *obj? = call_param_arg(n, f, self_index(f), &recv)
        var *ch?  = dyn_cast_if_present<ChainExpr>(obj)
        var own   = recv && self._own
        if recv && ch != &null && ch->steps.size() > 0 {
            var *last = ch->steps.get(ch->steps.size() - 1)
            own = ch->steps.size() == 1
                && last->access_kind == ChainExpr::AccessKind::Dot
                && last->hop_type == &null
                && self._inside(ch->base)
        }

        self._enter(f, own)
        return true
    }
}

/// Which fields of its `self` the body of a constructor or an `op finally` may
/// use: those it names, and any when it uses `self` for anything but a field
/// or a base's initializer.
class SelfFieldUse derives RecursiveASTVisitor<SelfFieldUse> {
    priv var _named: {usize}         ///< the addresses of the fields
    priv var _calls: bool    = false
    priv var _selfs: usize   = 0
    priv var _plain: usize   = 0

    fn may_use(const self, field: *Decl) -> bool {
        return self._calls || self._selfs > self._plain || (field as usize) in self._named
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(n->resolved_decl)
        if p != &null && p->is_self {
            self._selfs += 1
        }

        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(n->base)
        var *p? = if (id != &null) => (dyn_cast_if_present<ParamDecl>(
                      id->resolved_decl,
                  ))
                  else => &null
        if p != &null && p->is_self && n->steps.size() > 0 {
            var *to? = n->steps.get(0)->resolved_decl
            if isa_and_present<FieldDecl>(to) {
                self._plain += 1
                self._named.insert(unwrap!(to) as usize)
            }
        }

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if base_init_ctor_of(n) != &null {
            self._plain += 1
        }

        // A method called with no `self.` runs on this object.
        var *f? = called_fn(n)
        if n->ctor_decl == &null
            && f != &null
            && !isa<ChainExpr>(n->callee)
            && self_index(f) < f->params.size() {
            self._calls = true
        }

        return true
    }
}

pub class GeneratorEscapeCheck derives RecursiveASTVisitor<GeneratorEscapeCheck> {
    pub var  sc:   *SemaContext
    priv var _tu:  TypeUtil
    pub var  _esc: ParamEscapes
    /// The functions walked, summarized for other files once all are.
    priv var _walked: [*FunctionDecl]

    /// Block nesting inside the current function body (the body is 1; 0
    /// outside any function).
    priv var _depth: u32 = 0
    /// The current function's locals, in declaration order; a local's
    /// origin is the depth whose end kills what the generator it holds
    /// borrows. A block's locals die with it.
    priv var _locals: [BlockLocal]
    /// No local of _locals below this index is weak: a use scans from here.
    priv var _weak_from: usize = 0
    /// The current function's declared return type; null when inferred.
    priv var _ret: *Type? = null
    /// The current function, the one around it inside a closure; null
    /// outside any.
    priv var _fn: *FunctionDecl? = null
    /// The parameters of the function or closure whose body is walked.
    priv var _params: FrozenList<*ParamDecl>
    /// The views of the current function's locals still in a container.
    priv var _pending: [PendingStore]
    /// The strings of the current function that may own their bytes here, and
    /// at each `break` out of the loops around here, the innermost last.
    priv var _owners: [TextOwner]
    priv var _breaks: [[TextOwner]]
    /// The variables the `finally` blocks met so far write (_final_write),
    /// each with the depth of the block its `finally` runs at the end of; that
    /// one's depth while it is walked, 0 outside.
    priv var _finals:   [BlockLocal]
    priv var _final_of: u32          = 0
    /// Whether the current function has a string of its own to follow.
    priv var _has_text: bool        = false
    priv var _ft:       FallThrough
    /// Calls and `&` operands around the expression being walked: code they
    /// run may reach what is named there.
    priv var _reach: u32 = 0
    /// The `&` operands among those.
    priv var _lent:       u32       = 0
    priv var _plain_root: PlainRoot = PlainRoot {}
    /// The variable of the C-style `for` whose header is walked. What its
    /// initializer borrows from a temporary lives until the loop ends.
    priv var _for_init: *Decl? = null
    /// The parameters whose defaults are being judged (_default_view).
    priv var _judging: [*ParamDecl]
    /// The least index of _judging whose default was reached again in what is
    /// being judged, and so left out of it.
    priv var _reached: usize = usize::MAX
    /// The defaults judged, by the address of the parameter.
    priv var _judged: {usize: [JudgedDefault]}
    /// The records whose parts are being built (_built_parts).
    priv var _building: [*Decl]
    /// The variable or static with no initializer being built, else empty
    /// (_built_unset).
    priv var _unset: string
    /// The read that makes its default an error, else invalid (report_read).
    priv var _read: SourceRange = SourceRange::invalid()
    /// _waits asks: nothing is reported, the defaults met that would be are
    /// counted, and whether one is out of reach of a later assignment.
    priv var _asking: bool  = false
    priv var _found:  usize = 0
    priv var _stays:  bool  = false

    fn GeneratorEscapeCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
        self._esc.bind(sc)
        self._ft = FallThrough(sc, false)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.sc->dead_defaults.clear()
        self.run(tu)
        for var i: usize = 0; i < self._walked.size(); ++i {
            self._esc.publish(self._walked[i])
        }
    }

    /// The local `v`, which SemaContext::dead_defaults lists, is read at
    /// `read` before a whole value is assigned to it.
    pub fn report_read(self, v: *VariableDecl, read: SourceRange) {
        self._read = read
        self._built_unset(v, self._canonical(v->type_), v->name.range)
        self._read = SourceRange::invalid()
    }

    /// # structure

    /// Each function starts clean: a local never crosses into a nested
    /// function's body, and comes back after it.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) || n->is_poisoned() {
            return false
        }

        self._walked.push(n)
        var *s_fn? = self._fn
        self._fn = n
        self._stamp_defaults(n)
        self._walk_body(n->params, n->return_type, n->body_block, n->body_expr)
        self._fn = s_fn
        return false
    }

    /// Each default of `f` that views a temporary it makes is noted on its
    /// parameter, in every link of the chain: a call in another module may be
    /// judged after the default's expression has moved into its function.
    priv fn _stamp_defaults(self, f: *FunctionDecl) {
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if p->default_val == &null {
                continue
            }

            var at = self._default_view(p, f, i, self._canonical(p->type_))
            if at.is_invalid() {
                continue
            }

            var links: [*Decl]
            NameLookup::collect_chain(f, &links)
            p->default_view = at
            for var k: usize = 0; k < links.size(); ++k {
                var *g? = dyn_cast_if_present<FunctionDecl>(links[k])
                if g != &null && i < g->params.size() {
                    g->params[i]->default_view = at
                }
            }
        }
    }

    priv fn _canonical(self, t: *Type?) -> *Type? {
        return if (t != &null) => (unwrap!(t)->canonical) else => &null
    }

    /// The range of `p`'s default, a default of parameter `i` of `f`, when it
    /// views a temporary it makes, else invalid: judged while `p` still holds
    /// the expression, else as _stamp_defaults noted it. The answer is kept: a
    /// default that calls another twice would double the work at each step of
    /// such a chain. A default that reaches itself through the calls it makes
    /// leaves itself out, so what is judged on the way is a part of its answer
    /// and is not kept.
    priv fn _default_view(self,
                          p:  *ParamDecl,
                          f:  *FunctionDecl,
                          i:  usize,
                          to: *Type?) -> SourceRange {
        // Null once the callee's module has lowered the expression into its
        // function, which it has done before an importer is checked.
        var *v? = p->default_val
        if v == &null {
            return p->default_view
        }

        var *kept? = self._judged.get(p as usize)
        if kept != &null {
            for const j in *kept {
                if j.to == to {
                    return j.at
                }
            }
        }

        var depth = self._judging.size()
        for var k: usize = 0; k < depth; ++k {
            if self._judging[k] == p {
                self._reached = if (k < self._reached) => k else => self._reached
                return SourceRange::invalid()
            }
        }

        var outer = self._reached
        self._reached = usize::MAX
        self._judging.push(p)
        var b = self._value_borrow(v, f, i, to)
        self._judging.pop()
        var at = if (b.temp) => (unwrap!(v)->range) else => SourceRange::invalid()
        if self._reached >= depth {
            self._judged[p as usize].push(JudgedDefault { to: to, at: at })
            self._reached = outer
        } else if outer < self._reached {
            self._reached = outer
        }

        return at
    }

    /// What parameter `i` of `f` borrows when it is left out at `left`: the
    /// temporary its default views.
    priv fn _default_borrow(self,
                            f:    *FunctionDecl,
                            i:    usize,
                            to:   *Type?,
                            left: SourceRange) -> GenBorrow {
        var *p? = self._tu.param_default(f, i)
        if p == &null {
            return GenBorrow {}
        }

        var at = self._default_view(unwrap!(p), f, i, to)
        if at.is_invalid() {
            return GenBorrow {}
        }

        return GenBorrow { temp: true, dflt: at, left: left }
    }

    /// # what no call names

    /// A constructor that leaves out a base call or a field takes that part's
    /// defaults, with no call to judge.
    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        if is_null_addr(n) || n->is_poisoned() || decl_is_instance(n) || decl_is_imported(n) {
            return true
        }

        var unset: [*FieldDecl]
        for var j: usize = 0; j < n->fields.size(); ++j {
            if Substitution(self.sc).built_from_nothing(n->fields[j]) {
                unset.push(n->fields[j])
            }
        }

        var defs: [*FunctionDecl]
        base_init_ctors(n, &defs)
        for var k: usize = 0; k < defs.size(); ++k {
            var at = defs[k]->name.range
            for var j: usize = 0; j < n->derives_list.size(); ++j {
                var *e = n->derives_list.get(j)
                if is_null_addr(e) || is_null_addr(e->base) {
                    continue
                }

                if !base_init_builds(defs[k], base_init_rep(&self._tu, e->base)) {
                    self._built_base(canon_unqual(e->base->canonical), e, at)
                }
            }

            if unset.is_empty() {
                continue
            }

            var seen = SelfFieldUse()
            seen.dispatch_decl(defs[k])
            for var j: usize = 0; j < unset.size(); ++j {
                if !seen.may_use(unset[j]) {
                    self._built_field(
                        self._canonical(unset[j]->type_),
                        unset[j],
                        at,
                    )
                }
            }
        }

        return true
    }

    /// A field's initializer is kept in the object, past its statement. A
    /// static with none is built from nothing.
    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        if is_null_addr(n) || n->storage == StorageClass::Eval {
            return true
        }

        if n->init == &null {
            if n->storage == StorageClass::Static && !n->is_poisoned() {
                self._built_unset(n, n->type_, n->name.range)
            }

            return true
        }

        var b = self._kept(n->init, n->type_)
        if b.temp {
            var fd: *Decl = n
            self._report(
                n->init,
                "initializes field '" + self._tu.decl_name(fd) + "'",
                b,
            )
        }

        return true
    }

    /// What building a `t` from nothing runs with no call naming it: its
    /// constructor callable with no arguments, or with none declared each base
    /// and each field with no initializer in turn, through arrays. A default
    /// such a constructor keeps that views a temporary is an error at `at`,
    /// where the object is built, with `says` noted at `part`, the innermost
    /// base or field on the way.
    priv fn _built(self,
                   t:          *Type?,
                   at:         SourceRange,
                   part:       SourceRange = SourceRange::invalid(),
                   const says: string      = "") {
        var *c?  = canon_unqual(self._canonical(t))
        var *el? = self._tu.element_of(c)
        if el != &null {
            self._built(el, at, part, says)
            return
        }

        var *rd? = self._tu.default_record(c)
        if rd == &null {
            return
        }

        var *dc? = self._tu.default_ctor_of(unwrap!(rd))
        if dc != &null {
            var n = self._found
            self._built_by(unwrap!(dc), at, part, says)
            // The default is somewhere in this object: any `op finally` that
            // destroying it runs may read it.
            if self._found != n
                && lifecycle_of(self.sc)->facts_of_type(c).dtor_code != LifecycleTri::No {
                self._stays = true
            }
        } else if !self._tu.declares_ctor(unwrap!(rd)) {
            self._built_parts(c, unwrap!(rd), at)
        }
    }

    /// The bases of `rd`, the body that serves the record type `of`, and its
    /// fields with no initializer: all of them, or those `braces` leave out.
    priv fn _built_parts(self, of: *Type?, rd: *Decl, at: SourceRange, braces: *Expr? = null) {
        // A record that holds itself by value is TypeCycleCheck's error.
        for var i: usize = 0; i < self._building.size(); ++i {
            if self._building[i] == rd {
                return
            }
        }

        self._building.push(rd)
        var bases = decl_bases(rd)
        for var i: usize = 0; i < bases.size(); ++i {
            var *e = bases.get(i)
            if !is_null_addr(e) {
                var n = self._found
                self._built_base(
                    Substitution(self.sc).base_through(of, e),
                    e,
                    at,
                )

                self._stays = self._stays || self._found != n && self._end_reads(rd)
            }
        }

        var fs: [*FieldDecl] = []
        if braces != &null {
            fs = Substitution(self.sc).omitted_fields(unwrap!(braces), rd)
        } else {
            var all = decl_fields(rd)
            for var i: usize = 0; i < all.size(); ++i {
                fs.push(all[i])
            }
        }

        for var i: usize = 0; i < fs.size(); ++i {
            if Substitution(self.sc).built_from_nothing(fs[i]) {
                var n = self._found
                self._built_field(
                    Substitution(self.sc).field_through(of, fs[i]),
                    fs[i],
                    at,
                )

                self._stays = self._stays || self._found != n && self._end_reads(rd, fs[i])
            }
        }

        self._building.swap_remove(self._building.size() - 1)
    }

    /// The `op finally` record `rd` writes, if any, may read its field `f`;
    /// with none given, what a base of it holds.
    priv fn _end_reads(self, rd: *Decl, f: *Decl? = null) -> bool {
        var *end? = ValueSlot::user_dtor(rd)
        if end == &null {
            return false
        }

        if f == &null || !ParamEscapes::followed(unwrap!(end)) {
            return true
        }

        var seen = SelfFieldUse()
        seen.dispatch_decl(unwrap!(end))
        return seen.may_use(unwrap!(f))
    }

    priv fn _built_base(self, t: *Type?, e: *InheritEdge, at: SourceRange) {
        var says = "base '" + self._tu.str(t) + "' is built here with no arguments"
        self._built(t, at, e->range, says)
    }

    priv fn _built_field(self, t: *Type?, f: *FieldDecl, at: SourceRange) {
        var fd: *Decl = f
        var says = "field '" + self._tu.decl_name(fd) + "' is built here with no arguments"
        self._built(t, at, f->range, says)
    }

    /// Constructor `dc` runs at `at` with every default, no call naming it.
    priv fn _built_by(self,
                      dc:         *FunctionDecl,
                      at:         SourceRange,
                      part:       SourceRange,
                      const says: string) {
        for var i: usize = 0; i < dc->params.size(); ++i {
            var fl = self._esc.flow(dc, i)
            if fl.sink == SINK_NONE && !fl.held_val {
                continue
            }

            var pd: *Decl = dc->params[i]
            var why       = says.copy()
            if !why.is_empty() {
                why += ", and its default '" + self._tu.decl_name(pd) + "' is a view of a temporary"
            }

            var *to? = self._canonical(dc->params[i]->type_)
            var b    = self._default_borrow(dc, i, to, at)
            if b.temp && self._asking {
                // Kept anywhere but in the object, or with the object's own
                // address in a static, it can be read past any assignment.
                var me = self_index(dc)
                self._found += 1
                self._stays = self._stays
                    || fl.sink_via
                    || fl.sink != SINK_NONE && fl.sink != me as i32
                    || self._esc.flow(dc, me).obj_static
            } else if b.temp {
                self._report_default(
                    &null,
                    self._stored_by(dc),
                    b,
                    to,
                    part,
                    why,
                )
            }
        }
    }

    /// A variable with no initializer is built from nothing.
    priv fn _built_variable(self, v: *VariableDecl) {
        if v->init != &null || v->is_poisoned() || v->type_ == &null {
            return
        }

        var *t? = self._canonical(v->type_)
        // A record whose own constructor defaults every argument is refused
        // here already (InitCheck, SC116E).
        var *rd? = self._tu.default_record(t)
        if rd != &null && self._tu.default_ctor_of(unwrap!(rd)) != &null {
            return
        }

        // A type with no default starts empty, or is SC179E: nothing runs.
        if !Substitution(self.sc).why_no_default_leaving_unset(t).is_empty() {
            return
        }

        // A static is read where the walk of one body does not see it.
        if !is_global_storage(v) && self._waits(t, v->name.range) {
            self.sc->dead_defaults.insert(v as usize as u64)
        } else {
            self._built_unset(v, t, v->name.range)
        }
    }

    /// A variable of type `t` built at `at` keeps a default that views a
    /// temporary, and only a read of the variable can meet it: the object
    /// alone holds it, and what ends the object, an assignment or the end of
    /// the scope, runs no `op finally` that may read it. A string that is a
    /// view frees nothing, and the containers read no element they destroy.
    /// Not for an array, whose elements no one assignment is known to replace.
    priv fn _waits(self, t: *Type?, at: SourceRange) -> bool {
        if self._tu.element_of(t) != &null {
            return false
        }

        self._asking = true
        self._found  = 0
        self._stays  = false
        self._built(t, at)
        self._asking = false
        return self._found > 0 && !self._stays
    }

    /// `d`, a variable or a static with no initializer, is built at `at`: the
    /// error says so, since nothing on the line looks like a construction.
    priv fn _built_unset(self, d: *Decl, t: *Type?, at: SourceRange) {
        self._unset = self._tu.decl_name(d)
        self._built(t, at)
        self._unset = ""
    }

    fn visit_decl_stmt(self, n: *DeclStmt) -> bool {
        var *v? = dyn_cast_if_present<VariableDecl>(n->decl)
        // One with static storage is asked where it is declared.
        if v != &null && !is_global_storage(v) {
            self._built_variable(unwrap!(v))
        }

        return true
    }

    /// Braces build each base and each field they leave out from nothing.
    priv fn _built_braces(self, e: *Expr) {
        if e->is_poisoned() || e->type_ == &null {
            return
        }

        var *rd? = self._tu.default_record(e->type_)
        // A class that declares a constructor has no braces (SC088E).
        if rd == &null || isa<ClassDecl>(rd) && self._tu.declares_ctor(unwrap!(rd)) {
            return
        }

        self._built_parts(e->type_, unwrap!(rd), e->range, e)
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        self._built_braces(n)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        self._built_braces(n)
        return true
    }

    /// A closure's body is its own function; the closure as a value is
    /// judged by what it captures (_captured).
    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        if !is_null_addr(n) && !n->is_poisoned() {
            for var i: usize = 0; i < n->held.size(); ++i {
                self._touched(n->held[i].decl)
            }

            self._walk_body(
                n->params,
                n->return_type,
                n->body_block,
                n->body_expr,
            )
        }

        return false
    }

    priv fn _walk_body(self,
                       params: FrozenList<*ParamDecl>,
                       ret:    *Type?,
                       block:  *CompoundStmt?,
                       value:  *Expr?) {
        var s_depth   = self._depth
        var s_locals  = move(self._locals)
        var *s_ret?   = self._ret
        var s_params  = self._params
        var s_pending = move(self._pending)
        var s_finals  = move(self._finals)
        var s_final   = self._final_of
        var s_owners  = move(self._owners)
        var s_breaks  = move(self._breaks)
        var s_text    = self._has_text
        var s_weak    = self._weak_from
        var s_reach   = self._reach
        var s_lent    = self._lent
        var s_plain   = self._plain_root
        self._weak_from  = 0
        self._reach      = 0
        self._lent       = 0
        self._plain_root = PlainRoot {}
        self._depth      = 0
        self._locals     = []
        self._pending    = []
        self._finals     = []
        self._final_of   = 0
        self._owners     = []
        self._breaks     = []
        self._has_text   = false
        self._ret        = ret
        self._params     = params
        // A by-value parameter can come to hold a borrow like any local.
        for var i: usize = 0; i < params.size(); ++i {
            var pd: *Decl = params[i]
            if self._own_param(pd) {
                self._locals.push(BlockLocal { decl: pd, depth: 1 })
                if self._owned_text_param(i) {
                    self._has_text = true
                    self._owners.push(TextOwner { decl: pd })
                }
            }
        }

        if block != &null {
            self.dyn()->traverse_block(unwrap!(block))
        } else if value != &null {
            // `= e` is `return e`.
            self.dyn()->dispatch_expr(value)
            self._check_return(value)
        }

        self._depth      = s_depth
        self._locals     = s_locals
        self._ret        = s_ret
        self._params     = s_params
        self._pending    = s_pending
        self._finals     = s_finals
        self._final_of   = s_final
        self._owners     = s_owners
        self._breaks     = s_breaks
        self._has_text   = s_text
        self._weak_from  = s_weak
        self._reach      = s_reach
        self._lent       = s_lent
        self._plain_root = s_plain
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if is_null_addr(n) {
            return n
        }

        self._depth += 1
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_compound_stmt(
            self,
            n,
        )

        self._end_pending()
        end_block_locals(&self._locals, self._depth)
        end_block_locals(&self._finals, self._depth)
        self._depth -= 1
        return out
    }

    /// What it writes is written at the end of the block around it, after
    /// every line of that block (_wait).
    fn traverse_finally_stmt(self, n: *FinallyStmt) -> *FinallyStmt {
        var was = self._final_of
        self._final_of = self._depth
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_finally_stmt(
            self,
            n,
        )

        self._final_of = was
        return out
    }

    /// Both branches of an `if` start from what held before it. A string
    /// that may own its bytes at the end of either may after the `if`.
    fn traverse_conditional_stmt(self, n: *ConditionalStmt) -> *ConditionalStmt {
        if is_null_addr(n) {
            return n
        }

        if !is_null_addr(n->cond) {
            self.dyn()->dispatch_expr(n->cond)
        }

        var was = self._owners.copy()
        self.dyn()->traverse_block(n->then_)
        var taken = move(self._owners)
        self._owners = was
        if n->else_ != &null {
            self.dyn()->dispatch_stmt(n->else_)
        }

        if taken.size() > 0 || self._owners.size() > 0 {
            self._meet(
                taken,
                self._ft.block_falls_through(n->then_),
                self._ft.falls_through(n->else_),
            )
        }

        return n
    }

    /// The arms of a `match`, as the branches of an `if`.
    fn traverse_match_stmt(self, n: *MatchStmt) -> *MatchStmt {
        if is_null_addr(n) || !self._has_text {
            return RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_match_stmt(
                self,
                n,
            )
        }

        if !is_null_addr(n->scrutinee) {
            self.dyn()->dispatch_expr(n->scrutinee)
        }

        var was               = self._owners.copy()
        var seen: [TextOwner] = []
        var open              = false
        for var i: usize = 0; i < n->cases.size(); ++i {
            var *mc = n->cases.get(i)
            self._owners = was.copy()
            self.dyn()->traverse_match_case(mc)
            var falls = if (mc->body != &null) => (self._ft.block_falls_through(
                            mc->body,
                        ))
                        else => !self._ft.diverges(mc->expression)
            self._meet(seen, open, falls)
            open = open || falls
            seen = self._owners.copy()
        }

        if !n->is_exhaustive {
            self._meet(was, true, open)
        }

        return n
    }

    /// A `catch` starts from what any line of the `try` may have left.
    fn traverse_try_catch_stmt(self, n: *TryCatchStmt) -> *TryCatchStmt {
        if is_null_addr(n) || !self._has_text {
            return RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_try_catch_stmt(
                self,
                n,
            )
        }

        var entry = self._owners.copy()
        self.dyn()->traverse_block(n->try_body)
        var seen = self._owners.copy()
        var open = self._ft.block_falls_through(n->try_body)
        self._add(&entry, self._gains(n->try_body))
        for var i: usize = 0; i < n->arms.size(); ++i {
            var *arm = n->arms.get(i)
            self._owners = entry.copy()
            if arm->filter != &null {
                self.dyn()->dispatch_type(arm->filter)
            }

            if arm->body != &null {
                self.dyn()->dispatch_stmt(unwrap!(arm->body))
            }

            var falls = self._ft.block_falls_through(arm->body)
            self._meet(seen, open, falls)
            open = open || falls
            seen = move(self._owners)
        }

        self._owners = seen
        return n
    }

    fn traverse_while_loop_stmt(self, n: *WhileLoopStmt) -> *WhileLoopStmt {
        if is_null_addr(n) {
            return n
        }

        var head = self._open_loop(n->body)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_while_loop_stmt(
            self,
            n,
        )

        self._close_loop(head, self._ft.is_true_literal(n->cond))
        return out
    }

    fn traverse_loop_stmt(self, n: *LoopStmt) -> *LoopStmt {
        if is_null_addr(n) {
            return n
        }

        var head = self._open_loop(n->body)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_loop_stmt(
            self,
            n,
        )

        self._close_loop(head, true)
        return out
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        if is_null_addr(n) {
            return n
        }

        for var i: usize = 0; i < n->bindings.size(); ++i {
            self._read_binder(n->bindings.get(i)->decl)
        }

        var head = self._open_loop(n->body)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_ranged_for_stmt(
            self,
            n,
        )

        self._close_loop(head, false)
        return out
    }

    fn traverse_indexed_for_stmt(self, n: *IndexedForStmt) -> *IndexedForStmt {
        if is_null_addr(n) {
            return n
        }

        // The variable and the temporaries of its initializer die with the
        // loop, not with the block around it.
        var *s_init? = self._for_init
        var *ds?     = dyn_cast_if_present<DeclStmt>(n->init)
        self._for_init = if (ds != &null) => (ds->decl) else => (&null)
        self._depth += 1
        var head = self._open_loop(n->body)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_indexed_for_stmt(
            self,
            n,
        )

        self._close_loop(
            head,
            is_null_addr(n->cond) || self._ft.is_true_literal(n->cond),
        )

        self._end_pending()
        end_block_locals(&self._locals, self._depth)
        self._depth -= 1
        self._for_init = s_init
        return out
    }

    // shortcut: a labelled `break` brings nothing to its loop's end, follow the label when that hides a view
    fn visit_break_stmt(self, n: *BreakStmt) -> bool {
        if !is_null_addr(n) && !n->has_label && self._breaks.size() > 0 {
            self._add(&self._breaks[self._breaks.size() - 1], self._owners)
        }

        return true
    }

    fn visit_binding_pattern(self, n: *BindingPattern) -> bool {
        self._read_binder(n->decl)
        return true
    }

    /// A pointer to a binder that holds its own value dangles as soon as the
    /// arm has given it, so the arm is reported, whatever takes the value.
    fn traverse_match_expr(self, n: *MatchExpr) -> *MatchExpr {
        var had = self._locals.size()
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_match_expr(
            self,
            n,
        )

        for var i: usize = 0; i < n->cases.size(); ++i {
            var *v? = n->cases.get(i)->expression
            var b   = self._kept(v, n->type_)
            if !b.temp && b.origin > self._depth {
                self._report(v, "is the value of the 'match'", b)
            }
        }

        while self._locals.size() > had {
            self._locals.pop()
        }

        return out
    }

    /// The one place that asks whether a binder holds its own value: it is
    /// then a local of the block it is bound for. Any other names the place it
    /// was matched on.
    // shortcut: a binder that copies any other value is not followed, add it when the check covers binders
    priv fn _read_binder(self, d: *Decl?) {
        var *vd? = dyn_cast_if_present<VariableDecl>(d)
        if vd != &null && vd->loaded {
            self._locals.push(BlockLocal { decl: d, depth: self._depth + 1 })
        }
    }

    /// Loop `body` is walked next, from what any round may start with: the
    /// strings that own their bytes there, which are also what the loop ends
    /// with when its condition does.
    priv fn _open_loop(self, body: *CompoundStmt) -> [TextOwner] {
        self._add(&self._owners, self._gains(body))
        self._breaks.push([])
        return self._owners.copy()
    }

    /// The loop opened with `head` is walked. An `endless` one ends only at
    /// a `break`.
    priv fn _close_loop(self, const head: [TextOwner], endless: bool) {
        var last = self._breaks.size() - 1
        self._owners = self._breaks[last].copy()
        self._breaks.pop()
        if !endless {
            self._add(&self._owners, head)
        }
    }

    priv fn _gains(self, body: *CompoundStmt) -> [TextOwner] {
        if !self._has_text || is_null_addr(body) {
            return []
        }

        var walk = TextGains(&self)
        walk.dispatch_stmt(body)
        return walk.found.copy()
    }

    /// Two paths meet: `at` held at the end of one, _owners at the end of
    /// the other. One that is not `open` left before its end.
    priv fn _meet(self, const at: [TextOwner], at_open: bool, open: bool) {
        if at_open && !open {
            self._owners = at.copy()
        } else if at_open {
            self._add(&self._owners, at)
        }
    }

    priv fn _add(self, @inout to: [TextOwner], const from: [TextOwner]) {
        for var i: usize = 0; i < from.size(); ++i {
            own_text(&to, from[i])
        }
    }

    /// Block `n` of a loop's body does not leave the loop.
    // shortcut: a `break` out of a loop inside the body counts as leaving it, count loops when that hides a view
    fn comes_round(self, n: *CompoundStmt) -> bool {
        return self._ft.block_falls_through(n)
            || n->body.size() > 0 && isa_and_present<ContinueStmt>(n->body[n->body.size() - 1])
    }

    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        if is_null_addr(n) {
            return n
        }

        var *out? = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_variable_decl(
            self,
            n,
        )

        if is_global_storage(n) {
            self._built_variable(n)
        }

        var d: *Decl = n
        var nm       = "'" + self._tu.decl_name(d) + "'"
        var b        = self._kept(n->init, n->type_)
        // What an `eval` views is a constant of the program.
        if n->storage == StorageClass::Eval && b.view != &null {
            b = GenBorrow {}
        }

        if self._depth == 0 || n->storage == StorageClass::Static || n->is_thread {
            if b.temp || (b.origin > 0 && !b.soft) {
                self._report(
                    n->init,
                    "initializes the static variable " + nm,
                    b,
                )
            }

            return out
        }

        if b.temp && d == self._for_init {
            b.temp   = false
            b.origin = self._depth
        }

        if b.temp {
            self._report(n->init, "initializes " + nm, b, &null, n->range.start)
            b = GenBorrow {}
        }

        if (b.soft || b.in_literal) && self._locals.size() < self._weak_from {
            self._weak_from = self._locals.size()
        }

        self._locals.push(
            BlockLocal {
                decl:   d,
                depth:  self._depth,
                origin: b.origin,
                src:    b.at,
                weak:   b.soft || b.in_literal,
            },
        )

        if self._owning_text(n->init) {
            self._owners.push(TextOwner { decl: d, got: n->init })
        }

        var *vt? = if (n->type_ != &null || n->init == &null) => (n->type_) else => unwrap!(n->init)->type_
        self._has_text = self._has_text || self._tu.is_string(self._slot(vt))

        return out
    }

    /// The call's own operands name the container and the local, so its
    /// stores wait until they are walked. A method that writes an atomic stores
    /// as an assignment does.
    fn traverse_call_expr(self, n: *CallExpr) -> *CallExpr {
        var *to? = &null as *Expr?
        var *v?  = &null as *Expr?
        if !is_null_addr(n) {
            v = atomic_stored(&self._tu, n, &to)
        }

        var why = ""
        var b = if (v != &null) => (self._judge_store(
                    unwrap!(to),
                    v,
                    n->range.start,
                    &why,
                ))
                else => (GenBorrow {})

        self._reach += 1
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_call_expr(
            self,
            n,
        )

        self._reach -= 1
        if v != &null {
            self._hold_store(unwrap!(to), v, b, why)
        } else if !is_null_addr(n) && !n->is_poisoned() {
            self._note_stores(n)
        }

        return out
    }

    /// A use of `n` ends what rests on nothing having touched it since: a
    /// weak tie of the local itself or to it, and a view waiting in or of it.
    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if is_null_addr(n) || n->resolved_decl == &null {
            return true
        }

        var in_plain = n->resolved_decl == self._plain_root.decl
            && self._reach == self._plain_root.reach
        if in_plain || self._plain(n) {
            return true
        }

        self._touched(n->resolved_decl)
        return true
    }

    fn traverse_unary_operator_expr(self, n: *UnaryOperatorExpr) -> *UnaryOperatorExpr {
        var taken = !is_null_addr(n) && address_operand(n) != &null
        if taken {
            self._reach += 1
            self._lent += 1
        }

        var was = self._enter_plain(n)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_unary_operator_expr(
            self,
            n,
        )

        self._plain_root = was
        if taken {
            self._reach -= 1
            self._lent -= 1
            if !n->const_addr {
                self._final_write(n->operand, true)
            }
        }

        return out
    }

    fn traverse_chain_expr(self, n: *ChainExpr) -> *ChainExpr {
        var was = self._enter_plain(n)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_chain_expr(
            self,
            n,
        )

        self._plain_root = was
        return out
    }

    fn traverse_subscript_expr(self, n: *SubscriptExpr) -> *SubscriptExpr {
        var was = self._enter_plain(n)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_subscript_expr(
            self,
            n,
        )

        self._plain_root = was
        return out
    }

    /// `e` is walked next: when it is a plain place, its root is named in it
    /// without being touched. Returns the root to put back after it.
    priv fn _enter_plain(self, e: *Expr) -> PlainRoot {
        var was = self._plain_root
        if !is_null_addr(e) && self._plain(e) {
            self._plain_root = PlainRoot { decl: place_root_decl(e), reach: self._reach }
        }

        return was
    }

    /// Place `e` is a number in its root's own storage, or one a pointer or a
    /// slice the root holds refers to, read or written with no call and no
    /// `&` around it: nothing runs that could take a borrow of the root back,
    /// or replace one the root holds. A call that is handed the number behind
    /// a local's pointer cannot reach that local either.
    priv fn _plain(self, e: *Expr) -> bool {
        if !self._number(e) {
            return false
        }

        return self._reach == 0
            || self._lent == 0
                && !self._esc.owned_part(e, true)
                && local_index(self._locals, place_root_decl(e)) < self._locals.size()
    }

    /// Place `e` is a number, in its root's own storage or behind a pointer or
    /// a slice on the way.
    priv fn _number(self, e: *Expr) -> bool {
        return isa_and_present<BuiltinType>(self._tu.object_of(e->type_))
            && self._esc.owned_part(e, true, true)
    }

    /// Assignment `n` is walked. One to a field of a union replaces what its
    /// other fields hold, a number written over an address too, so it touches
    /// the root where _plain would not.
    priv fn _written(self, n: *AssignOperatorExpr) {
        if is_null_addr(n) {
            return
        }

        self._final_write(n->lhs, false)

        var *e? = strip_place(n->lhs)
        while e != &null {
            if isa<SubscriptExpr>(e) {
                e = strip_place(cast<SubscriptExpr>(e)->base)
                continue
            }

            if !isa<ChainExpr>(e) {
                return
            }

            var *ch = cast<ChainExpr>(e)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                if isa_and_present<UnionDecl>(
                    decl_type_owner(ch->steps.get(i)->resolved_decl),
                ) {
                    self._touched(place_root_decl(ch))
                    self._final_root(place_root_decl(ch))
                    return
                }
            }

            e = strip_place(ch->base)
        }
    }

    /// Place `e` is assigned, or its address given away as writable
    /// (`lent`). A number there leads to no address, unless it is the variable
    /// whose own address was stored.
    priv fn _final_write(self, e_in: *Expr?, lent: bool) {
        var *e? = strip_place(e_in)
        if e != &null && (!self._number(unwrap!(e)) || lent && isa<NamedIdentExpr>(e)) {
            self._final_root(place_root_decl(e))
        }
    }

    /// Variable `d` is written, by the `finally` being walked if any.
    priv fn _final_root(self, d: *Decl?) {
        if self._final_of > 0 && d != &null {
            self._finals.push(BlockLocal { decl: d, depth: self._final_of })
        }
    }

    priv fn _touched(self, d: *Decl?) {
        var first = self._locals.size()
        for var i = self._weak_from; i < self._locals.size(); ++i {
            if self._locals[i].weak
                && (self._locals[i].decl == d || place_root_decl(self._locals[i].src) == d) {
                self._locals[i].origin = 0
                self._locals[i].weak   = false
            }

            if self._locals[i].weak && i < first {
                first = i
            }
        }

        self._weak_from = first

        var i: usize = 0
        while i < self._pending.size() {
            if self._pending[i].into == d || place_root_decl(self._pending[i].held.at) == d {
                self._pending.swap_remove(i)
            } else {
                i += 1
            }
        }
    }

    /// # the rules

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if !is_null_addr(n) {
            self._check_return(n->value)
        }

        return true
    }

    /// What `lhs = rhs` keeps. A plain address or a view is often stored and
    /// put back in one function, so it is kept only once both sides are
    /// walked, as a call's stores are: a use of either side there must not
    /// let go of it at once. Past the block it waits on _pending (`g = &n`
    /// into a static or an outer local); in the block it ties the local.
    fn traverse_assign_operator_expr(self, n: *AssignOperatorExpr) -> *AssignOperatorExpr {
        if is_null_addr(n) || n->op_token.kind != TokenKind::OpEqual {
            var *same = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_assign_operator_expr(
                self,
                n,
            )

            self._written(n)

            // `s += t` gives a view or a literal bytes of its own.
            if !is_null_addr(n) && self.gives_text(n) {
                self._own(n->lhs, n)
            }

            return same
        }

        // Judged as the target stands before the assignment.
        var freed = false
        var *to?  = self.named_local(n->lhs)
        var oi    = text_index(self._owners, to)
        if oi < self._owners.size() {
            var *view? = self._self_view(n->rhs, to)
            freed = view != &null
            if freed {
                self._report_freed(unwrap!(view), self._owners[oi])
            }
        }

        var why = ""
        var b   = self._judge_store(n->lhs, n->rhs, n->range.start, &why)
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_assign_operator_expr(
            self,
            n,
        )

        self._written(n)
        self._hold_store(n->lhs, n->rhs, b, why)

        // A reported target goes on owning, as with the copy the fix-it adds.
        if !freed {
            var owns = self._owning_text(n->rhs)
            drop_text(&self._owners, to)
            if owns {
                self._own(n->lhs, n->rhs)
            }
        }

        return out
    }

    /// What place `target` keeps of `value`, asked before either is walked;
    /// reported unless _hold_store decides it. `*why`: the store outlives it.
    priv fn _judge_store(self,
                         target: *Expr,
                         value:  *Expr?,
                         at:     SourceLocation,
                         why:    *string) -> GenBorrow {
        var b = self._kept(value, target->type_)
        // A plain address or a view held in the body's own copy of a by-value
        // parameter dies with that copy, as the body's locals do, unless the
        // copy's destructor can read it. A generator or a closure does not: a
        // part stored into the copy is not followed, so returning the copy
        // would take it out unreported.
        var none: [*Decl?] = []
        var into           = place_home(&self._tu, target, none, PlaceRules {})
        var dies_here = b.soft
            && b.origin == 1
            && self._held_by_copy(into)
            && !self._read_at_end(into.decl)
        if !b.temp && b.origin > 0 && !dies_here {
            var nm = self._borrowed_name(b)
            *why = store_outlives(
                &self._tu,
                self._locals,
                target,
                b.origin,
                nm,
                "the block of " + nm,
            )
        }

        if b.temp {
            self._report(value, "is assigned", b, &null, at)
        } else if b.origin > 0 && !b.soft {
            if *why != "" {
                self._report(value, *why, b)
            } else {
                // `g = l.gen()` into a local of l's own block (or deeper): g
                // holds a generator over l from here on.
                self._tie_lhs(target, b, b.in_literal)
            }
        }

        return b
    }

    /// The store _judge_store read is walked: nothing after it has touched what
    /// it keeps.
    priv fn _hold_store(self, target: *Expr, value: *Expr?, const b: GenBorrow, const why: string) {
        if b.temp || b.origin == 0 || !b.soft {
            return
        }

        if why != "" {
            self._wait(
                PendingStore {
                    at:   value,
                    what: why.copy(),
                    held: b,
                    into: place_root_decl(target),
                },
            )
        } else {
            self._tie_lhs(target, b, true)
        }
    }

    /// Assignment `n` leaves a string with bytes of its own: `s += t`
    /// always, `s = t` when `t` has them.
    fn gives_text(self, n: *AssignOperatorExpr) -> bool {
        return self._tu.is_string(self._slot(n->lhs->type_))
            && (n->op_token.kind != TokenKind::OpEqual || self._owning_text(n->rhs))
    }

    /// The local or by-value parameter `e_in` names whole; null when none.
    fn named_local(self, e_in: *Expr?) -> *Decl? {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null || !isa<NamedIdentExpr>(e) {
            return &null
        }

        var *d? = cast<NamedIdentExpr>(e)->resolved_decl
        return if (local_index(self._locals, d) < self._locals.size()) => (d) else => (&null)
    }

    /// The first view of local `d` that `e_in` may evaluate to: a range of
    /// it, a view method on it, a view of such a view, or a local tied to it
    /// as a view. Null when none is known; what a call returned is not.
    priv fn _self_view(self, e_in: *Expr?, d: *Decl?) -> *Expr? {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return &null
        }

        var arms: [*Expr?] = []
        if self._esc.text_arms(e, &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                var *v? = self._self_view(arms[i], d)
                if v != &null {
                    return v
                }
            }

            return &null
        }

        if isa<NamedIdentExpr>(e) {
            var *t? = cast<NamedIdentExpr>(e)->resolved_decl
            var i   = local_index(self._locals, t)
            var tied = t != d
                && text_index(self._owners, t) == self._owners.size()
                && i < self._locals.size()
                && self._locals[i].origin > 0
                && place_root_decl(self._locals[i].src) == d
            return if (tied) => (e) else => (&null)
        }

        var *of? = self._viewed(e)
        return if (self._is_or_views(of, d)) => (e) else => (&null)
    }

    /// What `e` reads in place: the `v` of a range `v[i..j]`, and the
    /// receiver of a string method that returns a view. Null for any other
    /// expression.
    priv fn _viewed(self, e: *Expr?) -> *Expr? {
        var *base? = range_base(e)
        return if (base != &null) => (base) else => self._esc.viewed_text(e)
    }

    /// `e_in` is local `d`, or a view of it.
    priv fn _is_or_views(self, e_in: *Expr?, d: *Decl?) -> bool {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        if isa<UnwrapExpr>(e) {
            return self._is_or_views(cast<UnwrapExpr>(e)->operand, d)
        }

        if isa<NamedIdentExpr>(e) && cast<NamedIdentExpr>(e)->resolved_decl == d {
            return true
        }

        return self._self_view(e, d) != &null
    }

    /// Assigning to `o` destroys its old value before `view`, which reads
    /// it, is stored.
    priv fn _report_freed(self, view: *Expr, const o: TextOwner) {
        var nm = self._tu.decl_name(o.decl)
        var what = if (isa<SubscriptExpr>(view)) => ("range") else => ("new value")
        var d = self.sc->diag->report(
            DiagID::SC484E,
            view->range.start,
            f"assigning to '{nm}' frees the bytes the {what} is a view of",
        )

        d.first(view->range)
        if o.got != &null {
            var at = unwrap!(o.got)->range
            d.note(at.start, f"'{nm}' gets bytes of its own here")->child_first(
                at,
            )
        } else {
            var at = decl_name_tok(o.decl).range
            if at.is_valid() {
                d.note(
                    at.start,
                    f"'{nm}' is taken by value, so it owns its bytes",
                )->child_first(at)
            }
        }

        // A `string?` has no `copy`.
        if self._tu.is_string(view->type_) {
            d.insert(
                view->range.end,
                ".copy()",
                "copy the bytes before the old value is destroyed",
            )
        }

        d.emit()
    }

    /// `lhs` is a local named whole: it holds `b` from here on (_tie).
    priv fn _tie_lhs(self, lhs_in: *Expr?, const b: GenBorrow, weak: bool) {
        var *lhs? = self._tu.strip_parens(lhs_in)
        if lhs != &null && isa<NamedIdentExpr>(lhs) {
            self._tie(cast<NamedIdentExpr>(lhs)->resolved_decl, b, weak)
        }
    }

    /// `target`, when it is a local named whole, holds bytes of its own from
    /// here on; `at` gave it them unless it had some.
    priv fn _own(self, target: *Expr?, at: *Expr) {
        var *d? = self.named_local(target)
        if d != &null {
            own_text(&self._owners, TextOwner { decl: d, got: at })
        }
    }

    /// Local `d` holds `b` from here on, unless what it holds dies first.
    /// `weak`: a later use of `d` may let go of it.
    priv fn _tie(self, d: *Decl?, const b: GenBorrow, weak: bool) {
        var i = local_index(self._locals, d)
        // `s = s[1..]` holds no other local's bytes.
        if i < self._locals.size()
            && self._locals[i].origin < b.origin
            && place_root_decl(b.at) != d {
            self._locals[i].origin = b.origin
            self._locals[i].src    = b.at
            self._locals[i].weak   = weak
            if weak && i < self._weak_from {
                self._weak_from = i
            }
        }
    }

    /// A value the callee stores past the call (ParamEscapes): one over a
    /// temporary dangles once the statement ends, unless the place it is
    /// stored into is itself a temporary that dies with it; one over a
    /// local dangles in a static, or in an object declared outside the
    /// local's block, once that block ends.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if init_is_implicit_construction(&self._tu, n) {
            self._built(n->type_, n->range)
        }

        var *f? = called_fn(n)
        if f == &null {
            for var i: usize = 0; self._esc.may_borrow(n->type_) && i < n->args.size(); ++i {
                self._keep_address(n->args[i])
            }

            return true
        }

        self._own(self._esc.written_text(n), n)

        // `pop()` in a method names no `self`.
        var si = self_index(f)
        if si < f->params.size() && !isa<ChainExpr>(n->callee) {
            var *own? = self._self_param()
            if own != &null {
                self._touched(own)
            }
        }

        var base_init = base_init_ctor_of(n) != &null
        for var i: usize = 0; i < f->params.size(); ++i {
            if self._final_of > 0 && param_may_write(f, f->params[i]) {
                var by_recv = false
                var *lent?  = call_param_arg(n, f, i, &by_recv)
                if by_recv {
                    self._final_root(self._object_root(lent, true))
                } else {
                    self._final_write(lent, true)
                }
            }

            var fl = self._esc.flow(f, i)
            if (fl.held_obj
                || fl.obj_static
                || fl.sink != SINK_NONE
                || !ParamEscapes::followed(f) && self._esc.may_borrow(n->type_))
                && param_borrows(f, i) {
                var recv  = false
                var *arg? = call_param_arg(n, f, i, &recv)
                self._keep_address(arg)
            }

            // What a base's constructor keeps in `self` it keeps in the
            // object being built, past this statement.
            var in_base = base_init && fl.sink == SINK_NONE && fl.held_val
            if fl.sink == SINK_NONE && !in_base {
                continue
            }

            var b = self._param_borrow(n, f, i, false)
            if !b.temp
                && (b.origin == 0
                    || b.soft
                    || (fl.sink != SINK_STATIC && !self._sink_outlives(n, f, fl, b.origin))) {
                continue
            }

            if fl.sink >= 0 && !fl.sink_via {
                var trecv = false
                var *tgt? = call_param_arg(n, f, fl.sink as usize, &trecv)
                if self._held(tgt, trecv).temp {
                    continue
                }
            }

            // Named by the parameter's type: a vector argument is stored as
            // the slice it converts to.
            self._report(
                self._stored_arg(n, f, i),
                self._stored_by(f),
                b,
                self._param_type(n, f, i),
            )
        }

        return true
    }

    /// The callee may keep the address of the variable `e` names, or of the one
    /// whose method `e` names.
    priv fn _keep_address(self, e: *Expr?) {
        var *x? = self._tu.strip_parens(e)
        var *c? = dyn_cast_if_present<ChainExpr>(x)
        if c != &null && c->steps.size() == 1 {
            x = self._tu.strip_parens(c->base)
        }

        if !isa_and_present<NamedIdentExpr>(x) {
            return
        }

        var *v? = dyn_cast_if_present<VariableDecl>(
            cast<NamedIdentExpr>(unwrap!(x))->resolved_decl,
        )

        if v != &null {
            v->address_kept = true
        }
    }

    /// The variable the object `arg` of a call (call_param_arg) is a place in.
    /// `keep(v)` in a method is called on the caller's own `self`.
    priv fn _object_root(self, arg: *Expr?, recv: bool) -> *Decl? {
        if recv && !isa_and_present<ChainExpr>(arg) {
            return self._self_param()
        }

        var *place? = address_operand(arg)
        return place_root_decl(if (place != &null) => (place) else => arg)
    }

    /// The walked body's `self`; null when it has none.
    priv fn _self_param(self) -> *Decl? {
        for var i: usize = 0; i < self._params.size(); ++i {
            if self._params[i]->is_self {
                return self._params[i]
            }
        }

        return &null
    }

    priv fn _stored_arg(self, n: *CallExpr, f: *FunctionDecl, i: usize) -> *Expr? {
        var recv     = false
        var *arg?    = call_param_arg(n, f, i, &recv)
        var *marked? = address_operand(arg)
        return if (marked != &null) => (marked) else => arg
    }

    priv fn _stored_by(self, f: *FunctionDecl) -> string {
        var fd: *Decl = f
        return "is stored by '" + self._tu.decl_name(fd) + "' past the call"
    }

    /// The views of a local that call `n` leaves in an object which outlives
    /// the local's block, onto _pending. A container of the walked body's own
    /// holds what it is handed, an address (`out.push(&v[0])`) as well.
    priv fn _note_stores(self, n: *CallExpr) {
        var *f? = called_fn(n)
        if f == &null {
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var fl = self._esc.flow(f, i)
            if fl.obj_static {
                self._kept_object(n, unwrap!(f), i)
            }

            if fl.sink < 0 || fl.sink_via {
                continue
            }

            var recv  = false
            var *arg? = call_param_arg(n, f, i, &recv)
            var *to?  = self._param_type(n, f, i)
            var b     = if (recv) => (GenBorrow {}) else => self._view(arg, to)
            var *addr? = if (!recv && !param_by_ref(f->params[i])) => (address_operand(
                             arg,
                         ))
                         else => &null
            if b.origin == 0 && addr != &null && !self._tu.is_unsafe_ptr(self._slot(to)) {
                b = self._address(unwrap!(arg), addr, false)
            }

            if b.origin == 0 {
                continue
            }

            var trecv   = false
            var *tgt?   = call_param_arg(n, f, fl.sink as usize, &trecv)
            var *place? = address_operand(tgt)
            var *at?    = if (place != &null) => (place) else => tgt
            var *into?  = self._object_root(tgt, trecv)
            if into == &null {
                continue
            }

            // A local container that dies no later than the local keeps the
            // view from here on: returned or stored, it takes the view along.
            // So does a by-value parameter, also when the store is an error at
            // the end of the body.
            var none: [*Decl?] = []
            var r        = place_home(&self._tu, at, none, PlaceRules {})
            var outlives = self._sink_outlives(n, f, fl, b.origin)
            if (!outlives || b.origin == 1)
                && (r.home == PlaceHome::Inner || self._own_param(r.decl))
                && !r.via_pointer {
                self._tie(into, b, true)
            }

            if !outlives {
                continue
            }

            // An address handed to an object that outlives this body is often
            // popped again through another name.
            if addr != &null || self._handed_on(into) {
                continue
            }

            self._wait(
                PendingStore {
                    at: arg,
                    ty: to,
                    what: self._stored_by(unwrap!(f)),
                    held: b,
                    into: into,
                },
            )
        }
    }

    /// `f` keeps a borrow of parameter `i`'s argument object in a static. One
    /// of a temporary dangles once the statement ends. One of a local waits
    /// on _pending, as a stored address does: the object used again
    /// (`a.leave()`) may take it back out, and so may its destructor
    /// (ReleaseWalk).
    priv fn _kept_object(self, n: *CallExpr, f: *FunctionDecl, i: usize) {
        var b = self._param_borrow(n, f, i, true)
        if !b.temp && b.origin == 0 || b.at == &null {
            return
        }

        var *at?   = self._stored_arg(n, f, i)
        var *obj?  = unwrap!(b.at)->type_
        var *dtor? = ValueSlot::user_dtor(self._tu.record_decl(obj))
        if dtor != &null {
            var walk = ReleaseWalk(self.sc)
            if walk.may_release(unwrap!(dtor)) {
                return
            }
        }

        if b.temp {
            self._report(
                at,
                self._stored_by(f),
                b,
                &null,
                SourceLocation::invalid(),
                "reference",
            )

            return
        }

        self._wait(
            PendingStore {
                at:   at,
                what: self._stored_by(f),
                held: b,
                into: place_root_decl(b.at),
                kind: "reference",
            },
        )
    }

    /// A live local was made from `d` (`var g = Restore(&out)`) or is a
    /// closure: its destructor or its call may undo a store into `d` with no
    /// use of `d` in sight.
    priv fn _handed_on(self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self._locals.size(); ++i {
            var *v? = dyn_cast_if_present<VariableDecl>(self._locals[i].decl)
            if v == &null {
                continue
            }

            var *made? = self._tu.strip_parens(v->init)
            if isa_and_present<ClosureExpr>(made) {
                return true
            }

            var *c? = dyn_cast_if_present<CallExpr>(made)
            if c == &null {
                continue
            }

            for var k: usize = 0; k < c->args.size(); ++k {
                var *a?     = c->args[k]
                var *place? = address_operand(a)
                if place_root_decl(if (place != &null) => (place) else => a) == d {
                    return true
                }
            }
        }

        return false
    }

    /// Store `p` is an error once the local's block ends, unless a `finally`
    /// that runs by then writes either side (_final_write). One that only
    /// reads them undoes nothing.
    /// shortcut: a `finally` that hands the pointer `c` itself to a call that
    /// puts `c->cur` back does not count, ask what the callee stores through
    /// it when that matters
    priv fn _wait(self, p: PendingStore) {
        var *from? = place_root_decl(p.held.at)
        for var i: usize = 0; i < self._finals.size(); ++i {
            var *d? = self._finals[i].decl
            if self._finals[i].depth >= p.held.origin && (d == p.into || d == from) {
                return
            }
        }

        self._pending.push(p)
    }

    /// The current block ends: each view of one of its locals still in a
    /// container dangles from here. A by-value parameter dies with the body.
    priv fn _end_pending(self) {
        var i: usize = 0
        while i < self._pending.size() {
            if self._pending[i].held.origin < self._depth {
                i += 1
                continue
            }

            self._report(
                self._pending[i].at,
                self._pending[i].what,
                self._pending[i].held,
                self._pending[i].ty,
                SourceLocation::invalid(),
                self._pending[i].kind,
            )

            self._pending.swap_remove(i)
        }
    }

    /// The object call `n` stores into (`fl.sink`, a parameter of `f`)
    /// outlives the block at depth `origin`.
    priv fn _sink_outlives(self,
                           n:        *CallExpr,
                           f:        *FunctionDecl,
                           const fl: ParamFlow,
                           origin:   u32) -> bool {
        var recv  = false
        var *tgt? = call_param_arg(n, f, fl.sink as usize, &recv)
        if tgt == &null {
            return false
        }

        if recv {
            // With no chain the call is on the caller's own `self`. A store
            // through a pointer the receiver holds lands somewhere unknown.
            var *ch? = dyn_cast_if_present<ChainExpr>(tgt)
            if ch == &null || ch->steps.size() == 0 {
                return !fl.sink_via
            }

            var *last = ch->steps.get(ch->steps.size() - 1)
            if fl.sink_via
                || last->access_kind == ChainExpr::AccessKind::ColonColon
                || last->hop_type != &null {
                return false
            }
        }

        var none:    [*Decl?] = []
        var *marked?          = address_operand(tgt)
        if marked != &null {
            tgt = marked
        } else if fl.sink_via {
            var h = pointee_home(&self._tu, tgt, none, PlaceRules {}).home
            return h == PlaceHome::Param || h == PlaceHome::Static
        }

        // A by-value parameter lives as long as the body's own block does,
        // but for its destructor, which runs after the locals are gone.
        var r = place_home(&self._tu, tgt, none, PlaceRules {})
        if self._held_by_copy(r) {
            return origin > 1 || self._read_at_end(r.decl)
        }

        return store_outlives(&self._tu, self._locals, tgt, origin, "", "") != ""
    }

    priv fn _check_return(self, value: *Expr?) {
        var b = self._kept(value, self._ret)
        // An element of a vector or a map the function destroys on the way out.
        var *place? = address_operand(value)
        if !b.temp
            && b.origin == 0
            && place != &null
            && !self._tu.is_unsafe_ptr(self._tu.strip_nullable(unwrap!(value)->type_))
            && self._esc.owned_part(place) {
            b = self._held(place, false)
        }

        if b.temp || b.origin > 0 {
            // A vector returned as a slice is named by the slice.
            var *slot? = self._slot(self._ret)
            var sliced = b.soft && self._tu.is_slice(slot)
            self._report(
                value,
                "is returned from the function",
                b,
                if (sliced) => (slot) else => &null,
            )
        }
    }

    /// # queries

    /// What `e` borrows when it lands in a slot of type `slot` (null: its
    /// own type). An owning slot (`[T]`, a scalar) takes a copy and borrows
    /// nothing; a string takes a range of another as the view it is.
    priv fn _kept(self, e: *Expr?, slot: *Type?) -> GenBorrow {
        var text = slot != &null && self._tu.is_string(self._slot(slot))
        if slot != &null && !text && !self._esc.may_borrow(slot, true) {
            return GenBorrow {}
        }

        // Every arm of an `if`, `match` or `try` lands in the slot: the one
        // that dies first.
        var *x?            = self._tu.strip_parens(e)
        var arms: [*Expr?] = []
        if x != &null && value_arms_of(unwrap!(x), &arms) {
            var out = GenBorrow {}
            for var i: usize = 0; i < arms.size(); ++i {
                out = self._shorter(out, self._kept(arms[i], slot))
            }

            return out
        }

        if text && (x == &null || !self._tu.is_string(self._slot(x->type_))) {
            return GenBorrow {}
        }

        // Of the rest only a local passes a string's borrow on: a string a
        // call returns is taken to be its own.
        var v = self._view(e, slot)
        if v.temp || v.origin > 0 || text && !isa_and_present<NamedIdentExpr>(x) {
            return v
        }

        return self._borrow(e)
    }

    /// Parameter `i` of the walked body is a by-value string of the function
    /// itself, which owns its argument. A closure's is left alone: it is
    /// mostly handed views (`words.map(|w| w[1..])`).
    priv fn _owned_text_param(self, i: usize) -> bool {
        var *f? = self._fn
        return f != &null
            && i < f->params.size()
            && f->params[i] == self._params[i]
            && self._tu.is_string(self._slot(self._params[i]->type_))
    }

    /// `e_in` is a string that holds bytes of its own: a local known to, what
    /// makes one (ParamEscapes::makes_text), or a branch with such an arm.
    priv fn _owning_text(self, e_in: *Expr?) -> bool {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null || !self._tu.is_string(self._slot(e->type_)) {
            return false
        }

        if isa<NamedIdentExpr>(e) {
            var *d? = cast<NamedIdentExpr>(e)->resolved_decl
            return text_index(self._owners, d) < self._owners.size()
        }

        var arms: [*Expr?] = []
        if self._esc.text_arms(e, &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                if self._owning_text(arms[i]) {
                    return true
                }
            }

            return false
        }

        return self._esc.makes_text(e)
    }

    /// What a slot declared `t` holds, its `?` aside. A declared type is as
    /// written, and the type queries answer only for its canonical one.
    priv fn _slot(self, t: *Type?) -> *Type? {
        return self._tu.strip_nullable(self._tu.object_of(t))
    }

    /// A vector or an array that lands as the slice `slot`, or a range of
    /// one (`v[i..j]`, a slice whatever slot takes it): a view of the local
    /// or by-value parameter it is, or is a part of. So is a range of a local
    /// string that owns its bytes. One of a temporary is a view of that
    /// (_temp_view).
    priv fn _view(self, e_in: *Expr?, slot: *Type?) -> GenBorrow {
        var *e? = self._tu.strip_parens(e_in)
        if self._lands(e, slot) {
            var t = self._temp_view(e, false)
            if t.temp {
                return t
            }
        }

        var *base? = range_base(e)
        var range  = base != &null
        if range {
            e = base
        }

        if e == &null
            || !e->is_lvalue()
            || !(range || self._tu.is_slice(self._slot(slot)))
            || !(self._tu.is_vector_like(e->type_)
                || self._tu.viewable_array(e->type_) != &null
                || range && isa<NamedIdentExpr>(e) && self._owning_text(e))
            || !self._esc.owned_part(e, true) {
            return GenBorrow {}
        }

        var b = self._held(e, false)
        b.soft = true
        return b
    }

    /// The view `e` stays one in a slot of type `slot` (null: its own type):
    /// a slice in a slice, a string in a string. Any other slot converts it.
    priv fn _lands(self, e: *Expr?, slot: *Type?) -> bool {
        if e == &null {
            return false
        }

        var *from? = self._slot(e->type_)
        var *to?   = if (slot == &null) => (from) else => self._slot(slot)
        return self._tu.is_string(from) && self._tu.is_string(to)
            || self._tu.is_slice(from) && self._tu.is_slice(to)
    }

    /// The temporary whose elements or bytes `e_in` views, through ranges and
    /// string views (_viewed) and either arm of a branch. `viewed`: one of
    /// them is around `e_in` already.
    priv fn _temp_view(self, e_in: *Expr?, viewed: bool) -> GenBorrow {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return GenBorrow {}
        }

        var out            = GenBorrow {}
        var arms: [*Expr?] = []
        if self._esc.text_arms(e, &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                out = self._shorter(out, self._temp_view(arms[i], viewed))
            }

            // What a view of a branch reads is the branch's result, not the
            // arm it came from.
            if out.temp && viewed && !isa<UnwrapExpr>(e) {
                out.at = e
            }

            return out
        }

        var *of? = self._viewed(e)
        if of != &null {
            out      = self._temp_view(of, true)
            out.view = e
        } else if !viewed || e->is_lvalue() {
            return out
        } else if self._owning_text(e) {
            out = GenBorrow { temp: true, at: e }
        } else if self._tu.is_slice(e->type_) {
            out = self._borrow(e)
        } else if self._tu.is_vector_like(e->type_) || self._tu.viewable_array(e->type_) != &null {
            out = self._held(e, false)
        }

        return if (out.temp) => (out) else => GenBorrow {}
    }

    /// `&x` or `const &x.f`: the local or by-value parameter it points
    /// into. An `unsafe` pointer is the programmer's to keep. `in_place`:
    /// an element of a vector is not followed, its buffer can outlive the
    /// variable.
    priv fn _address(self, e: *Expr, place: *Expr?, in_place: bool = true) -> GenBorrow {
        var none: [*Decl?] = []
        if self._tu.is_unsafe_ptr(self._tu.strip_nullable(e->type_))
            || !self._esc.owned_part(place, in_place)
            || (!in_place && place_home(&self._tu, place, none, PlaceRules {}).borrowed) {
            return GenBorrow {}
        }

        var b = self._held(place, false)
        b.soft = true
        return if (b.temp) => (GenBorrow {}) else => b
    }

    /// What the fields of a record literal borrow, each as its own slot
    /// takes it.
    priv fn _literal(self, fields: FrozenList<InitField>) -> GenBorrow {
        var out = GenBorrow {}
        for var i: usize = 0; i < fields.size(); ++i {
            var *f? = dyn_cast_if_present<FieldDecl>(fields.get(i)->field_decl)
            var *val? = fields.get(i)->value
            if f == &null || val == &null {
                continue
            }

            if !self._tu.is_unsafe_ptr(self._slot(f->type_)) {
                out = self._shorter(out, self._kept(val, f->type_))
            }
        }

        if out.soft && self._moved_along(fields, out) {
            return GenBorrow {}
        }

        out.in_literal = true
        return out
    }

    /// `b` borrows the buffer of a vector or a string that another of
    /// `fields` takes whole (`Pair { v: v, first: p }`): the buffer moves
    /// along with it.
    priv fn _moved_along(self, fields: FrozenList<InitField>, const b: GenBorrow) -> bool {
        var *d? = place_root_decl(b.at)
        if d == &null
            || b.at == &null
            || !self._tu.is_vector_like(unwrap!(b.at)->type_)
                && !self._tu.is_string(unwrap!(b.at)->type_)
                && self._esc.owned_part(b.at, true) {
            return false
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f? = dyn_cast_if_present<FieldDecl>(fields.get(i)->field_decl)
            if f == &null || self._tu.is_slice(self._slot(f->type_)) {
                continue
            }

            // `std::move(v)` hands v on as `v` does.
            var *val? = self._tu.strip_parens(fields.get(i)->value)
            var *c?   = dyn_cast_if_present<CallExpr>(val)
            if c != &null && c->args.size() == 1 {
                val = self._tu.strip_parens(c->args[0])
            }

            if (isa_and_present<NamedIdentExpr>(val) || isa_and_present<ChainExpr>(val))
                && place_root_decl(val) == d {
                return true
            }
        }

        return false
    }

    /// What the generator value `e_in` borrows that dies first: through a
    /// local holding one, or each borrowed parameter of a generator call.
    priv fn _borrow(self, e_in: *Expr?) -> GenBorrow {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return GenBorrow {}
        }

        if isa<NamedIdentExpr>(e) {
            var i = local_index(
                self._locals,
                cast<NamedIdentExpr>(e)->resolved_decl,
            )

            if i < self._locals.size() && self._locals[i].origin > 0 {
                return GenBorrow {
                    origin: self._locals[i].origin,
                    at:     self._locals[i].src,
                    soft:   self._locals[i].weak,
                }
            }

            return GenBorrow {}
        }

        if isa<ClosureExpr>(e) {
            return self._captured(cast<ClosureExpr>(e))
        }

        if isa<IfExpr>(e) || isa<MatchExpr>(e) || isa<TryCatchExpr>(e) {
            return self._kept(e, &null)
        }

        if isa<NamedInitializerExpr>(e) {
            return self._literal(cast<NamedInitializerExpr>(e)->fields)
        }

        if isa<AnonInitializerExpr>(e) {
            return self._literal(cast<AnonInitializerExpr>(e)->fields)
        }

        var *place? = address_operand(e)
        if place != &null {
            return self._address(unwrap!(e), place)
        }

        // The object `@create` builds outlives the statement, so what it keeps
        // of a temporary is dead after it. What it keeps of a local is not
        // followed: `@destroy` may end it first.
        if isa<CxxNewExpr>(e) {
            var kept = self._borrow(cast<CxxNewExpr>(e)->init)
            if kept.temp {
                return kept
            }

            return GenBorrow {}
        }

        if !isa<CallExpr>(e) {
            return GenBorrow {}
        }

        var *c  = cast<CallExpr>(e)
        var *f? = called_fn(c)
        if f == &null {
            return GenBorrow {}
        }

        // What the result keeps (ParamEscapes): a generator's frame keeps
        // a reference to each borrowed argument (param_borrows) and a copy of
        // each plain one, so a generator passed there brings what it borrows
        // along; a function passes on what its `return` holds.
        var out = GenBorrow {}
        for var i: usize = 0; i < f->params.size(); ++i {
            var fl = self._esc.flow(f, i)
            if fl.held_obj {
                out = self._shorter(out, self._param_borrow(c, f, i, true))
            }

            // A plain address or view is not followed into the callee,
            // which may walk on from it (`p = p->next`) before it returns.
            if fl.held_val {
                var b = self._param_borrow(c, f, i, false)
                if !b.soft {
                    out = self._shorter(out, b)
                }
            }
        }

        return out
    }

    /// What closure `c` holds by pointer that dies first, read off its
    /// first use of each pointer capture (the name in a named list), and
    /// what a local it copies borrows. `self`, and an enclosing closure's
    /// pointer copied in (`via_ptr`), are not followed.
    priv fn _captured(self, c: *ClosureExpr) -> GenBorrow {
        var out = GenBorrow {}
        if !c->caps_resolved {
            return out
        }

        for var i: usize = 0; i < c->held.size(); ++i {
            var m = c->held[i].mode
            if c->held[i].via_ptr || m == CaptureMode::Receiver {
                continue
            }

            if m != CaptureMode::Ptr && m != CaptureMode::ConstPtr {
                var k = local_index(self._locals, c->held[i].decl)
                if k < self._locals.size() && self._locals[k].origin > 0 {
                    out = self._shorter(
                        out,
                        GenBorrow {
                            origin: self._locals[k].origin,
                            at:     self._locals[k].src,
                            soft:   self._locals[k].weak,
                            copied: true,
                        },
                    )
                }

                continue
            }

            var *at_use? = c->held[i].first_use
            out = self._shorter(out, self._held(at_use, false))
        }

        return out
    }

    /// The borrow of `a` and `b` that dies first.
    priv fn _shorter(self, const a: GenBorrow, const b: GenBorrow) -> GenBorrow {
        if !a.temp && (b.temp || b.origin > a.origin) {
            return b
        }

        return a
    }

    /// The type of parameter `i` of `f` as call `c` reaches it: `T` of a
    /// method of `[T]`, or of an `extend <T> Vector<T>`, is the receiver's
    /// element type.
    priv fn _param_type(self, c: *CallExpr, f: *FunctionDecl, i: usize) -> *Type? {
        var to: *Type? = f->params[i]->type_
        if to != &null && unwrap!(to)->canonical != &null {
            to = unwrap!(to)->canonical
        }

        if to == &null || !unwrap!(to)->is_dependent() {
            return to
        }

        var recv  = false
        var *on?  = call_param_arg(c, f, self_index(f), &recv)
        var *obj? = if (recv) => (self._tu.receiver_type(on)) else => &null
        if obj == &null {
            return to
        }

        var s = Substitution(self.sc)
        s.keep_unbound = true
        var *on_t? = canon_unqual(unwrap!(obj)->canonical)
        s.bind_from_record(on_t)
        s.bind_extension_of(f, dyn_cast_if_present<RecordType>(on_t))
        var *got? = s.substitute(to)
        return if (got != &null) => (got) else => to
    }

    /// `d` is a parameter the walked body holds a copy of: it dies when the
    /// function returns. A `const` one is a copy only where the backend
    /// passes it by value (a scalar, a pointer: param_borrows); `@inout`,
    /// `@move` and `self` are the caller's. One of the function around a
    /// closure is not the closure's to destroy.
    priv fn _own_param(self, d: *Decl?) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        if p == &null || p->is_self || p->mode != ParamMode::Value {
            return false
        }

        for var i: usize = 0; i < self._params.size(); ++i {
            if self._params[i] == p {
                return !p->is_const || self._copied_const(i)
            }
        }

        return false
    }

    /// Place `r` lives in the walked body's own copy of a by-value parameter.
    priv fn _held_by_copy(self, const r: PlaceRoot) -> bool {
        return own_copy(&self._tu, r) && self._own_param(r.decl)
    }

    /// Destroying parameter `d` may read what it holds: it runs an `op
    /// finally`, its own or a part's, or an instance decides whether it does.
    /// It dies after every local of the body.
    priv fn _read_at_end(self, d: *Decl?) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        return p != &null
            && lifecycle_of(self.sc)->facts_of_type(
                self._tu.object_of(p->type_),
            ).dtor_code != LifecycleTri::No
    }

    /// Parameter `i` of the walked body is a `const` one of the function
    /// itself (not of a closure) that the backend passes by value.
    priv fn _copied_const(self, i: usize) -> bool {
        var *f? = self._fn
        return f != &null
            && i < unwrap!(f)->params.size()
            && unwrap!(f)->params[i] == self._params[i]
            && !param_borrows(unwrap!(f), i)
    }

    /// What call `c` hands parameter `i` of `f`: with `obj` the argument
    /// object itself, else what the argument's value borrows. A slice made
    /// from a slice literal, a temporary array or a temporary vector views
    /// a temporary; a value converted into an owning slot is a copy.
    priv fn _param_borrow(self, c: *CallExpr, f: *FunctionDecl, i: usize, obj: bool) -> GenBorrow {
        var recv  = false
        var *arg? = call_param_arg(c, f, i, &recv)
        var *to?  = self._param_type(c, f, i)

        if !obj && !recv && arg == &null {
            return self._default_borrow(f, i, to, c->range)
        }

        if obj {
            var b = self._held(arg, recv)
            // A vector or an array passed for a slice: what the callee refers
            // to is the view made for the call.
            if !b.temp
                && !recv
                && arg != &null
                && self._tu.is_slice(to)
                && (self._tu.is_vector_like(arg->type_)
                    || self._tu.viewable_array(arg->type_) != &null) {
                return GenBorrow { temp: true, at: self._tu.strip_parens(arg), made: to }
            }

            return b
        }

        return if (recv) => (GenBorrow {}) else => self._value_borrow(arg, f, i, to)
    }

    /// What the value of `arg_in`, handed to parameter `i` of `f` as a `to`,
    /// borrows.
    priv fn _value_borrow(self,
                          arg_in: *Expr?,
                          f:      *FunctionDecl,
                          i:      usize,
                          to:     *Type?) -> GenBorrow {
        var *arg? = arg_in
        if arg == &null {
            return GenBorrow {}
        }

        var *marked? = address_operand(arg)
        if marked != &null {
            arg = marked
        }

        if self._tu.views_temporary(arg, to) {
            return GenBorrow { temp: true, at: self._tu.strip_parens(arg) }
        }

        // A string leaves a `const` parameter only as a copy.
        if !f->params[i]->is_const || !self._tu.is_string(self._slot(to)) {
            var v = self._view(arg, to)
            if v.temp {
                return v
            }
        }

        if !self._esc.may_borrow(to) {
            return GenBorrow {}
        }

        return self._borrow(arg)
    }

    /// What argument `arg_in` (the value of a named one) hands a reference
    /// parameter: the temporary,
    /// or the local or by-value parameter its place is rooted at. With
    /// `receiver`, `arg_in` is the callee chain of `x.m()` and the receiver
    /// is all of it but the last step.
    priv fn _held(self, arg_in: *Expr?, receiver: bool) -> GenBorrow {
        var *a? = self._tu.strip_parens(arg_in)
        if a == &null {
            return GenBorrow {}
        }

        var *marked? = address_operand(a)
        if marked != &null {
            a = self._tu.strip_parens(marked)
        }

        if a == &null {
            return GenBorrow {}
        }

        // The expression whose life is the receiver's: the chain's base. A
        // call with no chain (`m()` in a method) is on the caller's own
        // `self`, which outlives it.
        var *head? = a
        if receiver {
            var *ch? = dyn_cast_if_present<ChainExpr>(a)
            if ch == &null || ch->base == &null || ch->steps.size() == 0 {
                return GenBorrow {}
            }

            var *last = ch->steps.get(ch->steps.size() - 1)
            if last->access_kind == ChainExpr::AccessKind::ColonColon {
                return GenBorrow {}
            }

            // A method found through a conversion of the receiver (an
            // `@implicit op as`, or an array's slice view) runs on the
            // conversion's result, a temporary.
            if last->hop_type != &null && self._tu.pointee(last->hop_type) == &null {
                return GenBorrow { temp: true, at: ch->base, made: last->hop_type }
            }

            head = ch->base
        }

        // Every local is inner here: the block it dies with is looked up.
        var none: [*Decl?] = []
        var r              = place_home(&self._tu, a, none, PlaceRules {})
        if r.via_pointer || head == &null {
            return GenBorrow {}
        }

        if r.home == PlaceHome::Unknown {
            // A record prvalue, or a member of one; a pointer prvalue's
            // pointee is not the temporary.
            if is_temporary(head) && self._tu.pointee(unwrap!(head)->type_) == &null {
                return GenBorrow { temp: true, at: head }
            }

            return GenBorrow {}
        }

        if r.home == PlaceHome::Inner {
            var i = local_index(self._locals, r.decl)
            if i < self._locals.size() {
                return GenBorrow { origin: self._locals[i].depth, at: head }
            }

            return GenBorrow {}
        }

        // Dies after every local of the body.
        if r.home == PlaceHome::Param && self._own_param(r.decl) {
            return GenBorrow { origin: 1, at: head }
        }

        return GenBorrow {}
    }

    /// `'x'` for the local or parameter `b` borrows, "a temporary" for a
    /// temporary.
    priv fn _borrowed_name(self, const b: GenBorrow) -> string {
        if b.temp || place_root_decl(b.at) == &null {
            return "a temporary"
        }

        return "'" + self._tu.decl_name(place_root_decl(b.at)) + "'"
    }

    /// # reporting

    /// The type of `e_in`. A call that takes the elements of a pack has none
    /// until an instance gives it one, nor has a local it initializes: that
    /// is what the function it calls declares.
    priv fn _own_type(self, e_in: *Expr?) -> *Type? {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null || e->type_ != &null {
            return if (e != &null) => (e->type_) else => &null
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(e)
        var *v? = dyn_cast_if_present<VariableDecl>(
            if (ni != &null) => (ni->resolved_decl) else => &null,
        )

        if v != &null {
            e = self._tu.strip_parens(v->init)
        }

        var *f? = called_fn(dyn_cast_if_present<CallExpr>(e))
        if f == &null || f->return_type == &null {
            return &null
        }

        return unwrap!(f->return_type)->canonical
    }

    /// What the escaping value is, for the message: "slice", "generator",
    /// "closure" (a `fn` value), "pointer", a record's type in quotes, or "value".
    /// Read off `ty` when given (a declared type), else off `e`'s type.
    priv fn _kind(self, e: *Expr?, ty: *Type?) -> string {
        var t: *Type? = null
        if ty != &null {
            t = if (unwrap!(ty)->canonical != &null) => (unwrap!(ty)->canonical) else => ty
        } else {
            t = self._own_type(e)
        }

        if self._tu.is_slice(t) {
            return "slice"
        }

        if t == &null || self._tu.is_generator_handle(t) {
            return "generator"
        }

        // A `fn` value borrows only through a closure's pointer capture.
        var *ct? = if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
        if isa_and_present<FunctionPointerType>(ct) {
            return "closure"
        }

        if self._tu.pointee(t) != &null {
            return "pointer"
        }

        if self._tu.record_decl(t) == &null {
            return "value"
        }

        return f"'{self._tu.str(t)}'"
    }

    /// `what`: the rest of "a generator that borrows <x> <what>". `ty`
    /// names what escapes when it is not `at_e`'s own type. `stmt_at`: the
    /// statement a `var` for the temporary can go above, when the value kept
    /// lives in the same block.
    priv fn _report(self,
                    at_e:          *Expr?,
                    const what:    string,
                    const b:       GenBorrow,
                    ty:            *Type? = null,
                    stmt_at:       SourceLocation = SourceLocation::invalid(),
                    const kind_as: string = "") {
        if b.dflt.is_valid() {
            self._report_default(at_e, what, b, ty)
            return
        }

        if at_e == &null {
            return
        }

        var kind = if (kind_as.is_empty()) => (self._kind(at_e, ty)) else => kind_as.copy()
        // A string that is a view, said so: the type does not.
        if b.view != &null
            && self._tu.is_string(
                self._slot(
                    if (ty != &null) => (ty) else => self._own_type(at_e),
                ),
            ) {
            kind = "string view"
        }

        var nm   = self._borrowed_name(b)
        var dies = "the temporary is destroyed at the end of the statement"
        var here = f"the {kind} borrows this temporary"
        // The string is named by the call that returned it.
        var *by? = dyn_cast_if_present<CallExpr>(b.at)
        var *f?  = called_fn(by)
        if b.view != &null && f != &null && !decl_is_ctor(f, self.sc->ctx) {
            var fd: *Decl = f
            here = f"the {kind} borrows the temporary '{self._tu.decl_name(fd)}' returns here"
        } else if b.made != &null {
            here = f"the {kind} borrows the temporary '{self._tu.str(b.made)}' this converts to"
        }

        var borrows = "borrows " + nm
        var *root?  = place_root_decl(b.at)
        var capture = !b.temp && !b.copied && kind == "closure"
        if !b.temp {
            dies = if (root != &null) => (f"{nm} is destroyed at the end of its block")
                   else => "it is destroyed when the loop ends"
            if isa_and_present<ParamDecl>(root) {
                dies = f"{nm} is destroyed when the function returns"
            }

            here = f"the {kind} borrows {nm} here"
        }

        if capture {
            borrows = f"captures {nm} by pointer"
            here    = f"{nm} is captured by pointer here"
        }

        var at = at_e->range
        var d = self.sc->diag->report(
            DiagID::SC484E,
            at.start,
            f"a {kind} that {borrows} {what}, but {dies}",
        )

        d.first(at)
        if b.view != &null && self._tu.is_string(b.view->type_) {
            d.insert(
                b.view->range.end,
                ".copy()",
                "copy the bytes before the temporary is destroyed",
            )
        }

        if b.at != &null {
            d.note(unwrap!(b.at)->range.start, here)->child_first(unwrap!(b.at)->range)
            self._name_temp(&d, b, stmt_at)
        }

        var decl_at = decl_name_tok(root).range
        var *vd?    = dyn_cast_if_present<VariableDecl>(root)
        if vd != &null && vd->loaded && decl_at.is_valid() {
            d.note(
                decl_at.start,
                f"{nm} holds the value one read of an atomic gave; take a pointer to the atomic itself",
            )->child_first(decl_at)
        } else if capture && decl_at.is_valid() {
            d.note(decl_at.start, f"{nm} is declared here")->child_first(
                decl_at,
            )
        }

        d.emit()
    }

    /// The error for a kept default that views a temporary, at `b.left`: the
    /// call that leaves the argument out, or what builds its object with no
    /// call. `at_e` names what escapes where `ty` does not. `says` is noted
    /// at `part`, the base or field that takes the default.
    priv fn _report_default(self,
                            at_e:       *Expr?,
                            const what: string,
                            const b:    GenBorrow,
                            ty:         *Type?,
                            part:       SourceRange = SourceRange::invalid(),
                            const says: string      = "") {
        var *t? = ty
        if t == &null && at_e != &null {
            t = unwrap!(at_e)->type_
        }

        var kind = if (self._tu.is_string(self._slot(t))) => ("string view")
                   else => self._kind(at_e, ty)
        var d = self.sc->diag->report(
            DiagID::SC484E,
            b.left.start,
            f"a {kind} that borrows a temporary {what}, but the temporary is destroyed at the end of the statement",
        )

        if self._unset.is_empty() {
            d.first(b.left)
        } else {
            d.first(
                b.left,
                "'" + self._unset + "' is built here with its defaults",
            )
        }

        d.note(b.dflt.start, "this default is a view of a temporary")->child_first(
            b.dflt,
        )

        if part.is_valid() {
            d.note(part.start, says.copy())->child_first(part)
        }

        if self._read.is_valid() {
            d.note(
                self._read.start,
                "'" + self._unset + "' is read here, on a path that has not assigned a whole value to it",
            )->child_first(self._read)
        }

        if !self._unset.is_empty() {
            d.note("give '" + self._unset + "' its value where it is declared")
        }

        d.emit()
    }

    /// The note's fix-it: the temporary in a `var` of its own above the
    /// statement at `stmt_at`. None for a literal, which makes another type
    /// in a `var`, or for a conversion's result.
    priv fn _name_temp(self, d: *DiagBuilder, const b: GenBorrow, stmt_at: SourceLocation) {
        if !b.temp || b.made != &null || b.at == &null || isa<ListLiteralExpr>(b.at) {
            return
        }

        var *at  = unwrap!(b.at)
        var name = ""
        var text = bind_temp_edit(self.sc, at, stmt_at, self._fn, &name)
        if text.is_empty() {
            return
        }

        d->child_fix(
            SourceRange(stmt_at, stmt_at),
            text,
            "bind the temporary to a 'var' first",
        )

        d->child_fix(written_range(self.sc, at), name, f"use '{name}'")
    }
}
