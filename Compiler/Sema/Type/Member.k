/// --- The Kairo Project --------------------------- Sema/Type/Member.k --- ///
///
/// Chains and subscripts: the value each step of `a.b->c::d` yields.
///
///   \detail
///     ChainBinding already bound every step whose left side had a DECLARED
///     type. What it left as NeedsInference (a step after a call, after an
///     inferred `var`, after an overload set) is bound here, by handing
///     ChainBinding the anchor this pass can now compute
///     (`ChainBinding::bind_step`, see spec). One binder, two callers.
///
///     What a step yields:
///       field / var / param      its declared type, seen through the
///                                receiver's generic args   -- LValue
///       enum variant             the enum                   -- RValue
///       method / overload set    nothing: callable; only legal as a callee
///       nested type / alias      nothing: a type; legal as a ctor callee or
///                                initializer head
///       module                   nothing
///       tuple index `.0`         the element                 -- LValue
///       operator step            callable
///     `?.` peels the nullable and the whole chain's result is re-wrapped.
///
///     The chain's shape (receiver before the last step, whether the last
///     step is callable/type) is recorded in ExprTyper::_chains so CallTyping
///     does not re-walk it.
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
import AST::Context::SymbolTable::DeclName
import AST::Context::SymbolTable::OverloadCell
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_is_generic,
    decl_is_imported,
}
import AST::ExprFacts::{
    field_category,
    if_of_lvalues,
    member_path,
    place_subscript,
    subscript_of,
    subscript_prefix,
}
import AST::Kind::DeclKind::{
    DeclKind,
    to_string,
}
import AST::Kind::TypeKind::to_string
import AST::LangItems::{
    WellKnownType,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    QUAL_CONST,
    RecordType,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    cast_present,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    InterfaceDecl,
    ParamDecl,
    StorageClass,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    PlaceCtx,
    RangeExpr,
    SubscriptExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    GenericParamType,
}
import AST::OperatorFacts::OperatorFacts
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Resolve::ChainBinding::Anchor
import Sema::Resolve::NameLookup::NameLookup
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::AtomicMethod::atomic_object
import Sema::Type::LaneRules::{
    as_lane,
    lane_elem_of,
}
import Sema::Type::NullnessFlow::{
    NULL_READ_NARROWED,
    NULL_READ_NONE,
    NULL_READ_REFUSED,
    null_flow_type_is_nullable,
    null_place_of,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    OvlOutcome,
    OvlResult,
}
import Sema::Type::Substitution::Substitution
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind
import std

/// SubscriptExpr::place_ctx: what the consumer of `x[i]` does with
/// the element, set by mark_subscript_use before the subscript is typed. A
/// SPLIT subscript (its type declares `op []=`) selects by it; a type with
/// no `op []=` ignores it (today's single `op []`, place or value by its
/// return).
///   READ   the read form, `op []`; no fallback to `op []=` (SC279E).
///   WRITE  the place form, `op []=`; no fallback (SC071E on a const
///          container): `=` / `op=` / `++` / `--`, a member written through,
///          the container of a written subscript.
///   SOFT   the place form on a mutable container, else the read form:
///          `&x[i]` (`*const T` on a const container), `for *e in`.
///   BIND   `var t = a[i..j]`: as SOFT.
///   RECV   a method receiver: as SOFT, then settle_receiver_subscript moves
///          it to the read form unless the chosen method takes `self`.
///   STORE  the whole left side of a plain `=` whose result nothing reads
///          (a statement, a `for` loop's update): the setter form
///          (`op []=` with no return type) when one takes the index and
///          the value, which becomes its argument; else as WRITE. Every
///          other context selects among the place forms only.
pub
const SUB_READ: u8 = PlaceCtx::Read as u8
pub
const SUB_WRITE: u8 = PlaceCtx::Write as u8
pub
const SUB_SOFT: u8 = PlaceCtx::Soft as u8
pub
const SUB_BIND: u8 = PlaceCtx::Bind as u8
pub
const SUB_RECV: u8 = PlaceCtx::Recv as u8
pub
const SUB_STORE: u8 = PlaceCtx::Store as u8

/// What the position a chain walk has reached denotes: the walk's
/// state (MemberTyping::type_chain), one step at a time. `cur_type`
/// is meaningful only in Type and `cur` only in Value; a step from
/// Callable is SC100E and from Unknown stops the walk.
pub enum ChainKind derives u8 {
    Value = 0, ///< a value of type `cur`.
    Type,      ///< the type `cur_type` (`Foo::`, `T::Item::`).
    Module,    ///< a module or namespace.
    Callable,  ///< a function or an overload set (`info.callable_cands`).
    Unknown,   ///< dependent or foreign: nothing to say.
}

/// What the typer learned about one ChainExpr, for CallTyping.
/// Its flags stay apart rather than one ChainKind: has_receiver
/// (`.` on a value) is orthogonal to what the last step names, and a
/// chain that failed sets neither of the other two.
pub class ChainInfo {
    pub var receiver:       *Type?  = null ///< value type before the last step, if any.
    pub var has_receiver:   bool    = false ///< last step was reached through `.`/`->`/`?.`/`?->` on a value.
    pub var last_is_type:   bool    = false ///< last step names a type.
    pub var callable_cands: [*Decl] ///< last step is a method / set / operator.
    pub var unknown:        bool    = false ///< dependent or foreign; nothing to say.
    /// The receiver OBJECT's value category: what a ref-qualified method's
    /// implicit object parameter binds (`q() &` an lvalue, `q() &&` an
    /// rvalue). `p->m()` and a field of an lvalue are lvalues, a field of
    /// an rvalue an xvalue ([expr.ref]/7).
    pub var receiver_cat: Expr::ValueCategory = Expr::ValueCategory::LValue
    fn ChainInfo(self) { }
}

// TODO(DUCK-GENERIC): T uses arg_info, bound_scopes, call_result_type, cb, check_convertible, ded_scratch, denoted_type, denotes_module, discr_enum, fail, finish_call_args, flow, ... (32). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> MemberTyping {
    @move
    fn MemberTyping(self, other: Self) = default
    fn MemberTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// Step `i` of `n` is `?.` / `?->` on `val`, which is not nullable:
    /// SC001E, with the fix-it that drops the `?`.
    priv fn _not_nullable_step(self, n: *ChainExpr, i: usize, val: *Type) {
        var *st = n->steps.get(i)
        var sep = if (st->access_kind == ChainExpr::AccessKind::QuestionArrow) => ("?->")
                  else => "?."
        var to = if (st->access_kind == ChainExpr::AccessKind::QuestionArrow) => ("->") else => "."
        var end = if (i == 0) => (unwrap!(n->base)->range.end) else => n->steps.get(i - 1)->range.end
        var r    = SourceRange(n->range.start, end)
        var text = self.dyn()->sc->ctx->get_spelling(r)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC260E,
            st->range.start,
            f"'{text}' is not nullable ('{self.dyn()->tu.str(val)}'); '{sep}' guards a null it cannot hold, write '{to}'",
        )

        b.first(SourceRange(st->range.start, st->range.start.with_offset(1)))
        // The declaration that gave it the non-nullable type.
        var d: *Decl? = null
        if i > 0 {
            d = n->steps.get(i - 1)->resolved_decl
        } else if isa_and_present<NamedIdentExpr>(
            self.dyn()->tu.strip_parens(n->base),
        ) {
            d = cast_present<NamedIdentExpr>(
                self.dyn()->tu.strip_parens(n->base),
            )->resolved_decl
        }

        if d != &null && d->range.is_valid() {
            b.note(
                d->range.start,
                f"'{self.dyn()->tu.decl_name(d)}' is declared '{self.dyn()->tu.str(val)}' here",
            )
        }

        b.remove(
            SourceRange(st->range.start, st->range.start.with_offset(1)),
            f"write '{to}'",
        )

        b.emit()
        self.dyn()->poison_only(n)
    }

    /// `st`'s written generic arguments as canonicals, into `out`; false
    /// when one is unresolved (its own error, or dependent past knowing).
    priv fn _step_type_args(self, st: *ChainExpr::Step, @inout out: [*Type]) -> bool {
        for var i: usize = 0; i < st->generic_args.size(); ++i {
            var *g = st->generic_args.get(i)
            if is_null_addr(g->ty) || g->ty->is_poisoned() || g->ty->canonical == &null {
                return false
            }

            out.push(unwrap!(g->ty->canonical))
        }

        return true
    }

    /// `X::Name` / `X::Name<A>` on dependent head `head` (a bounded
    /// parameter, or an associated type at any depth): the associated type
    /// one of its bounds declares under that name and arity, or null.
    priv fn _assoc_step(self, head: *Type, st: *ChainExpr::Step, const name: string) -> *Type? {
        var *c? = canon_unqual(head)
        if c == &null || (!isa<GenericParamType>(c)) && !isa<AssocType>(c) {
            return &null
        }

        var args: [*Type]
        if !self._step_type_args(st, &args) {
            return &null
        }

        return Substitution(self.dyn()->sc).assoc_named(c, name, unsafe &args)
    }

    /// `Box<i32>::count`: the record a `::` step names its member through
    /// (ChainExpr::Step::through), when that record is a generic one's
    /// instance or a nested type of one (`L<i32>::P::k`), else null. The
    /// member's decl is the pattern's, and the arguments are on `cur_type`
    /// and nowhere else once this chain is typed. An inherited member is
    /// named through the base that declares it
    /// (Substitution::declaring_record). The value-chain twin of
    /// GenericArgs::instance_qualifier.
    priv fn _instance_through(self,
                              st:       *ChainExpr::Step,
                              cur_kind: ChainKind,
                              cur_type: *Type?) -> *Type? {
        if cur_kind != ChainKind::Type
            || cur_type == &null
            || st->access_kind != ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var *r? = dyn_cast_if_present<RecordType>(
            Substitution(self.dyn()->sc).declaring_record(
                cur_type,
                st->resolved_decl,
            ),
        )

        if r == &null || r->args.size() == 0 && r->outer == &null && !decl_is_generic(r->decl) {
            return &null
        }

        return r
    }

    /// The category of a field step `st`, read off the object it is a field
    /// of (`obj_cat`, `cur_kind` before the step): a member of a temporary
    /// (`g().v`, `b[0].v` on a by-value `op []`, `S{v: 1}.v`) is an xvalue,
    /// as in C++, so no write, `&` or `@inout` binds to it. Without
    /// it the step was an lvalue, Sema accepted `g().v = 2`, and clang
    /// rejected the emitted C++ ("expression is not assignable", CL001E).
    /// Through `->` the object is the pointee, an lvalue whatever the
    /// pointer was; a static field named through a type is one too.
    priv static fn _field_category(cur_kind: ChainKind,
                                   st:       *ChainExpr::Step,
                                   obj_cat:  Expr::ValueCategory) -> Expr::ValueCategory {
        return if (cur_kind != ChainKind::Value) => (Expr::ValueCategory::LValue)
               else => field_category(st, obj_cat)
    }

    /// The method's own `self` parameter when `n`'s base is it; null
    /// otherwise.
    fn chain_self_param(self, n: *ChainExpr) -> *ParamDecl? {
        var b:   *Expr? = self.dyn()->tu.strip_parens(n->base)
        var *id?        = dyn_cast_if_present<NamedIdentExpr>(b)
        if id == &null || id->resolved_decl == &null {
            return &null
        }

        var p: *ParamDecl? = dyn_cast_if_present<ParamDecl>(id->resolved_decl)
        return if (p != &null && unwrap!(p)->is_self) => (p) else => &null
    }

    fn type_chain(self, n: *ChainExpr, expected: *Type?) -> *Type? {
        var info = self.dyn()->new_chain_info(n)
        // typed: a generic base's body resolves members by name
        var cands: *[*Decl] = &info->callable_cands

        /// ## base
        var cur:          *Type?            = null // value type of the current position
        var cur_kind:     ChainKind         = ChainKind::Value
        var cur_type:     *Type?            = null // the type named, while cur_kind is Type
        var saw_optional                    = false
        var last_variant: *EnumVariantDecl? = null // the chain ends naming this variant
        var fn_head:      *Type?            = null // the type a function step is named through

        if n->base == &null {
            cur_kind = ChainKind::Module
        } else if self._is_cxx_head(n->base) {
            // `cxx` as a chain HEAD is the overlay's scope, which is what it
            // is for; _type_ident's R053E is for `cxx` standing alone, and
            // typing the head through it rejected `cxx::std::vector<i32>()`.
            self.dyn()->note_module_expr(unwrap!(n->base))
            cur_kind = ChainKind::Module
        } else {
            var outer_recv: *Expr? = self.dyn()->ovl.chain_receiver
            self.dyn()->ovl.chain_receiver = n->base
            var bt: *Type? = self.dyn()->type_of(n->base, &null)
            self.dyn()->ovl.chain_receiver = outer_recv
            if unwrap!(n->base)->is_poisoned() {
                self.dyn()->poison_only(n)
                return &null
            }

            // `p->f` goes where p points: the pointer is no escape (Compiler/Spec/Nullables.md#aliases-and-closures).
            if n->steps.size() > 0
                && (n->steps.get(0)->access_kind == ChainExpr::AccessKind::Arrow
                    || n->steps.get(0)->access_kind == ChainExpr::AccessKind::QuestionArrow) {
                self.dyn()->flow.consumed(n->base)
            }

            var denoted: *Type? = self.dyn()->denoted_type(n->base)
            // `Box::sz()`: a generic record before a `::` names an instance,
            // in a body of its own the current one.
            var hid: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
                self.dyn()->tu.strip_parens(n->base),
            )

            if denoted != &null
                && hid != &null
                && n->steps.size() > 0
                && n->steps.get(0)->access_kind == ChainExpr::AccessKind::ColonColon
                && !hid->has_arg_list()
                && self.dyn()->sc->ctx->unwrap_token(hid->name).kind != TokenKind::BiSelf
                && self.dyn()->needs_list(hid->resolved_decl) {
                denoted = self.dyn()->path_type_from_decl(
                    hid->resolved_decl,
                    hid->generic_args,
                    false,
                    true,
                    false,
                    unwrap!(hid),
                    hid->range,
                )

                if denoted == &null {
                    self.dyn()->poison_only(n)
                    return &null
                }

                self.dyn()->note_type_expr(unwrap!(n->base), denoted)
            }

            if denoted != &null {
                cur_kind = ChainKind::Type
                cur_type = denoted
            } else if self.dyn()->denotes_module(n->base) {
                cur_kind = ChainKind::Module
            } else if bt == &null && self.dyn()->names_callable(n->base) {
                // A generic function short of its arguments, an overload
                // set or a method: no value to read a member of. Left
                // unknown, the chain reached codegen with no callee.
                cur_kind = ChainKind::Callable
            } else if bt == &null {
                cur_kind = ChainKind::Unknown
            } else {
                cur_kind = ChainKind::Value
                cur      = bt
            }
        }

        // The object's category, carried along the value steps (ChainInfo::
        // receiver_cat). The base's own when it is a value; Unknown is a
        // name whose arm decided nothing, which is an lvalue's place.
        var obj_cat = Expr::ValueCategory::LValue
        if n->base != &null && unwrap!(n->base)->value_category != Expr::ValueCategory::Unknown {
            obj_cat = unwrap!(n->base)->value_category
        }

        /// ## steps
        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if is_null_addr(st) {
                break
            }

            var is_last = i + 1 == n->steps.size()
            var ak      = st->access_kind
            if ak == ChainExpr::AccessKind::Arrow || ak == ChainExpr::AccessKind::QuestionArrow {
                obj_cat = Expr::ValueCategory::LValue
            } else if i > 0 && obj_cat == Expr::ValueCategory::RValue {
                obj_cat = Expr::ValueCategory::XValue // a member of a temporary.
            }

            if cur_kind == ChainKind::Unknown {
                info->unknown = true
                self.dyn()->mark_unknown(n)
                return &null
            }

            if cur_kind == ChainKind::Callable {
                self.dyn()->fail(
                    n,
                    DiagID::SC100E,
                    "cannot access a member of a function; call it first",
                )

                return &null
            }

            // an offsetof's path refuses a nullable or an enum payload before
            // the read below would judge it as a value read
            if cur_kind == ChainKind::Value
                && cur != &null
                && st->resolved_decl == &null
                && st->candidate_cell == &null
                && !self.dyn()->cb.offsetof_step_ok(n, st, unwrap!(cur)) {
                self.dyn()->poison_only(n)
                return &null
            }

            // An atomic's method is called on the place: `n.load()` of an
            // `atomic T?` tests nothing.
            var amethods: [*Decl]
            var *aview?           = &null as *Type?
            if cur_kind == ChainKind::Value {
                aview = self.dyn()->cb.atomic_step(st, cur, &amethods)
                if aview != &null && !self._atomic_receiver_ok(n, st, i, obj_cat) {
                    return &null
                }
            }

            // `.` / `->` on a nullable reads its value (Compiler/Spec/Nullables.md#narrowed-reads): the
            // base, or the field path so far, narrowed when its place is
            // proven non-null here, else the nullness error. ChainBinding
            // left the step unbound for this (its anchor was nullable), so
            // it binds below on the narrowed type. A nullable that is no
            // place (`f().v`) keeps the old answer, "no member in 'T?'".
            if cur_kind == ChainKind::Value
                && cur != &null
                && (st->access_kind == ChainExpr::AccessKind::Dot
                    || st->access_kind == ChainExpr::AccessKind::Arrow)
                && aview == &null
                && self.dyn()->tu.nullable_inner(self.dyn()->ml.peel_ref(cur)) != &null
                && !self.dyn()->cb.nullable_member_step(n, st, cur) { // `extend T?`'s own member reads no value.
                var o = self.dyn()->flow.read_prefix(n, i)
                if o == NULL_READ_REFUSED {
                    self.dyn()->poison_only(n)
                    return &null
                }

                if o == NULL_READ_NONE && self.dyn()->flow.refuse_unplaced(n, i) {
                    return &null
                }

                if o == NULL_READ_NARROWED {
                    cur = if (i == 0) => (unwrap!(n->base)->type_) else => n->steps.get(i - 1)->resolved_type
                }
            }

            // NeedsInference: bind now with the anchor T could not see.
            if st->resolved_decl == &null
                && st->candidate_cell == &null
                && (st->name == &null || !unwrap!(st->name)->is_poisoned())
                && !st->is_tuple_index() {
                // A value of an associated type (`x.show()`, `x: T::Item`)
                // binds through the associated type's own bounds: the
                // anchor is Dependent on it, and ChainBinding reads them.
                if cur_kind == ChainKind::Value && cur != &null {
                    // Typed and moved by hand: a call through dyn() copies a
                    // by-value argument, and std::move needs to see an Anchor.
                    var a: Anchor = self.dyn()->cb.anchor_for_value(&null, cur)
                    self.dyn()->cb.bind_step(n, st, std::move(a))
                } else if cur_kind == ChainKind::Type {
                    // `X::Node` on a dependent head (a bounded parameter or
                    // an associated type, at any depth, as `T::Item::Inner`)
                    // names an associated type of its bounds, as in type
                    // position, so it is that type, not unknown.
                    var head0: *Type? = canon_unqual(cur_type)
                    var dep_head = head0 != &null
                        && (isa<GenericParamType>(head0) || isa<AssocType>(head0))
                    if dep_head
                        && st->access_kind == ChainExpr::AccessKind::ColonColon
                        && st->name != &null {
                        var at: *Type? = self._assoc_step(
                            unwrap!(head0),
                            st,
                            self.dyn()->sc->ctx->get_spelling(unwrap!(st->name)->name),
                        )

                        if at != &null {
                            cur_type          = at
                            st->resolved_type = at
                            // The requirement, as ChainBinding binds `T::Node`:
                            // `T::Item::Made()` is then the associated type's
                            // construction for codegen, as `T::Made()` is.
                            st->resolved_decl = cast_present<AssocType>(at)->assoc
                            if is_last {
                                info->receiver     = at
                                info->has_receiver = false
                            }

                            continue
                        }
                    }

                    // A step ChainBinding left unbound on a type PARAMETER is
                    // dependent by its decision (`: type`, or no bound
                    // answered): M2's, not a lookup to retry on T here.
                    if head0 != &null && isa<GenericParamType>(head0) {
                        info->unknown = true
                        self.dyn()->mark_unknown(n)
                        return &null
                    }

                    // A C++ class template over a Kairo parameter
                    // (`cxx::std::is_trivially_destructible<T>::value`): a
                    // dependent qualified name, which C++ looks up per
                    // instantiation. Its members can come from a base over
                    // a builtin of the arguments (every libc++ trait derives
                    // integral_constant<bool, __is_xxx(T)>) or from a partial
                    // specialization, neither of which the pattern shows, so
                    // a name the pattern lacks is decided per instance (the
                    // concrete `<i32>` binds now), not R025E here.
                    if head0 != &null
                        && isa<RecordType>(head0)
                        && head0->is_dependent()
                        && decl_is_imported(cast<RecordType>(head0)->decl)
                        && st->access_kind == ChainExpr::AccessKind::ColonColon
                        && st->name != &null {
                        var imm0 = self.dyn()->sc->ctx->get_ident_imm(
                            unwrap!(st->name)->name,
                        )

                        var probe: [*Decl]
                        if imm0 != u32::MAX {
                            self.dyn()->ml.lookup(
                                head0,
                                DeclName::ident(imm0),
                                &probe,
                            )
                        }

                        if probe.is_empty() {
                            info->unknown = true
                            self.dyn()->mark_unknown(n)
                            return &null
                        }
                    }

                    // An associated type's statics (`T::Item::make()`) bind
                    // through its own bounds, as a value's members do.
                    var a: Anchor = self.dyn()->cb.anchor_for_type(cur_type)
                    self.dyn()->cb.bind_step(n, st, std::move(a))
                }
            }

            if st->name != &null && unwrap!(st->name)->is_poisoned() {
                self.dyn()->poison_only(n)
                return &null
            }

            // separators on a value: `?.`/`?->` peel the nullable, `->` the pointer.
            // A C++ reference is transparent to every separator, so it goes
            // first, the same helper ChainBinding binds with.
            var val: *Type? = cur
            // The receiver OBJECT's cv, read before peel_ref strips it:
            // `s.data()` on a const `s` must rank `data() const` alone.
            var recv_q: u8 = 0
            if cur_kind == ChainKind::Value {
                recv_q = self.dyn()->ml.object_quals(unwrap!(val))
                // An `if` of lvalues is one C++ lvalue, const when an arm
                // is (ExprFacts::if_of_lvalues), and a method called on it
                // is picked by that const. The chain's category is not
                // read from it: to Kairo the `if` is a value, no place.
                var arms_const = false
                if i == 0 && if_of_lvalues(unwrap!(n->base), val, &arms_const) && arms_const {
                    recv_q = recv_q | QUAL_CONST
                }

                val = self.dyn()->ml.peel_ref(val)
                if st->access_kind == ChainExpr::AccessKind::QuestionDot
                    || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                    var inner: *Type? = self.dyn()->tu.nullable_inner(val)
                    if inner != &null {
                        val          = inner
                        saw_optional = true
                    } else if val != &null
                        && !val->is_dependent()
                        && !val->is_instantiation_dependent() {
                        // `?.` guards a null that cannot happen: the value is
                        // read as it is (Compiler/Spec/Nullables.md#safe-access), so say which
                        // separator was meant rather than make it `M?`.
                        self._not_nullable_step(n, i, val)
                        return &null
                    }
                }

                if st->access_kind == ChainExpr::AccessKind::Arrow
                    || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                    var p: *Type? = self.dyn()->tu.pointee(val)
                    // A record with `op ->` reads the member through it, as
                    // ChainBinding bound it (Substitution::arrow_target).
                    // The object's cv goes with it: a const object takes
                    // the `const self` overload, as C++ picks `operator->`.
                    if p == &null {
                        p = Substitution(self.dyn()->sc).arrow_target(
                            self.dyn()->sc->types->qualified(val, recv_q),
                            &self.dyn()->ml,
                        )
                    }

                    if p != &null {
                        val = p
                        recv_q = self.dyn()->ml.object_quals(unwrap!(p))
                    }
                }

                // The pointee of a `*const T` is `const T`; peel_ref now
                // peels quals too.
                val = self.dyn()->ml.peel_ref(val)

                // A member reached through an `@implicit op as` of the
                // receiver (ConversionHop) is called on the conversion's
                // result, a temporary of that type. The conversion is a
                // call the tree does not show until ImplicitConvLowering
                // writes it: recorded for the checks that judge calls. A
                // fixed array's slice view (no hop_conv) is no call, and the
                // view's element type already carries the array's const.
                if st->hop_type != &null {
                    val     = st->hop_type
                    recv_q  = 0
                    obj_cat = Expr::ValueCategory::RValue
                    self.dyn()->sc->conversion_hops += 1
                    if st->hop_conv != &null {
                        self.dyn()->sc->implicit_convs[n as usize as u64] = cast<FunctionDecl>(
                            unwrap!(st->hop_conv),
                        )

                        self.dyn()->flow.hop_converted(n, i, unwrap!(st->hop_conv))
                    }
                }

                // The methods are those of the library's class for atomics; of
                // the place's own qualifiers, only its const is the receiver's.
                if aview != &null {
                    val = aview
                    recv_q = QUAL_CONST & self.dyn()->ml.object_quals(
                        unwrap!(atomic_object(st, cur)),
                    )
                }
            }

            if is_last {
                // Qualified with the object's cv: OverloadResolution ranks
                // the receiver on it and strips it for everything else. A
                // `::` call off a type has that type as its receiver, so a
                // static on `Vec<i64>::` seeds the extension's parameters.
                var *recv_ty? = if (cur_kind == ChainKind::Type) => (cur_type) else => val
                info->receiver = if (recv_ty != &null) => (self.dyn()->sc->types->qualified(
                                     recv_ty,
                                     recv_q,
                                 ))
                                 else => &null
                info->has_receiver = cur_kind == ChainKind::Value
                    && st->access_kind != ChainExpr::AccessKind::ColonColon
                info->receiver_cat = obj_cat
            }

            /// ### tuple index
            if st->is_tuple_index() {
                if cur_kind != ChainKind::Value || val == &null || !self.dyn()->tu.is_tuple(val) {
                    self.dyn()->fail(
                        n,
                        DiagID::SC101E,
                        "tuple index on a non-tuple",
                    )

                    return &null
                }

                var elems = self.dyn()->tu.tuple_elems(val)
                if (st->index as usize) >= elems.size() {
                    self.dyn()->fail(
                        n,
                        DiagID::SC101E,
                        f"tuple index {st->index} is out of range for '{self.dyn()->tu.str(val)}'",
                    )

                    return &null
                }

                // The element is the record's argument at that position: the
                // pattern's field `_i` is typed `Ti`, which is args[i] in
                // this instance by construction. The step is bound to the
                // field so TupleLowering has a name to spell for it.
                cur = self._member_of_object(elems[st->index as usize], recv_q)

                st->resolved_type = cur
                var tf: *FieldDecl? = self.dyn()->tu.tuple_field(
                    val,
                    st->index as usize,
                )

                st->resolved_decl = null
                if tf != null {
                    st->resolved_decl = unwrap!(tf)
                }

                n->value_category = MemberTyping::_field_category( // a field: `t.0 = x` assigns through.
                    cur_kind,
                    st,
                    obj_cat,
                )

                cur_kind = ChainKind::Value
                continue
            }

            /// ### operator step: `x.op+` / `Foo::op[]`
            if st->is_operator() {
                var owner_ty: *Type? = if (cur_kind == ChainKind::Type) => (cur_type) else => val
                if owner_ty == &null {
                    info->unknown = true
                    self.dyn()->mark_unknown(n)
                    return &null
                }

                var k0 = TokenKind::TkUnknown
                var k1 = TokenKind::TkUnknown
                var k2 = TokenKind::TkUnknown
                if st->op_tokens.size() > 0 {
                    k0 = st->op_tokens[0].kind
                }

                if st->op_tokens.size() > 1 {
                    k1 = st->op_tokens[1].kind
                }

                // `op []=` is three tokens (DeclName::op_name_of).
                if st->op_tokens.size() > 2 {
                    k2 = st->op_tokens[2].kind
                }

                cands->clear()
                // A bounded parameter has no members of its own: the
                // operator named is a bound's requirement (called through
                // the interface's witness), or a base's own member.
                var op_name            = DeclName::op_name_of(k0, k1, k2)
                var op_owner           = self.dyn()->tu.strip_nullable(owner_ty)
                var op_scopes: [*Type] = self.dyn()->bound_scopes(op_owner)
                if op_scopes.size() > 0 {
                    for var oi: usize = 0; oi < op_scopes.size(); ++oi {
                        self.dyn()->ml.lookup(op_scopes[oi], op_name, cands)
                    }
                } else {
                    self.dyn()->ml.lookup(op_owner, op_name, cands)
                }

                if k0 == TokenKind::KwFinally {
                    // `x.finally()` is CallTyping's (_type_finally) and never
                    // reaches here; anything else names the destructor as a
                    // value, which has no type.
                    self.dyn()->fail(
                        n,
                        DiagID::SC378E,
                        "the destructor is called as 'x.finally()'; it is not a value",
                    )

                    return &null
                }

                if cands->size() == 0 {
                    self.dyn()->fail(
                        n,
                        DiagID::SC102E,
                        f"no such operator on '{self.dyn()->tu.str(owner_ty)}'",
                    )

                    return &null
                }

                cur_kind = ChainKind::Callable
                continue
            }

            /// ### named step
            var d: *Decl? = st->resolved_decl
            if d == &null && st->candidate_cell != &null {
                // `Box<T>::f` names the pattern's overloads; the instance
                // (or the dependent pattern) is what spells them.
                st->through = self._instance_through(st, cur_kind, cur_type)

                cands->clear()
                var cell: *OverloadCell = unwrap!(st->candidate_cell)
                for var j: usize = 0; j < cell->size(); ++j {
                    var cand: *Decl = unwrap!(cell->get(j))
                    cands->push(cand)
                }

                cur_kind = ChainKind::Callable
                continue
            }

            if d == &null {
                // ChainBinding recorded a reason: dependent / foreign / inference hole.
                info->unknown = true
                self.dyn()->mark_unknown(n)
                return &null
            }

            match d->kind {
                case DeclKind::FieldDecl {
                    var *f = cast<FieldDecl>(d)
                    var *ft? = if (f->type_ != &null) => (unwrap!(f->type_)->canonical) else => &null
                    if ft == &null {
                        info->unknown = true
                        self.dyn()->mark_unknown(n)
                        return &null
                    }

                    // Reached through a `T derives Base<i32>` bound, `seen` is
                    // the PARAMETER, which binds nothing: the field is read
                    // at the base instance the bound names, the one every
                    // argument derives.
                    var *seen? = if (cur_kind == ChainKind::Value) => (val) else => cur_type
                    if isa_and_present<GenericParamType>(canon_unqual(seen)) {
                        seen = Substitution(self.dyn()->sc).declaring_record(
                            seen,
                            f,
                        )
                    }

                    cur = self.dyn()->ded_scratch()->member_through(seen, ft)
                    // A field is part of its object, so a field of a const
                    // object is const too, as C++ reads `c.f` and, in a
                    // const member function, `this->f`: `recv_q` is the cv
                    // of the object the step reads, the pointee's after
                    // `->`. A `mutable var` field stays writable, as C++
                    // `mutable` does, and a static belongs to no object.
                    if cur_kind == ChainKind::Value && !f->is_mutable && !f->is_static() {
                        cur = self._member_of_object(cur, recv_q)
                    }

                    st->through = self._instance_through(st, cur_kind, cur_type)
                    st->resolved_type = cur
                    n->value_category = MemberTyping::_field_category(
                        cur_kind,
                        st,
                        obj_cat,
                    )

                    obj_cat  = n->value_category
                    cur_kind = ChainKind::Value
                } case DeclKind::VariableDecl {
                    var *v = cast<VariableDecl>(d)
                    cur = self.dyn()->var_type(v)
                    if cur == &null {
                        if !self.dyn()->mark_untyped_use(n, unwrap!(d)) {
                            info->unknown = true
                        }

                        return &null
                    }

                    // A const binding is a const object; see ExprTyper::_type_ident.
                    if v->is_const() {
                        cur = self.dyn()->sc->types->qualified(cur, QUAL_CONST)
                    }

                    st->through = self._instance_through(st, cur_kind, cur_type)

                    cur_kind          = ChainKind::Value
                    st->resolved_type = cur
                    n->value_category = Expr::ValueCategory::LValue
                } case DeclKind::ParamDecl {
                    // A pack reads as its Slice<E>; see ExprTyper::param_value_type.
                    cur = self.dyn()->param_value_type(cast<ParamDecl>(d))
                    if cur == &null {
                        info->unknown = true
                        self.dyn()->mark_unknown(n)
                        return &null
                    }

                    cur_kind          = ChainKind::Value
                    st->resolved_type = cur
                    n->value_category = Expr::ValueCategory::LValue
                } case DeclKind::EnumVariantDecl {
                    var *edc? = d->semantic_dc
                    var *ed? = if (edc != &null) => (edc->owner_decl()) else => &null
                    if ed == &null {
                        self.dyn()->fail(
                            n,
                            DiagID::SC093E,
                            "enum variant has no owning enum",
                        )

                        return &null
                    }

                    cur = self.dyn()->variant_value_type(ed)
                    // `Foo<i32>::V` keeps the instance, but only when the
                    // qualifier IS the variant's enum. A C++ unscoped
                    // enumerator named through its enclosing record
                    // (`LangStandard::lang_gnucxx26`, of `LangStandard::Kind`)
                    // is the enum's, not the record's.
                    if cur_kind == ChainKind::Type && self.dyn()->discr_enum == &null {
                        var qd = self.dyn()->tu.record_decl(cur_type)
                        if qd != &null
                            && NameLookup::representative(
                                self.dyn()->tu.pattern_of(qd),
                            ) == NameLookup::representative(
                                self.dyn()->tu.pattern_of(ed),
                            ) {
                            cur = cur_type
                        }
                    }

                    cur_kind          = ChainKind::Value
                    st->resolved_type = cur
                    n->value_category = Expr::ValueCategory::RValue
                    if is_last {
                        last_variant = cast<EnumVariantDecl>(d)
                    }
                } case DeclKind::FunctionDecl {
                    // `H<A>::get` / `Self::get` as a value: without it the
                    // member is spelled `H::get`, the template with no
                    // arguments. A call has CallExpr::qualifier too.
                    st->through = self._instance_through(st, cur_kind, cur_type)

                    fn_head = if (cur_kind == ChainKind::Type) => (cur_type) else => &null
                    cands->clear()
                    cands->push(d)
                    cur_kind = ChainKind::Callable
                } case DeclKind::ModuleDecl {
                    cur_kind = ChainKind::Module
                } case DeclKind::GenericParamDecl {
                    info->unknown = true
                    self.dyn()->mark_unknown(n)
                    return &null
                } default {
                    // `T::Node` that ChainBinding bound through T's bound to
                    // the requirement itself: the associated type of T.
                    if isa<TypeAliasDecl>(d) && cast<TypeAliasDecl>(d)->is_associated {
                        var at: *Type? = null
                        if cur_kind == ChainKind::Type && cur_type != &null {
                            var ct0: *Type? = canon_unqual(cur_type)
                            if isa_and_present<GenericParamType>(ct0)
                                || isa_and_present<AssocType>(ct0) {
                                at = self._assoc_step(
                                    unwrap!(ct0),
                                    st,
                                    self.dyn()->tu.decl_name(d),
                                )
                            } else if self.dyn()->tu.record_decl(ct0) != &null
                                && isa_and_present<InterfaceDecl>(
                                    NameLookup::representative(
                                        self.dyn()->tu.pattern_of(
                                            self.dyn()->tu.record_decl(ct0),
                                        ),
                                    ),
                                ) {
                                var ai: *Type? = self.dyn()->tu.assoc_iface(
                                    ct0,
                                    d,
                                )

                                var sargs: [*Type]
                                if ai != &null && self._step_type_args(st, &sargs) {
                                    at = Substitution(self.dyn()->sc).assoc_type(
                                        ct0,
                                        unwrap!(ai),
                                        unwrap!(d),
                                        unsafe &sargs,
                                    )
                                }
                            }
                        }

                        if at == &null {
                            info->unknown = true
                            self.dyn()->mark_unknown(n)
                            return &null
                        }

                        // A further step (`T::Item::make()`) binds on it as on
                        // any dependent head, below.
                        cur_type           = at
                        cur_kind           = ChainKind::Type
                        st->resolved_type  = at
                        info->receiver     = at
                        info->has_receiver = false
                        continue
                    }

                    if self.dyn()->tu.is_type_decl(d) {
                        var *outer_t? = if (cur_kind == ChainKind::Type) => (cur_type) else => &null
                        // `Outer<i32>::Gin(4)`: named through an instance.
                        var ort: *RecordType? = dyn_cast_if_present<RecordType>(
                            canon_unqual(outer_t),
                        )

                        var in_inst = ort != &null && (ort->args.size() > 0 || ort->outer != &null)
                        cur_type = self.dyn()->path_type_from_decl(
                            d,
                            st->generic_args,
                            st->has_arg_list(),
                            !is_last,
                            in_inst,
                            n,
                            st->range,
                        )

                        if cur_type == &null {
                            self.dyn()->poison_only(n)
                            return &null
                        }

                        // `L<i32>::P { .. }` / `L<i32>::Color::Red`: a member
                        // type named through an instance is that instance's
                        // (GH#91), as in type position (TypeResolve).
                        if outer_t != &null
                            && (cur_type->in_generic_owner() || cur_type->is_dependent())
                            && isa_and_present<RecordType>(
                                canon_unqual(outer_t),
                            ) {
                            var sd = Deduction(self.dyn()->sc, &null)
                            sd.bind_from_record(canon_unqual(outer_t))
                            // a construction's seed keeps its own parameters
                            // to infer (CallTyping::construction_seed)
                            var head: *Expr? = self.dyn()->ctor_head
                            var me:   *Expr  = n
                            sd.keep_unbound = is_last && head == me
                            var *sub? = sd.substitute(cur_type)
                            if sub != &null {
                                cur_type = sub
                            }
                        }

                        cur_kind          = ChainKind::Type
                        st->resolved_type = cur_type
                    } else {
                        self.dyn()->fail(
                            n,
                            DiagID::SC094E,
                            f"'{self.dyn()->tu.decl_name(d)}' is not a value",
                        )

                        return &null
                    }
                }
            }
        }

        /// ## result
        match cur_kind {
            case ChainKind::Value {
                if cur == &null {
                    return &null
                }

                // `Opt::None` as a value is a construction (ControlTyping).
                if last_variant != &null {
                    return self.dyn()->type_variant_value(n, last_variant, cur)
                }

                // `x?.m` is `if x? => x.m else null` (Compiler/Spec/Nullables.md#safe-access): an
                // rvalue `M?`, never `(M?)?`. CoalesceLowering expands it.
                if saw_optional {
                    n->value_category = Expr::ValueCategory::RValue
                    var *m? = self.dyn()->tu.strip_nullable(cur)
                    // The value of an atomic member, not the place.
                    return self.dyn()->sc->types->nullable(
                        if (canon_has_atomic(m)) => (canon_unqual(m)) else => m,
                    )
                }

                // A nullable field path is a use of its place, as a name is
                // (ExprTyper::_note_place_read).
                if null_flow_type_is_nullable(cur) {
                    var place = null_place_of(n)
                    if place.size() > 0 {
                        self.dyn()->flow.note_read(n, &place)
                    }
                }

                return cur
            } case ChainKind::Type {
                info->last_is_type = true
                self.dyn()->note_type_expr(n, cur_type)
                return &null
            } case ChainKind::Module {
                self.dyn()->note_module_expr(n)
                return &null
            } case ChainKind::Callable {
                // a unique non-method function named through a path is a value.
                if cands->size() == 1 && !info->has_receiver {
                    var *f? = dyn_cast<FunctionDecl>((*cands)[0])
                    if f != &null && !f->is_method() && f->generic_params.size() == 0 {
                        n->value_category = Expr::ValueCategory::RValue
                        // `A::make` with `A impl I`: the requirement's `Self` is A,
                        // as it is for the call `A::make()`.
                        var sd = Deduction(self.dyn()->sc, &null)
                        return sd.through_receiver(
                            f,
                            fn_head,
                            self.dyn()->fn_pointer_type(f),
                        )
                    }

                    // `ns::pick<i32>`: one instance, as the bare name.
                    if f != &null && !f->is_method() && n->steps.size() > 0 {
                        var gt: *Type? = self.dyn()->generic_fn_value_type(
                            f,
                            &n->steps.get(n->steps.size() - 1)->generic_args,
                        )

                        if gt != &null {
                            n->value_category = Expr::ValueCategory::RValue
                            return gt
                        }
                    }
                }

                return &null // callable; CallTyping reads info.
            } case ChainKind::Unknown {
                info->unknown = true
                self.dyn()->mark_unknown(n)
                return &null
            }
        }
    }

    /// Step `i` of `n`, `st`, names a method of the atomic before it, of
    /// category `cat` when `i` is 0. False, and reported, when no place that
    /// outlives the call is there.
    priv fn _atomic_receiver_ok(self,
                                n:   *ChainExpr,
                                st:  *ChainExpr::Step,
                                i:   usize,
                                cat: Expr::ValueCategory) -> bool {
        var name = self.dyn()->sc->ctx->get_spelling(unwrap!(st->name)->name)
        if n->has_optional_chaining() {
            self.dyn()->fail(
                n,
                DiagID::SC515E,
                f"'{name}' of an atomic is not called through '?.' or '?->'; test the pointer for null first",
            )

            return false
        }

        // The category of the path so far is the chain's own until it ends.
        var place = if (i == 0) => (cat) else => n->value_category
        if st->access_kind == ChainExpr::AccessKind::Dot && place != Expr::ValueCategory::LValue {
            self.dyn()->fail(
                n,
                DiagID::SC515E,
                f"'{name}' needs an atomic with an address; this one is part of a temporary",
            )

            return false
        }

        return true
    }

    /// # subscript

    /// The cv of the object `t` denotes: through any C++ reference (a
    /// reference is its referee), not through a pointer.
    /// `e` is the bare identifier `cxx`, bound to this TU's std overlay.
    priv fn _is_cxx_head(self, e: *Expr?) -> bool {
        if !isa_and_present<NamedIdentExpr>(e) {
            return false
        }

        var *id = cast<NamedIdentExpr>(unwrap!(e))
        if !id->is_bound() || !id->generic_args.is_empty() {
            return false
        }

        var tu: *TranslationUnit? = self.dyn()->sc->tu
        return tu != &null && tu->cxx_module != &null && id->resolved_decl == tu->cxx_module
    }

    /// `b[i]` through the record's own `op []`: `cands` is what the
    /// lookup on `recv` (the receiver, or an array's slice view) found.
    priv fn _type_subscript_op(self,
                               n:           *SubscriptExpr,
                               bt:          *Type?,
                               recv:        *Type?,
                               obj:         *Type?,
                               cands:       *[*Decl],
                               const label: string = "op []",
                               soft:        bool = false) -> *Type? {
        if cands->size() == 0 {
            self.dyn()->type_of(n->index, &null)
            self.dyn()->fail(
                n,
                DiagID::SC103E,
                f"'{self.dyn()->tu.str(bt)}' has no subscript operator",
            )

            return &null
        }

        var args: [ArgInfo]
        args.push(self.dyn()->arg_info(n->index))
        if !self.dyn()->narrow_args(cands, &args, true, obj) {
            self.dyn()->poison_only(n)
            return &null
        }

        var r: OvlResult = self._resolve_subscript(
            n,
            cands,
            &args,
            label,
            obj,
            soft,
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        // Member-only resolution, so via_free is false here by
        // construction; assigned from r anyway so the two never drift.
        n->resolved_op = r.decl
        n->op_via_free = r.via_free
        r.ded.bind_from_record(recv)
        if !self.dyn()->check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        self.dyn()->finish_call_args(unwrap!(r.decl), &args, &r)
        n->inout_rivals = r.inout_rivals
        // Already through the receiver's generic args: bind_from_record
        // seeded r.ded, and call_result_type substitutes a dependent
        // result through it.
        var rt: *Type? = self.dyn()->call_result_type(unwrap!(r.decl), &r)
        // call_result_type registers a generic winner's instance, so
        // EmitIR spells its arguments rather than leaving them to
        // C++ deduction (resolve_user_op's order).
        n->op_instance = r.instance
        // A result still dependent ends unknown, as a call's does
        // (CallTyping): returned bare, the node finished in no terminal
        // state and ExprTyper ICE'd. One that failed to infer is errored.
        if rt == &null {
            self.dyn()->mark_untyped_use(n, unwrap!(r.decl))
            return &null
        }

        // A C++ `operator[]` (std::unordered_map, ...) already returns
        // the place as `T&`, and one returning a real `T*` means the
        // pointer: its result is taken as declared. Decided by the
        // declaring TU, not by the result's shape, for that reason.
        var oc:   *ASTContext? = NameLookup::ctx_of(unwrap!(r.decl))
        var *otu?              = if (oc != &null) => (oc->tu) else => &null
        if otu != &null && otu->is_foreign {
            // Only a reference result is a place. A by-value result (a
            // const `operator[]` returning a struct, `int operator[]`) is
            // a temporary, as a call's is: typed an lvalue, `c[0] = 2`
            // converted 2 to the element struct (SC028E) and a same-typed
            // write passed Sema, to be clang's error or a write into a
            // copy. A dependent or unresolved result keeps the lvalue
            // reading: whether it is a reference is the instance's to say.
            n->value_category = Expr::ValueCategory::LValue
            var rc: *Type? = canon_unqual(rt)
            if rc != &null
                && (!rc->is_dependent())
                && (!isa<CXXLValueRefType>(rc))
                && !isa<CXXRValueRefType>(rc) {
                n->value_category = Expr::ValueCategory::RValue
            }

            return rt
        }

        // A Kairo place returns `*T` / `*const T` and the subscript IS
        // the T it points to, an lvalue, const if the pointer was. Any
        // other result is a value operator: the subscript is that
        // value, an rvalue, so `&b[0..1]` is the ordinary
        // address-of-rvalue error.
        var *fd = cast<FunctionDecl>(unwrap!(r.decl))
        if OperatorFacts::is_place(fd) {
            n->value_category = Expr::ValueCategory::LValue
            var place: *Type? = self.dyn()->tu.pointee(rt)
            if place == &null {
                kairo::std::ice_fail(
                    "MemberTyping: place `op []` without a pointee; OperatorFacts::is_place disagrees",
                )
            }

            return place
        }

        n->value_category = Expr::ValueCategory::RValue
        return rt
    }

    /// Overload resolution of `n`'s operator among `cands`. A subscript
    /// ranks on the unsafe axis as a call does (OverloadResolution::
    /// call_expr): `unsafe v[i]`, the prefix written directly on it, takes
    /// the unsafe form, and a bare one never does.
    priv fn _resolve_subscript(self,
                               n:           *SubscriptExpr,
                               cands:       *[*Decl],
                               args:        *[ArgInfo],
                               const label: string,
                               obj:         *Type?,
                               soft:        bool) -> OvlResult {
        var outer_call: *Expr? = self.dyn()->ovl.call_expr
        self.dyn()->ovl.call_expr      = n
        self.dyn()->ovl.soft_subscript = soft
        var r: OvlResult = self.dyn()->ovl.resolve(
            cands,
            args,
            true,
            n->range,
            label.copy(),
            obj,
        )

        self.dyn()->ovl.call_expr      = outer_call
        self.dyn()->ovl.soft_subscript = false
        return r
    }

    /// The receiver a subscript's `op []` is chosen against: `recv` (the
    /// container, unqualified) carrying the object's const `obj_q`, so a
    /// const container offers only its `const self` overload (the
    /// unqualified receiver let the `self` overload win in Sema and clang
    /// pick again from the real object, CL001E on every write). Today the
    /// object's constness is the whole decision; whatever else chooses the
    /// form of a subscript belongs here too.
    priv fn _subscript_receiver(self, recv: *Type?, obj_q: u8) -> *Type? {
        return self._with_object_const(recv, obj_q)
    }

    /// `t`, the type of a field or tuple element, as read from an object
    /// whose cv is `obj_q`: const when the object is. A member of
    /// reference type names another object, whose const is its own.
    priv fn _member_of_object(self, t: *Type?, obj_q: u8) -> *Type? {
        if t == &null || isa<CXXLValueRefType>(t) || isa<CXXRValueRefType>(t) {
            return t
        }

        return self._with_object_const(t, obj_q)
    }

    /// `t`, const when the object's quals `obj_q` are: an element of a
    /// const container, or the receiver that container is.
    priv fn _with_object_const(self, t: *Type?, obj_q: u8) -> *Type? {
        if t == &null || (obj_q & QUAL_CONST) == 0 {
            return t
        }

        return self.dyn()->sc->types->qualified(t, QUAL_CONST)
    }

    /// # the split subscript

    /// `e` is used as `ctx` (a SUB_* value): marks every subscript it
    /// reaches (place_subscript) before it is typed, so a split subscript
    /// selects its form once, when it is typed. Writing `x[i].a` or
    /// `x[i][j]` writes `x[i]`, and a softer use only prefers the place form
    /// there.
    fn mark_subscript_use(self, e: *Expr, ctx: u8) {
        var c           = ctx
        var cur: *Expr? = place_subscript(e)
        while cur != &null {
            var s: *SubscriptExpr = unwrap!(subscript_of(cur))
            // A STORE mark is the assignment statement's own: the write
            // it is keeps it, and writes the container.
            if s->place_ctx != SUB_STORE && (s->place_ctx == SUB_READ || c == SUB_WRITE) {
                s->place_ctx = c
            }

            if c != SUB_WRITE && c != SUB_RECV {
                c = SUB_SOFT
            }

            cur = place_subscript(s->base)
        }
    }

    /// `x[i]` on a split subscript: `gets` are its `op []` (read) forms,
    /// `sets` its `op []=` forms (place forms and setters), `obj` the
    /// receiver with the container's const. The form is the use's
    /// (SubscriptExpr::place_ctx), never a fallback from the other: a read
    /// never calls `op []=` and a write never calls `op []`, so the type's
    /// const pair does not decide, and neither does the return type. `value` is the right side of the plain `=` statement `n` is the whole
    /// left side of (STORE), or null.
    priv fn _type_split_subscript(self,
                                  n:     *SubscriptExpr,
                                  bt:    *Type?,
                                  recv:  *Type,
                                  obj:   *Type,
                                  gets:  *[*Decl],
                                  sets:  *[*Decl],
                                  value: *Expr?) -> *Type? {
        var ctx        = n->place_ctx
        var recv_const = canon_has_const(obj)
        // A safe read form exists: a use that only prefers the place form (or
        // stores through a setter) could have taken it, so an unsafe-only
        // place form it lands on may be a mistake and gets no fix-it.
        var read_safe = false
        for var i: usize = 0; i < gets->size(); ++i {
            var *gf? = dyn_cast<FunctionDecl>((*gets)[i])
            if gf != &null && !gf->is_unsafe() {
                read_safe = true
            }
        }

        // A setter that failed its own signature rules is left with the
        // place forms: it is no candidate for a store.
        var places:  [*Decl]
        var setters: [*Decl]
        for var i: usize = 0; i < sets->size(); ++i {
            var *sf? = dyn_cast<FunctionDecl>((*sets)[i])

            if sf != &null && OperatorFacts::is_subscript_setter(sf) && !sf->is_poisoned() {
                setters.push((*sets)[i])
            } else {
                places.push((*sets)[i])
            }
        }

        if ctx == SUB_STORE {
            // The setter where one takes this index and this value; with no
            // place form to fall back to, the setters' own overload error.
            // A const container is the write's error below either way.
            // An anonymous initializer takes its type from the place it is
            // assigned to; as an argument it has none. With a place form to
            // go through it is left untouched for that.
            var targeted = value != &null
                && places.size() > 0
                && isa_and_present<AnonInitializerExpr>(
                    self.dyn()->tu.strip_parens(value),
                )

            if setters.size() > 0 && value != &null && !recv_const && !targeted {
                var sargs: [ArgInfo]
                sargs.push(self.dyn()->arg_info(n->index))
                sargs.push(self.dyn()->arg_info(value))
                var *so = obj
                // The place forms may take the nullable as it is: a proven
                // place is read for the setters, an unproven one is left to
                // the form that resolves.
                self.dyn()->narrow_args(
                    &setters,
                    &sargs,
                    true,
                    so,
                    &null,
                    &null,
                    false,
                )

                if places.size() == 0
                    || self.dyn()->ovl.any_viable(
                        unsafe &setters,
                        &sargs,
                        true,
                        &null,
                        &null,
                        so,
                    ) {
                    return self._type_subscript_store(
                        n,
                        recv,
                        obj,
                        &setters,
                        &sargs,
                        read_safe,
                    )
                }
            }

            ctx          = SUB_WRITE
            n->place_ctx = SUB_WRITE
        }

        var place = ctx == SUB_WRITE || (ctx != SUB_READ && !recv_const)
        // A softer use prefers the place form only where one takes this
        // index: the forms are per index type, so `var t = b[0..2]` with a
        // read range form and no place one is the read it can be. A write
        // has no such fallback.
        if place && ctx != SUB_WRITE {
            var probe: [ArgInfo]
            probe.push(self.dyn()->arg_info(n->index))
            var *ro = obj
            self.dyn()->narrow_args(
                &places,
                &probe,
                true,
                ro,
                &null,
                &null,
                false,
            )

            if !self.dyn()->ovl.any_viable(
                unsafe &places,
                &probe,
                true,
                &null,
                &null,
                ro,
            ) {
                place = false
            }
        }

        if place && recv_const {
            self.dyn()->type_of(n->index, &null)
            self._const_split_write(n)
            return &null
        }

        if place {
            if places.size() == 0 {
                self.dyn()->type_of(n->index, &null)
                self._missing_place_form(n, bt, &setters)
                return &null
            }

            return self._type_subscript_op(
                n,
                bt,
                recv,
                obj,
                &places,
                "op []=",
                read_safe && ctx != SUB_WRITE,
            )
        }

        if gets->size() == 0 {
            self.dyn()->type_of(n->index, &null)
            self._missing_read_form(n, bt, sets)
            return &null
        }

        return self._type_subscript_op(n, bt, recv, obj, gets, "op []")
    }

    /// `x[k] = v` through the setter form: `setters` against `args`, the
    /// index and the value. The node is the place the statement stores to:
    /// an lvalue of the value parameter's type, with the setter as its
    /// operator, which OperatorLowering turns into one call with the
    /// assignment's right side.
    priv fn _type_subscript_store(self,
                                  n:       *SubscriptExpr,
                                  recv:    *Type,
                                  obj:     *Type,
                                  setters: *[*Decl],
                                  args:    *[ArgInfo],
                                  soft:    bool) -> *Type? {
        if !self.dyn()->narrow_args(setters, args, true, obj) {
            self.dyn()->poison_only(n)
            return &null
        }

        var r: OvlResult = self._resolve_subscript(
            n,
            setters,
            args,
            "op []=",
            obj,
            soft,
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        n->resolved_op = r.decl
        n->op_via_free = r.via_free
        r.ded.bind_from_record(recv)
        if !self.dyn()->check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        self.dyn()->finish_call_args(unwrap!(r.decl), args, &r)
        n->inout_rivals = r.inout_rivals
        // Registers a generic winner's instance, as _type_subscript_op does.
        self.dyn()->call_result_type(unwrap!(r.decl), &r)
        n->op_instance = r.instance
        var *fd             = cast<FunctionDecl>(unwrap!(r.decl))
        var vp: *ParamDecl? = null
        for var i: usize = 0; i < fd->params.size(); ++i {
            if !is_null_addr(fd->params[i]) && !fd->params[i]->is_self {
                vp = fd->params[i]
            }
        }

        var unsafe *vt = self.dyn()->param_slot_type(fd, &r, vp)
        if vt == &null && args->size() > 1 && (*args)[1].expr != &null {
            vt = unwrap!((*args)[1].expr)->type_
        }

        if vt == &null {
            self.dyn()->mark_unknown(n)
            return &null
        }

        n->value_category = Expr::ValueCategory::LValue
        return vt
    }

    /// SC355E: a use that needs a place (a compound assignment, `++`, a
    /// member written through, an assignment whose result is read) on a
    /// type whose `op []=` is only the setter form. The setter stores a
    /// whole value; it hands out nothing to update in place.
    priv fn _missing_place_form(self, n: *SubscriptExpr, bt: *Type?, setters: *[*Decl]) {
        if !n->is_poisoned() {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC355E,
                n->range.start,
                f"{self._use_text(n)} needs a place here, and '{self.dyn()->tu.str(bt)}' declares only the setter form of 'op []='; declare the place form, 'fn op []= (self, k: K) -> *V'",
            )

            b.first(n->range)
            if setters->size() > 0 && !is_null_addr((*setters)[0]) {
                var d = (*setters)[0]
                b.note(
                    DiagCode(DiagID::SC355N),
                    d->range.start,
                    "the setter form is declared here; it serves a plain 'x[k] = v' statement",
                )->child_first(d->range)
            }

            b.emit()
        }

        self.dyn()->poison_only(n)
    }

    /// `x[i]` as source text for a message, or a description when it is
    /// long or spans lines.
    priv fn _use_text(self, n: *SubscriptExpr) -> string {
        var t = self.dyn()->sc->ctx->get_spelling(n->range)
        if t.size() == 0 || t.size() > 40 {
            return "the subscript"
        }

        for var i: usize = 0; i < t.size(); ++i {
            if t[i] == ('\n' as u8) || t[i] == ('\r' as u8) {
                return "the subscript"
            }
        }

        return "\x27" + t + "\x27"
    }

    /// SC279E: a read of a split subscript whose type declares only the
    /// place form. No fallback: `op []=` may do what a read must
    /// not (insert a key, mark its owner changed).
    priv fn _missing_read_form(self, n: *SubscriptExpr, bt: *Type?, sets: *[*Decl]) {
        if !n->is_poisoned() {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC279E,
                n->range.start,
                f"'{self.dyn()->tu.str(bt)}' declares no read subscript 'op []'; {self._use_text(n)} here is a read",
            )

            b.first(n->range)
            if sets->size() > 0 && !is_null_addr((*sets)[0]) {
                var d    = (*sets)[0]
                var *df? = dyn_cast<FunctionDecl>(d)

                var only = "only the place form, 'op []=', is declared"
                if df != &null && OperatorFacts::is_subscript_setter(df) {
                    only = "only the setter form of 'op []=' is declared"
                }

                b.note(DiagCode(DiagID::SC279N), d->range.start, only.copy())->child_first(
                    d->range,
                )
            }

            b.emit()
        }

        self.dyn()->poison_only(n)
    }

    /// A write through a split subscript of a const container: `op []=`
    /// takes `self`, and the read form is no fallback for a write.
    /// Named after the container when a const binding is what made it
    /// const, with the `var` fix-it on a local. A container reached
    /// through fields of a const binding (`c.items[0]`) or of what a
    /// pointer to const points to (`pc->items[0]`) keeps the place in the
    /// message, and the note points at that binding.
    priv fn _const_split_write(self, n: *SubscriptExpr) {
        if n->is_poisoned() {
            return
        }

        var b0:  *Expr? = self.dyn()->tu.strip_parens(n->base)
        var d:   *Decl? = null
        var *id?        = dyn_cast_if_present<NamedIdentExpr>(b0)
        if id != &null {
            d = id->resolved_decl
        }

        var *vd? = if (d != &null) => (dyn_cast<VariableDecl>(d)) else => &null
        var *pd? = if (d != &null) => (dyn_cast<ParamDecl>(d)) else => &null
        var nm   = ""
        var at   = SourceRange::invalid()
        if vd != &null && vd->is_const() {
            nm = self.dyn()->sc->ctx->get_spelling(vd->name)
            at = vd->name.range
        } else if pd != &null && pd->is_const {
            nm = self.dyn()->sc->ctx->get_spelling(pd->name)
            at = pd->name.range
        }

        var direct = nm.size() > 0
        var by_ptr = false
        if !direct {
            var unsafe *od = self.dyn()->const_root(n, &by_ptr)
            if od != &null {
                vd = dyn_cast_if_present<VariableDecl>(od)
                pd = dyn_cast_if_present<ParamDecl>(od)
                if vd != &null {
                    nm = self.dyn()->sc->ctx->get_spelling(vd->name)
                    at = vd->name.range
                } else if pd != &null {
                    nm = self.dyn()->sc->ctx->get_spelling(pd->name)
                    at = pd->name.range
                }
            }
        }

        var msg = f"cannot write through {self._use_text(n)}: its container is const, and 'op []=' takes 'self'"
        if direct {
            msg = f"cannot write an element of '{nm}': '{nm}' is const, and 'op []=' takes 'self'"
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC071E,
            n->range.start,
            msg.copy(),
        )

        b.first(n->range)
        if at.is_valid() {
            var why = if (by_ptr) => ("declared as a pointer to const here")
                      else => "declared const here"
            b.note(at.start, f"'{nm}' {why}")->child_first(at)
        }

        // The pointee's const has no keyword to edit.
        if vd != &null
            && nm.size() > 0
            && (!by_ptr)
            && vd->storage == StorageClass::Const
            && vd->storage_kw.is_valid() {
            b.fix(
                vd->storage_kw,
                "var",
                "declare it with \x27var\x27 to make it assignable",
            )
        }

        b.emit()
        self.dyn()->poison_only(n)
    }

    /// The method call through `ce` resolved to `w`: a split subscript at
    /// the root of its receiver (`x[i].m()`, `x[i].f.m()`), typed with the
    /// place form while the method was unknown (SUB_RECV), keeps it only if
    /// `w` takes `self`; otherwise the use is a read, and moves to the read
    /// form (`.` reaches the element itself: it never reads through a
    /// pointer, and `->` is not marked a receiver at all). The
    /// two forms name one element (OperatorSignatureCheck::_agree), so only
    /// const changes, and nothing the call resolved against.
    fn settle_receiver_subscript(self, ce: *ChainExpr?, w: *Decl?) {
        if ce == &null || ce->base == &null || ce->steps.size() == 0 {
            return
        }

        var upto = ce->steps.size() - 1
        if ce->steps.get(upto)->access_kind != ChainExpr::AccessKind::Dot
            || !member_path(unwrap!(ce), upto) {
            return
        }

        // Through a conversion of the receiver, the conversion is what
        // takes the element, not the member found on its result.
        var *hop? = ce->steps.get(upto)->hop_conv
        self._settle_walk(
            ce->base,
            self._takes_self(if (hop != &null) => (hop) else => w),
            ce,
        )
    }

    /// `for e in x[i]`: as settle_receiver_subscript, for the iteration's
    /// `op in` `w` (RangedForStmt::iter_op). Null is an iteration with no
    /// user operator (an array, a slice): a read.
    fn settle_iterable_subscript(self, iterable: *Expr, w: *Decl?) {
        self._settle_walk(iterable, self._takes_self(w), iterable)
    }

    /// `x[i](a)`: as settle_receiver_subscript, for the function object's
    /// `op ()` `w` (CallExpr::functor_op). Null is a `fn` value: a read.
    fn settle_object_subscript(self, callee: *Expr, w: *Decl?) {
        self._settle_walk(callee, self._takes_self(w), callee)
    }

    /// `w` is a method taking a mutable `self`. Null (no method was
    /// chosen: a `fn` value called through a field, an error) is a read.
    priv fn _takes_self(self, w: *Decl?) -> bool {
        var *wf? = if (w != &null) => (dyn_cast<FunctionDecl>(w)) else => &null
        return wf != &null
            && wf->is_method()
            && !wf->is_const()
            && wf->params.size() > 0
            && !is_null_addr(wf->params[0])
            && !wf->params[0]->is_const
    }

    /// Every subscript mark_subscript_use reached from `e` as a receiver, in
    /// the same walk, keeps the place form when `keep`, else moves to the
    /// read form. What its `op []` or `op []=` may write is told to the flow
    /// here, once the form is known (ExprTyper leaves a receiver's out).
    /// `whole` is the expression `e` was found in.
    priv fn _settle_walk(self, e: *Expr?, keep: bool, whole: *Expr?) {
        var on:  [*Expr]
        var cur: *Expr?  = place_subscript(e)
        while cur != &null {
            var s: *SubscriptExpr = unwrap!(subscript_of(cur))
            if s->place_ctx == SUB_RECV {
                on.push(unwrap!(cur))
            }

            cur = place_subscript(s->base)
        }

        for var i: usize = 0; !keep && i < on.size(); ++i {
            var s: *SubscriptExpr = unwrap!(subscript_of(on[i]))
            if self._holds_place_form(s) {
                self._demote(s, subscript_prefix(on[i]))
            }
        }

        for var i = on.size(); i > 0; --i { // the innermost ran first.
            self.dyn()->flow.receiver_settled(unwrap!(subscript_of(on[i - 1])), whole)
        }
    }

    /// `s` was typed with the place form while it was only a receiver.
    priv fn _holds_place_form(self, s: *SubscriptExpr) -> bool {
        if s->place_ctx != SUB_RECV || s->resolved_op == &null || s->is_poisoned() {
            return false
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(s->resolved_op)
        return f != &null && OperatorFacts::is_subscript_set(f)
    }

    /// Moves `s`, typed with the place form, to the read form: its
    /// container first when that was a receiver's container too
    /// (`x[i][j].get()` reads `x[i]` as well). In place: the base and the
    /// index are typed already and stay so. `pre`: the `unsafe` prefix `s`
    /// is written under (subscript_prefix), null for a bare one. The read
    /// form is chosen under that prefix again, and the prefix is what the
    /// read form makes of `s`.
    priv fn _demote(self, s: *SubscriptExpr, pre: *Expr?) {
        var prefixed                 = pre != &null
        var bs:      *SubscriptExpr? = subscript_of(s->base)
        if bs != &null && self._holds_place_form(unwrap!(bs)) {
            self._demote(unwrap!(bs), subscript_prefix(s->base))
        }

        s->place_ctx = SUB_READ
        var bt: *Type? = s->base->type_
        if bt == &null {
            return
        }

        if self.dyn()->tu.nullable_inner(bt) != &null {
            bt = self.dyn()->tu.nullable_inner(bt)
        }

        while true {
            var u: *Type? = canon_unqual(bt)
            if isa_and_present<CXXLValueRefType>(u) {
                bt = cast<CXXLValueRefType>(unwrap!(u))->referee
                continue
            }

            if isa_and_present<CXXRValueRefType>(u) {
                bt = cast<CXXRValueRefType>(unwrap!(u))->referee
                continue
            }

            break
        }

        var obj_q = canon_quals(bt)
        bt = canon_unqual(bt)
        var recv: *Type? = self.dyn()->tu.strip_nullable(bt)
        var is_range = !is_null_addr(s->index)
            && isa_and_present<RangeExpr>(self.dyn()->tu.strip_parens(s->index))
        var array_range = is_range && self.dyn()->tu.element_of(bt) != &null
        if array_range {
            recv = self.dyn()->tu.array_view(s->base->type_)
        }

        if recv == &null {
            return
        }

        var gets:  [*Decl]
        var sets:  [*Decl]
        var bound: [*Type] = self.dyn()->bound_scopes(recv)

        if bound.size() > 0 {
            for var i: usize = 0; i < bound.size(); ++i {
                self.dyn()->ml.lookup(
                    bound[i],
                    DeclName::op_name(
                        TokenKind::OpLSquare,
                        TokenKind::OpRSquare,
                    ),
                    &gets,
                )

                self.dyn()->ml.lookup(
                    bound[i],
                    DeclName::subscript_set_name(),
                    &sets,
                )
            }
        } else {
            self.dyn()->ml.lookup(
                recv,
                DeclName::op_name(TokenKind::OpLSquare, TokenKind::OpRSquare),
                &gets,
            )

            self.dyn()->ml.lookup(recv, DeclName::subscript_set_name(), &sets)
        }

        if gets.size() == 0 {
            self._missing_read_form(s, unwrap!(bt), &sets)

            return
        }

        var obj: *Type? = if (array_range) => (recv) else => self._subscript_receiver(recv, obj_q)
        var target:       *Expr? = s
        var outer_target: *Expr? = null
        if prefixed {
            outer_target = self.dyn()->ovl.enter_unsafe(target)
        }

        var *t? = self._type_subscript_op(s, unwrap!(bt), recv, obj, &gets, "op []")
        if prefixed {
            self.dyn()->ovl.leave_unsafe(outer_target)
        }

        if t == &null {
            if !s->is_poisoned() {
                self.dyn()->poison_only(s)
            }

            return
        }

        s->type_ = t
        if pre != &null {
            pre->type_          = t
            pre->value_category = s->value_category
        }
    }

    fn type_subscript(self, n: *SubscriptExpr, expected: *Type?) -> *Type? {
        // The right side of the `=` statement this subscript is the whole
        // left side of (OperatorTyping::type_assign). Taken before the base
        // and the index are typed: a statement nested in them has its own.
        var store_value: *Expr? = null
        if n->place_ctx == SUB_STORE {
            store_value             = self.dyn()->store_value
            self.dyn()->store_value = &null
        }

        // Marked before the base is typed: an unknown base returns early, and
        // its open range index (`self.dyn()->xs()[1..]`) is still an index.
        var ri: *RangeExpr? = dyn_cast_if_present<RangeExpr>(
            self.dyn()->tu.strip_parens(n->index),
        )

        if ri != &null {
            ri->as_index = true
        }

        var outer_recv: *Expr? = self.dyn()->ovl.chain_receiver
        self.dyn()->ovl.chain_receiver = n->base
        var bt: *Type? = self.dyn()->type_of(n->base, &null)
        self.dyn()->ovl.chain_receiver = outer_recv
        // An unknown base (`self.dyn()->xs[i]`, a field of a duck parameter)
        // still has an index to type: left alone, a call inside it
        // (`xs[xs.size() - 1]`) reaches codegen untyped and ICEs "unbound
        // callee" instead of being spelled per instance.
        if self.dyn()->propagate(n, n->base) {
            self.dyn()->type_of(n->index, &null)
            return &null
        }

        if bt == &null {
            self.dyn()->type_of(n->index, &null)
            return &null
        }

        // `xs[i]` on a nullable reads its value (Compiler/Spec/Nullables.md#narrowed-reads).
        if self.dyn()->tu.nullable_inner(bt) != &null {
            bt = self.dyn()->require_value(n->base)
            if bt == &null {
                self.dyn()->poison_only(n)
                self.dyn()->type_of(n->index, &null)
                return &null
            }
        }

        // A C++ reference is its referee. `m[2][1]` subscripts what the
        // inner `op []` returned, `array<i32, 2>&`, and member lookup has no
        // table for a reference type: unstripped, every chained subscript
        // into an imported container was SC103E "has no subscript operator".
        while true {
            var u: *Type? = canon_unqual(bt)
            if isa_and_present<CXXLValueRefType>(u) {
                bt = cast_present<CXXLValueRefType>(u)->referee
                continue
            }

            if isa_and_present<CXXRValueRefType>(u) {
                bt = cast_present<CXXRValueRefType>(u)->referee
                continue
            }

            break
        }

        // Kept before the strip: an element of a const array, vector or map
        // is const, and a const container's `op []` is its `const self` one.
        var obj_q = canon_quals(bt)
        bt = canon_unqual(bt)

        var is_range = !is_null_addr(n->index)
            && isa_and_present<RangeExpr>(self.dyn()->tu.strip_parens(n->index))
        var usize_t: *Type? = self.dyn()->tu.builtin(BuiltinKind::USize)

        // `a[i..j]` on an array is the slice's: the array is viewed as
        // `[T;]` (the conversion an argument would take) and Slice's range
        // `op []` does the rest. OperatorLowering wraps the base in the view.
        var recv: *Type? = self.dyn()->tu.strip_nullable(bt)
        var array_range = is_range && self.dyn()->tu.element_of(bt) != &null
        if array_range {
            var view: *Type? = self.dyn()->tu.array_view(n->base->type_)
            if view == &null {
                self.dyn()->missing_lang_item(
                    n,
                    to_string(WellKnownType::Slice),
                )

                return &null
            }

            recv = view
        }

        // A `: type` parameter has no members to ask: its `op []` is each
        // instance's, as its other operators are, so the subscript stays
        // untyped and the backend checks it per instance.
        if self.dyn()->tu.duck_param(recv) {
            self.dyn()->type_of(n->index, &null)
            self.dyn()->mark_unknown(n)
            return &null
        }

        // `v[i]` on a lane vector or mask: the builtin element access, the
        // lane type (`bool` for a mask), a place when `v` is.
        var *lane_v? = as_lane(bt)
        if lane_v != &null && !is_range {
            var lit: *Type? = self.dyn()->value_if_proven(
                n->index,
                self.dyn()->type_of(n->index, usize_t),
            )

            if self.dyn()->propagate(n, n->index) {
                return &null
            }

            if lit != &null && !self.dyn()->tu.is_integer(lit) {
                self.dyn()->fail(
                    n->index,
                    DiagID::SC103E,
                    f"index must be an integer, not '{self.dyn()->tu.str(lit)}'",
                )

                self.dyn()->poison_only(n)
                return &null
            }

            n->value_category = if (n->base->value_category == Expr::ValueCategory::LValue) => (Expr::ValueCategory::LValue)
                                else => Expr::ValueCategory::RValue
            return self._with_object_const(
                lane_elem_of(self.dyn()->sc, unwrap!(lane_v)),
                obj_q,
            )
        }

        // user `op []`. A builtin container's own `op []` wins as any
        // record's does: the shapes below are only what a vector, map or
        // string that declares NO `op []` falls back to. One that declares
        // some, none of which takes the index, gets the ordinary overload
        // error rather than the shape: a declared set is the type's whole
        // subscript surface, and a silent fallback would hide the mistake.
        // An array, tuple or pointer has no members to ask.
        if self.dyn()->tu.kind_of(bt) == BuiltinKind::COUNT {
            var has_shape = self.dyn()->tu.is_vector_like(bt)
                || self.dyn()->tu.is_map_like(bt)
                || self.dyn()->tu.is_string(bt)
            var no_members = self.dyn()->tu.element_of(bt) != &null
                || self.dyn()->tu.is_tuple(bt)
                || self.dyn()->tu.pointee(bt) != &null
            if !no_members || array_range {
                var cands: [*Decl]
                var sets:  [*Decl]
                var sub_name = DeclName::op_name(
                    TokenKind::OpLSquare,
                    TokenKind::OpRSquare,
                )

                var set_name = DeclName::subscript_set_name()
                // A bounded parameter has no members of its own: its `op []`
                // is a bound's requirement, as a binary operator's is
                // (OperatorTyping::_gather), which sends the call through the
                // interface's witness (Compiler/Spec/Witnesses.md#call-sites), or a `derives`
                // bound's base's own `op []`, an ordinary member. `op []=`
                // the same way.
                var bound: [*Type] = self.dyn()->bound_scopes(recv)

                if bound.size() > 0 {
                    for var i: usize = 0; i < bound.size(); ++i {
                        self.dyn()->ml.lookup(bound[i], sub_name, &cands)
                        self.dyn()->ml.lookup(bound[i], set_name, &sets)
                    }
                } else {
                    self.dyn()->ml.lookup(recv, sub_name, &cands)
                    self.dyn()->ml.lookup(recv, set_name, &sets)
                }

                // An array's slice view is a fresh value; the view's own
                // element type already carries the array's const.
                var obj: *Type? = if (array_range) => (recv)
                                  else => self._subscript_receiver(recv, obj_q)
                if sets.size() > 0 {
                    return self._type_split_subscript(
                        n,
                        bt,
                        unwrap!(recv),
                        unwrap!(obj),
                        &cands,
                        &sets,
                        store_value,
                    )
                }

                if cands.size() > 0 || !has_shape || array_range {
                    return self._type_subscript_op(n, bt, recv, obj, &cands)
                }
            }
        }

        // builtin shapes
        if self.dyn()->tu.is_tuple(bt) {
            self.dyn()->type_of(n->index, &null)
            self.dyn()->fail(
                n,
                DiagID::SC103E,
                "tuples are indexed with '.0', '.1', ..., not '[]'",
            )

            return &null
        }

        var kt: *Type? = null
        var vt: *Type? = null
        if self.dyn()->tu.map_key_value(bt, &kt, &vt) {
            self.dyn()->type_of(n->index, kt)
            if !self.dyn()->check_convertible(n->index, kt) {
                self.dyn()->poison_only(n)
                return &null
            }

            n->value_category = Expr::ValueCategory::LValue
            return self._with_object_const(vt, obj_q)
        }

        var elem: *Type? = self.dyn()->tu.container_elem(bt)
        // A pointer's const is the pointer's, not its pointee's: `p[i]`
        // through a `const p: *T` is a mutable `T`.
        var through_ptr = false
        if elem == &null && self.dyn()->tu.pointee(bt) != &null {
            elem        = self.dyn()->tu.pointee(bt)
            through_ptr = true
            // `p[i]` is `*(p + i)`: a written `*void` has no element, as `*p`
            // has none (SC070E there too). A generic `*T` is dependent here.
            if self.dyn()->tu.is_void(elem) {
                self.dyn()->type_of(n->index, &null)
                self.dyn()->fail(
                    n,
                    DiagID::SC070E,
                    f"cannot index '{self.dyn()->tu.str(bt)}': 'void' has no element to read",
                )

                return &null
            }
        }

        if elem == &null && self.dyn()->tu.is_string(bt) {
            elem = self.dyn()->tu.builtin(BuiltinKind::Char)
        }

        if elem == &null {
            self.dyn()->type_of(n->index, &null)
            self.dyn()->fail(
                n,
                DiagID::SC103E,
                f"'{self.dyn()->tu.str(bt)}' cannot be indexed",
            )

            return &null
        }

        if is_range {
            self.dyn()->type_of(n->index, &null)
            // a slice of a container is the container type (the runtime views
            // it): a new value, not storage.
            n->value_category = Expr::ValueCategory::RValue
            return bt
        }

        // A nullable place proven non-null here indexes as its value
        // (Compiler/Spec/Nullables.md#narrowed-reads); one not proven stays
        // the nullable, which is no integer.
        var it: *Type? = self.dyn()->value_if_proven(
            n->index,
            self.dyn()->type_of(n->index, usize_t),
        )

        if self.dyn()->propagate(n, n->index) {
            return &null
        }

        if it != &null && !self.dyn()->tu.is_integer(it) {
            self.dyn()->fail(
                n->index,
                DiagID::SC103E,
                f"index must be an integer, not '{self.dyn()->tu.str(it)}'",
            )

            self.dyn()->poison_only(n)
            return &null
        }

        n->value_category = Expr::ValueCategory::LValue
        if through_ptr {
            return elem
        }

        return self._with_object_const(elem, obj_q)
    }
}
