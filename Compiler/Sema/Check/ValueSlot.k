/// --- The Kairo Project ----------------------- Sema/Check/ValueSlot.k --- ///
///
/// A compile-time value in the type of the generic value parameter it fills.
///
///   \detail
///     A value node (TypeExpr, is_value) is built before anything is typed, so a
///     literal in it has no type: `1.5` is a float of no width, `3` an integer.
///     The parameter gives it one, as a variable's declared type does: `1.5`
///     fills an `f32` parameter as the f32 nearest to it, and `3` fills an f64
///     one as 3.0. Once typed, float arithmetic, comparisons and the bool
///     operators fold (ConstEval::value_node), so two spellings of one value are
///     one node and one instance.
///
///     What a slot holds, per parameter type:
///
///       integer, `char`   the exact integer (value_arg).
///       `bool`, `byte`    the integer cast to the type (ConstEval::scalar_node).
///       f16 to f128      the value's text (ValueOp::Float).
///       a lane vector,   a list (ValueOp::List) with one value per lane,
///       mask, array,     element or field, each in the form its own type
///       tuple, struct    gives it here.
///       an eval class    the list of its bases' and fields' values, which its
///                        constructor is run for (built()).
///       anything else    the node as built: an enum variant.
///
///     A value the backend computes (an eval fn's call, an operator over a value
///     parameter) keeps its expression, with the literals in it typed. So does a
///     constructor call whose fields a generic parameter decides.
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

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::BuiltValue
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
    decl_generic_params,
    decl_is_imported,
}
import AST::LangItems::tuple_field_name
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    LaneVectorType,
    QUAL_CONST,
    RecordType,
    builtin_info,
    canon_quals,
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
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    StructDecl,
    VariableDecl,
}
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    NullableType,
    PointerType,
    TypeExpr,
    ValueOp,
}
import AST::VisibilityFacts::default_visibility_of
import AST::ZeroSized::{
    ZstVerdict,
    zst_verdict,
}
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ConstEval::ConstEval
import Sema::Check::EvalUsage::has_eval_ctor
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::Conversion::literal_fits_int
import Sema::Type::LaneRules::as_lane
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// shortcut: a written list in a value has at most this many elements, each is
/// spelled in every name of the instance; raise it once names are hashed.
pub
const LIST_MAX: u64 = 1024

/// Why a value does not fill a slot: which diagnostic it is.
pub enum SlotMiss derives u8 {
    None = 0,
    Kind,  ///< the value is of another type.
    Range, ///< the type cannot hold it.
    Shape, ///< the type is a class that is no structural value (structural()).
    Gap,   ///< no rule says which instance it names yet.
    Run,   ///< its constructor does not compute it at compile time (built()).
}

pub class ValueSlot {
    pub var  sc: *SemaContext = unset_ptr<SemaContext>()
    priv var tu: TypeUtil
    priv var ce: ConstEval

    /// The last failure of fit() or pair(), `why` completing "this
    /// argument is ...".
    pub var miss: SlotMiss = SlotMiss::None
    pub var why:  string
    /// Of SlotMiss::Run: where in the constructor it stopped, and why.
    pub var run_at:  SourceRange = SourceRange::invalid()
    pub var run_why: string

    fn ValueSlot(self) { }

    pub fn ValueSlot(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
        self.ce = ConstEval(sc)
    }

    /// The diagnostic for `miss`.
    pub fn diag(self) -> DiagID {
        if self.miss == SlotMiss::Range {
            return DiagID::SC193E
        }

        if self.miss == SlotMiss::Shape {
            return DiagID::SC183E
        }

        if self.miss == SlotMiss::Run {
            return DiagID::SC192E
        }

        return if (self.miss == SlotMiss::Gap) => (DiagID::SC116E) else => DiagID::SC028E
    }

    /// The note for `miss`, on the diagnostic that says it: the line of the
    /// constructor that has no value.
    pub fn explain(self, b: *DiagBuilder) {
        if self.miss == SlotMiss::Run && self.run_at.is_valid() {
            b->note(
                DiagCode(DiagID::SC192N),
                self.run_at.start,
                self.run_why.copy(),
            )->child_first(self.run_at)
        }
    }

    /// `v` with a constructor call in it run: `P(1, 2)` is the object
    /// `P { x: 1, y: 2 }`, one node for one value. `v` itself when it is no
    /// such call, and while a generic parameter decides what the call gives.
    /// Null (`miss`, `why`) when it gives no value at compile time. An eval
    /// fn's call is its value too (_computed).
    pub fn built(self, v: *Type) -> *Type? {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value || self.sc->value_oracle == &null {
            return v
        }

        // a part of an object braces wrote is run too: `P { x: f(1) }` beside a
        // `P(f(1))`
        var call = e->vop == ValueOp::Call && !isa_and_present<FunctionDecl>(e->vdecl)
        var parts = e->vop == ValueOp::List
            && e->is_computed()
            && has_eval_ctor(self.sc, self.tu.record_decl(e->vty))
        if !call && !parts {
            return self._computed(unwrap!(e))
        }

        var out = BuiltValue()
        var *x? = unwrap!(self.sc->value_oracle)->build(unwrap!(e), &out)
        if x != &null {
            return x
        }

        if out.depends {
            return v
        }

        self.run_at  = out.at
        self.run_why = out.why.copy()
        return self._miss(
            SlotMiss::Run,
            f"{self.tu.str(v)}, which its constructor does not compute at compile time: {out.why}",
        )
    }

    /// `e`, a node that calls an eval fn or reads an eval binding, as the
    /// value the walk computes: `three()` is `3`, so `[i32; three()]` is
    /// `[i32; 3]` and `B<three()>` is `B<3>`. What the walk leaves short of a
    /// value (a body it cannot run, a size the backend decides, a generic
    /// parameter) keeps its form, which is then its identity: never a guess,
    /// and one answer for the build (CanonicalTypeStore::settle). Null when
    /// nothing can compute it (BuiltValue::wrong).
    priv fn _computed(self, e: *TypeExpr) -> *Type? {
        if e->is_dependent() {
            return e
        }

        if self.divides_by_zero(e) {
            return self._miss(
                SlotMiss::Run,
                f"{self.tu.str(e)}, which divides by zero",
            )
        }

        if !ValueSlot::_defers(e, false) {
            return e
        }

        var out = BuiltValue()
        var *x? = unwrap!(self.sc->value_oracle)->build(e, &out)
        if x == &null && out.wrong {
            self.run_at  = out.at
            self.run_why = out.why.copy()
            return self._miss(
                SlotMiss::Run,
                f"{self.tu.str(e)}, which has no value at compile time: {out.why}",
            )
        }

        return self._settled(e, x)
    }

    /// What names `e` in a type once the walk gave `x` for it, null for
    /// nothing: the first answer in the build.
    priv fn _settled(self, e: *TypeExpr, x: *Type?) -> *Type {
        var whole = x != &null
            && !unwrap!(x)->is_dependent()
            && !ValueSlot::_defers(unwrap!(x), true)
        return self.sc->types->settle(e, if whole => (unwrap!(x)) else => e)
    }

    /// Argument `n` of a call for a parameter of type `want`, whose operators
    /// were computed to `x`, null when that failed: a call that keeps its form
    /// is named by its arguments, so each has one form too.
    pub fn argument(self, n: *Type, x: *Type?, want: *Type?) -> *Type {
        var *w? = canon_unqual(want)
        if n->is_dependent() || w == &null || !ValueSlot::_defers(n, false) {
            return if (x != &null) => (unwrap!(x)) else => n
        }

        // keyed by the type too, which decides what the operators give:
        // `f() / 2` of an f64. A node of its own, no argument is a `(` cast
        var ops: [*Type]
        ops.push(n)
        var *k = self.sc->types->value_expr(
            ValueOp::Cast,
            TokenKind::OpLParen,
            &null,
            unsafe &ops,
            w,
        )

        return self.sc->types->settle(
            cast<TypeExpr>(k),
            if (x != &null) => (unwrap!(x)) else => n,
        )
    }

    /// `v` is an integer division or remainder by zero, or its operators have
    /// one in them: no value, whatever computes it. One beside `&&` or `||`
    /// may never be reached, and what a cast or a call makes a float of is
    /// one: infinity is a value.
    pub fn divides_by_zero(self, v: *Type) -> bool {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value || self.tu.is_float(e->vty) {
            return false
        }

        if e->vop != ValueOp::Binary && e->vop != ValueOp::Unary && e->vop != ValueOp::Cast {
            return false
        }

        if e->vop == ValueOp::Binary
            && (e->vtok == TokenKind::OpSlash || e->vtok == TokenKind::OpPercent) {
            var *by? = dyn_cast<TypeExpr>(e->vops[1])
            var *of? = dyn_cast<TypeExpr>(e->vops[0])
            if by != &null
                && by->is_exact()
                && by->vmag == 0
                && !(of != &null && of->is_float())
                && !self.tu.is_float(self.type_of(e->vops[0])) {
                return true
            }
        }

        if e->vtok == TokenKind::OpAmpAmp || e->vtok == TokenKind::OpPipePipe {
            return false
        }

        for var i: usize = 0; i < e->vops.size(); ++i {
            if self.divides_by_zero(e->vops[i]) {
                return true
            }
        }

        return false
    }

    /// `v` holds a node the value walk computes, an eval fn's call or an eval
    /// binding's read; with `sizes`, also one only the backend computes (a
    /// size, an alignment, a lane count).
    priv static fn _defers(v: *Type, sizes: bool) -> bool {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value {
            return false
        }

        var k    = e->vop
        var call = k == ValueOp::Call && isa_and_present<FunctionDecl>(e->vdecl)
        var read = k == ValueOp::Decl
            && (isa_and_present<VariableDecl>(e->vdecl) || isa_and_present<FieldDecl>(e->vdecl))
        var size = sizes
            && (k == ValueOp::SizeOf || k == ValueOp::AlignOf || k == ValueOp::LaneCount)
        if call || read || size {
            return true
        }

        for var i: usize = 0; i < e->vops.size(); ++i {
            if ValueSlot::_defers(e->vops[i], sizes) {
                return true
            }
        }

        return false
    }

    /// `t` is a builtin type a generic value parameter may have.
    pub fn scalar_type(self, t: *Type?) -> bool {
        var k = self.tu.kind_of(t)
        if k == BuiltinKind::COUNT {
            return false
        }

        return k == BuiltinKind::Bool
            || k == BuiltinKind::Byte
            || k == BuiltinKind::Char
            || builtin_info(k)->is_integer()
            || builtin_info(k)->is_backend_float()
    }

    /// A value of array type `a` names an instance by its elements: it has
    /// some, and their size is not zero.
    static fn holds_array(a: *FixedArrayType) -> bool {
        return !a->is_incomplete
            && !a->runtime_extent
            && (a->extent_param != &null || a->size_bits > 0)
            && zst_verdict(a->element) != ZstVerdict::Yes
    }

    /// `tok` gives a `bool` whatever its operands are.
    static fn gives_bool(tok: TokenKind) -> bool {
        return tok == TokenKind::OpEqualEqual
            || tok == TokenKind::OpExclaimEqual
            || tok == TokenKind::OpLess
            || tok == TokenKind::OpLessEqual
            || tok == TokenKind::OpGreater
            || tok == TokenKind::OpGreaterEqual
            || tok == TokenKind::OpAmpAmp
            || tok == TokenKind::OpPipePipe
            || tok == TokenKind::OpExclaim
    }

    /// `v` is a float literal no type was given to.
    static fn untyped_float(v: *Type) -> bool {
        var *t? = dyn_cast<TypeExpr>(v)
        return t != &null && t->is_float() && t->vty == &null
    }

    /// The scalar type of value node `v`. Null when it has none of its own
    /// (a literal) and when it is not a scalar or not known yet (an enum
    /// variant, an object, a name whose type is inferred later). `sub`: read
    /// through it, for the type of a parameter that names another
    /// (`<T, eval V: T>`).
    pub fn type_of(self, v: *Type, sub: *Substitution? = null) -> *Type? {
        var t:  *Type? = null
        var *g?        = dyn_cast<GenericParamType>(v)
        if g != &null {
            t = ValueSlot::_param_type(unwrap!(g))
            if t != &null && sub != &null && t->is_dependent() {
                t = sub->substitute(t)
            }

            return self._scalar(t)
        }

        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value {
            return &null
        }

        match e->vop {
            case ValueOp::Float, ValueOp::Cast {
                t = e->vty
            } case ValueOp::LaneCount, ValueOp::SizeOf, ValueOp::AlignOf {
                t = self.tu.builtin(BuiltinKind::USize)
            } case ValueOp::Decl, ValueOp::Call, ValueOp::Member, ValueOp::Element {
                t = self._named_type(unwrap!(e))
            } case ValueOp::Unary {
                if e->vtok == TokenKind::OpExclaim {
                    t = self.tu.builtin(BuiltinKind::Bool)
                } else {
                    t = if (e->vty != &null) => (e->vty) else => self.type_of(e->vops[0], sub)
                }
            } case ValueOp::Binary {
                if ValueSlot::gives_bool(e->vtok) {
                    t = self.tu.builtin(BuiltinKind::Bool)
                } else if e->vty != &null {
                    t = e->vty
                } else {
                    t = self.type_of(e->vops[0], sub)
                    if t == &null {
                        t = self.type_of(e->vops[1], sub)
                    }
                }
            }
            default { }
        }

        return self._scalar(t)
    }

    /// The node of operator `k` over `ops`. Arithmetic keeps the type it
    /// computes at, `ty` or else its operands': an integer fold wraps at it,
    /// and the backend's form is chosen by it. It is `T` for an `N: T`.
    pub fn arith(self, vk: ValueOp, k: TokenKind, ops: unsafe *[*Type], ty: *Type?) -> *Type {
        var *t? = ty
        if !ValueSlot::gives_bool(k) && k != TokenKind::OpExclaim {
            // a shift is of its left side's type
            var shift = k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
            for var i: usize = 0; i < ops->size() && t == &null && !(shift && i > 0); ++i {
                t = self.operand_type((*ops)[i])
            }
        }

        return self.ce.value_node(vk, k, &null, ops, t)
    }

    /// The number type of value node `v`, or the type parameter it is of.
    pub fn operand_type(self, v: *Type) -> *Type? {
        var t:  *Type? = null
        var *g?        = dyn_cast<GenericParamType>(v)
        var *e?        = dyn_cast<TypeExpr>(v)
        if g != &null {
            t = ValueSlot::_param_type(unwrap!(g))
        } else if e != &null
            && e->is_value
            && (e->vop == ValueOp::Cast || e->vop == ValueOp::Unary || e->vop == ValueOp::Binary) {
            t = e->vty
        } else if e != &null
            && e->is_value
            && (e->vop == ValueOp::Member || e->vop == ValueOp::Element) {
            t = self._named_type(unwrap!(e))
        }

        var *c? = canon_unqual(t)
        if isa_and_present<GenericParamType>(c) {
            return c
        }

        t = self.type_of(v)
        return if (self.tu.is_integer(t) || self.tu.is_float(t)) => (t) else => &null
    }

    priv fn _scalar(self, t: *Type?) -> *Type? {
        var *u? = canon_unqual(t)
        return if (self.scalar_type(u)) => (u) else => &null
    }

    /// Argument `v0` as a value parameter of type `want` holds it (the file
    /// header). Null, with `miss` and `why` set, when it cannot. While
    /// `want` is dependent the check waits for the instance (_later).
    ///
    /// `read`: `want` was read through arguments (`<T, eval V: T>`), so the
    /// parameter's own declaration could not be checked for it
    /// (EvalUsageChecking).
    pub fn fit(self, v0: *Type, want: *Type?, read: bool = false) -> *Type? {
        self.miss = SlotMiss::None
        self.why  = ""
        var *bv? = self.built(v0)
        if bv == &null {
            return &null
        }

        var *v  = unwrap!(bv)
        var *w? = canon_unqual(want)
        if w == &null {
            return v
        }

        // A field, or a constant, that is an array: the parameter's argument is
        // the array's record, which takes the elements.
        var *raw? = self._raw_array(v)
        var *a?   = dyn_cast<FixedArrayType>(w)
        if raw != &null
            && (w->is_dependent() || a != &null && ValueSlot::holds_array(unwrap!(a))) {
            var *l? = self._written_out(
                v,
                if (a != &null) => (unwrap!(a)) else => unwrap!(raw),
            )

            return if (l != &null && w->is_dependent()) => (self._later(
                       unwrap!(l),
                       unwrap!(w),
                   ))
                   else => l
        }

        if w->is_dependent() {
            return self._later(v, unwrap!(w))
        }

        if !self.scalar_type(w) {
            return self._object(v, unwrap!(w), read)
        }

        // an array, a list, an object or a variant is no scalar; an imported
        // enum may convert, as C++ says
        var *o? = if (self.type_of(v) == &null) => (self.value_type(v)) else => &null
        var str = isa<TypeExpr>(v) && cast<TypeExpr>(v)->vop == ValueOp::Str
        if ValueSlot::untyped_list(v)
            || str
            || o != &null && !o->is_dependent() && !decl_is_imported(self.tu.record_decl(o)) {
            return self._miss(
                SlotMiss::Kind,
                if (o != &null) => (f"a '{self.tu.str(o)}', not a '{self.tu.str(w)}'")
                else => f"{self.tu.str(v)}, not a '{self.tu.str(w)}'",
            )
        }

        var *t? = self.typed(v, unwrap!(w))
        if t == &null {
            return &null
        }

        var *te? = dyn_cast<TypeExpr>(t)
        if te == &null {
            return t
        }

        var *e = unwrap!(te)
        if self.tu.is_integer(w) {
            var *s? = e->scalar()
            if s != &null {
                e = unwrap!(s)
            }

            if e->is_exact() && !self.ce.fits(self.ce.make(e->vneg, e->vmag), w) {
                return self._miss(
                    SlotMiss::Range,
                    f"{self.tu.str(e)}, which a '{self.tu.str(w)}' cannot hold",
                )
            }

            return e
        }

        return e
    }

    /// `v` as an element or a field of type `w`. There `true` is no integer,
    /// as in any list or struct literal; a whole argument may be one (typed).
    pub fn fit_part(self, v: *Type, w: *Type?) -> *Type? {
        if w != &null && self.tu.is_integer(w) && self.tu.is_bool(self.type_of(v)) {
            return self._miss(
                SlotMiss::Kind,
                f"a 'bool', not a '{self.tu.str(w)}'",
            )
        }

        // C++ takes an array there by its elements, at a type the instance
        // gives too.
        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(w))
        if a != &null {
            var *e? = dyn_cast<TypeExpr>(v)
            if e == &null || e->vop != ValueOp::List {
                return self._written_out(v, unwrap!(a))
            }

            if e->vty == &null && a->is_dependent() && a->has_number() {
                return self._list(unwrap!(e), unwrap!(a))
            }
        }

        return self.fit(v, w)
    }

    /// The type of `v`, a constant, a field or an element that is an array; null
    /// for any other value. A parameter's is its record already.
    priv fn _raw_array(self, v: *Type) -> *FixedArrayType? {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null
            || !e->is_value
            || e->vop != ValueOp::Decl && e->vop != ValueOp::Member && e->vop != ValueOp::Element {
            return &null
        }

        return dyn_cast_if_present<FixedArrayType>(self.value_type(v))
    }

    /// Array value `v`, no list, as the list of its elements at array type
    /// `w`: `[A[0], A[1]]`, an element of a written out one the value itself.
    priv fn _written_out(self, v: *Type, w: *FixedArrayType) -> *Type? {
        var *t? = self.value_type(v)
        var *a? = dyn_cast_if_present<FixedArrayType>(t)
        if t != &null && !t->is_dependent() && !w->is_dependent() && t != canon_unqual(w)
            || a != &null && a->has_number() && w->has_number() && a->size_bits != w->size_bits {
            return self._miss(
                SlotMiss::Kind,
                f"a '{self.tu.str(t)}', not a '{self.tu.str(w)}'",
            )
        }

        // shortcut: an array whose length the instance gives has no elements
        // to name yet; needs a node for the whole copy
        if a == &null || !a->has_number() || !w->has_number() || a->size_bits > LIST_MAX {
            return self._miss(
                SlotMiss::Gap,
                f"the array {self.tu.str(v)}, whose elements are not written out; that is not yet supported here",
            )
        }

        var ops: [*Type]
        for var i: u64 = 0; i < a->size_bits as u64; ++i {
            var *x? = self.element(v, self.sc->types->value_arg(false, i))
            var *o? = if (x != &null) => (self.fit_part(unwrap!(x), w->element)) else => &null
            if o == &null {
                return &null
            }

            ops.push(o)
        }

        return self.list_of(unsafe &ops, w)
    }

    /// `v` for a slot whose type `w` names a generic parameter. A literal is
    /// converted to `w` implicitly, a Cast under `{`: substitution fits it
    /// once `w` is known, and the backend's `T{1.5}` refuses a value that a
    /// `T` cannot hold.
    priv fn _later(self, v: *Type, w: *Type) -> *Type {
        var list = ValueSlot::untyped_list(v)
        if !list && (!isa<GenericParamType>(w) || v->is_dependent()) {
            return v
        }

        if self.type_of(v) == &null && self._object_type(v) != &null {
            return v
        }

        return self._implicit(v, w)
    }

    /// `v` converted to `w` where an instance gives its value: the Cast under
    /// `{` that substitution folds when it fits.
    priv fn _implicit(self, v: *Type, w: *Type) -> *Type {
        var ops: [*Type]
        ops.push(v)
        return self.sc->types->value_expr(
            ValueOp::Cast,
            TokenKind::OpLBrace,
            &null,
            unsafe &ops,
            w,
        )
    }

    /// Whether `v`, which substitution or deduction put in a slot of type
    /// `want`, is a value of it, the parts of a list and the arguments of a
    /// call in it included; `miss` and `why` when not. `read` as in fit().
    pub fn holds(self, v: *Type, want: *Type?, read: bool = false) -> bool {
        if v->is_dependent() {
            return true
        }

        if !self._in_range(v) {
            return false
        }

        var *e? = dyn_cast<TypeExpr>(v)
        if e != &null && e->is_value && e->vop == ValueOp::Cast && e->vtok == TokenKind::OpLBrace {
            return self.fit(e->vops[0], e->vty, true) != &null
        }

        // a member of an object whose constructor fails has no value either
        var *o? = e
        while o != &null
            && o->is_value
            && (o->vop == ValueOp::Member || o->vop == ValueOp::Element) {
            o = dyn_cast<TypeExpr>(o->vops[0])
        }

        if o != e && o != &null && self.built(unwrap!(o)) == &null {
            return false
        }

        if e != &null && e->is_value && (e->vop == ValueOp::Call || e->vop == ValueOp::List) {
            var parts: [*Type]
            var typed = e->vop == ValueOp::List
                && e->vty != &null
                && self.parts(unwrap!(canon_unqual(e->vty)), &parts)
                && parts.size() == e->vops.size()
            // a call's explicit generic arguments lead its operands
            var at = if (e->vop == ValueOp::Call) => (e->vmag as usize) else => 0
            for var i: usize = at; i < e->vops.size(); ++i {
                var part: *Type? = null
                if typed {
                    part = parts[i]
                }

                if !self.holds(e->vops[i], part) {
                    return false
                }
            }

            // in a slot, not an argument of a call: that is written out as it is
            return want == &null || self.built(v) != &null
        }

        var *w? = canon_unqual(want)
        if w == &null || w->is_dependent() || !read && !self.scalar_type(w) {
            return true
        }

        return self.fit(v, w, read) != &null
    }

    /// Every element `v` reads is one its array has: the `A[N]` of a generic
    /// body is checked at the instance.
    priv fn _in_range(self, v: *Type) -> bool {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value {
            return true
        }

        for var i: usize = 0; i < e->vops.size(); ++i {
            if !self._in_range(e->vops[i]) {
                return false
            }
        }

        return e->vop != ValueOp::Element || self.element(e->vops[0], e->vops[1]) != &null
    }

    /// `v` for a slot of concrete type `w`, no scalar: a plain enum's
    /// variant, or an object of an eval class.
    priv fn _object(self, v: *Type, w: *Type, read: bool) -> *Type? {
        if ValueSlot::untyped_list(v) {
            return self._list(cast<TypeExpr>(v), w)
        }

        if as_lane(w) != &null {
            return self._same(v, w)
        }

        if isa<FixedArrayType>(w) {
            if !ValueSlot::holds_array(cast<FixedArrayType>(w)) {
                return self._miss(
                    SlotMiss::Gap,
                    f"a value of type '{self.tu.str(w)}', which has no element to name it by",
                )
            }

            // a constant whose type is not known yet (_raw_array)
            var *ve? = dyn_cast<TypeExpr>(v)
            if ve != &null && (ve->vop == ValueOp::Decl || ve->vop == ValueOp::Member) {
                return self._miss(
                    SlotMiss::Gap,
                    f"the array {self.tu.str(v)}, whose elements are not written out; that is not yet supported here",
                )
            }

            return self._same(v, w)
        }

        var *rd? = self.tu.record_decl(w)
        var en   = isa_and_present<EnumDecl>(rd) && !cast<EnumDecl>(unwrap!(rd))->is_adt
        if !en && !isa_and_present<ClassDecl>(rd) && !isa_and_present<StructDecl>(rd) {
            if !read {
                return v
            }

            return self._miss(
                SlotMiss::Gap,
                f"a value of type '{self.tu.str(w)}', which is not yet supported",
            )
        }

        var *t? = self._object_type(v)
        if t == &null {
            t = self.type_of(v)
        }

        var *e? = dyn_cast<TypeExpr>(v)
        if t == &null && e != &null && (e->is_exact() || e->is_float() || e->vop == ValueOp::Str) {
            return self._miss(
                SlotMiss::Kind,
                f"{self.tu.str(v)}, not a '{self.tu.str(w)}'",
            )
        }

        if t != &null && !t->is_dependent() && t != w && !self._one_record(unwrap!(t), w) {
            return self._miss(
                SlotMiss::Kind,
                f"a '{self.tu.str(t)}', not a '{self.tu.str(w)}'",
            )
        }

        if read && !en {
            var bad        = ""
            var at: *Decl? = null
            self.structural(w, &bad, &at, 0)
            if bad.size() > 0 {
                return self._miss(
                    SlotMiss::Shape,
                    f"a '{self.tu.str(w)}', which is no compile-time value: {bad}",
                )
            }
        }

        return v
    }

    /// The types the elements of a list of aggregate type `w` have, in order,
    /// to `out`: a lane vector's lanes (`bool` for a mask), a fixed array's
    /// elements, a tuple's or a struct's fields, a class's bases and then its
    /// fields. False when `w` is none.
    pub fn parts(self, w: *Type, out: *[*Type]) -> bool {
        var *lv? = as_lane(w)
        if lv != &null {
            var k     = if (lv->is_mask) => (BuiltinKind::Bool) else => lv->lane
            var *lane = unwrap!(self.tu.builtin(k))
            for var i: usize = 0; i < (lv->lanes as usize); ++i {
                out->push(lane)
            }

            return true
        }

        var *fa? = dyn_cast<FixedArrayType>(w)
        if fa != &null {
            if !fa->has_number() || fa->size_bits > LIST_MAX {
                return false
            }

            for var i: usize = 0; i < (fa->size_bits as usize); ++i {
                out->push(fa->element)
            }

            return true
        }

        var bases = self.bases_of(w)
        for var i: usize = 0; i < bases.size(); ++i {
            out->push(bases[i])
        }

        var fields = self.fields_of(w)
        if fields.size() == 0 {
            return bases.size() > 0
        }

        var sub = Substitution(self.sc)
        sub.bind_from_record(w)
        for var i: usize = 0; i < fields.size(); ++i {
            var *t? = if (fields[i]->type_ != &null) => (unwrap!(fields[i]->type_)->canonical) else => &null
            var *s? = if (t != &null) => (sub.substitute(t)) else => &null
            if s == &null {
                return false
            }

            out->push(s)
        }

        return true
    }

    /// The classes class type `w` derives, each read through `w`'s arguments,
    /// in the order written; empty for any other type.
    pub fn bases_of(self, w: *Type) -> [*Type] {
        var out: [*Type]
        if !isa_and_present<ClassDecl>(self.tu.record_decl(w)) {
            return out
        }

        var sub   = Substitution(self.sc)
        var edges = decl_bases(self.sc->record_body(w))
        for var i: usize = 0; i < edges.size(); ++i {
            var *b? = sub.base_through(w, edges.get(i))
            var *d? = self.tu.record_decl(b)
            if isa_and_present<ClassDecl>(d) || isa_and_present<StructDecl>(d) {
                out.push(unwrap!(b))
            }
        }

        return out
    }

    /// The stored fields of struct, tuple or class type `w`, in declaration
    /// order, none a base's; empty for any other type.
    pub fn fields_of(self, w: *Type) -> [*FieldDecl] {
        var out: [*FieldDecl]
        var *rd?              = self.tu.record_decl(w)
        if !isa_and_present<StructDecl>(rd) && !isa_and_present<ClassDecl>(rd) {
            return out
        }

        var *body? = self.sc->record_body(w)
        var fields = decl_fields(if (body != &null) => (body) else => rd)
        for var i: usize = 0; i < fields.size(); ++i {
            if !is_null_addr(fields[i]) && !fields[i]->is_static() && !fields[i]->is_eval() {
                out.push(fields[i])
            }
        }

        return out
    }

    /// `v`, a list nothing typed (`[1, 2]` or `(1, true)`), at aggregate type
    /// `w`: one element for each part of `w`, fitted to it.
    priv fn _list(self, v: *TypeExpr, w: *Type) -> *Type? {
        var parts: [*Type]
        var tuple          = v->vtok == TokenKind::OpLParen
        var said           = if (tuple) => ("a tuple") else => "a list"
        if tuple != self.tu.is_tuple(w)
            || isa_and_present<ClassDecl>(self.tu.record_decl(w))
            || !self.parts(w, &parts) {
            return self._miss(
                SlotMiss::Kind,
                f"{said}, not a '{self.tu.str(w)}'",
            )
        }

        if v->vops.size() != parts.size() {
            return self._miss(
                SlotMiss::Kind,
                f"{said} of {v->vops.size()}, and a '{self.tu.str(w)}' has {parts.size()}",
            )
        }

        var ops: [*Type]
        for var i: usize = 0; i < parts.size(); ++i {
            var slot = ValueSlot(self.sc)
            var *o?  = slot.fit_part(v->vops[i], parts[i])
            if o == &null {
                self.run_at  = slot.run_at
                self.run_why = slot.run_why.copy()
                return self._miss(
                    slot.miss,
                    f"{said} whose element {i} is {slot.why}",
                )
            }

            ops.push(o)
        }

        return self.list_of(unsafe &ops, w)
    }

    /// The value of aggregate type `w` made of `ops`, each fitted already.
    pub fn list_of(self, ops: unsafe *[*Type], w: *Type) -> *Type {
        return self.sc->types->value_expr(
            ValueOp::List,
            TokenKind::TkUnknown,
            &null,
            ops,
            w,
        )
    }

    /// `v` is a list nothing typed.
    static fn untyped_list(v: *Type) -> bool {
        var *e? = dyn_cast<TypeExpr>(v)
        return e != &null && e->is_value && e->vop == ValueOp::List && e->vty == &null
    }

    /// `v`, no list literal, as lane vector, mask or fixed array `w`.
    priv fn _same(self, v: *Type, w: *Type) -> *Type? {
        var *e? = dyn_cast<TypeExpr>(v)
        var *t? = self.value_type(v)
        if t != &null {
            if canon_unqual(t) == w || t->is_dependent() {
                return v
            }

            return self._miss(
                SlotMiss::Kind,
                f"a '{self.tu.str(t)}', not a '{self.tu.str(w)}'",
            )
        }

        // a name or call whose type is not known yet is the backend's
        if e == &null || e->vop == ValueOp::Decl || e->vop == ValueOp::Call {
            return v
        }

        return self._miss(
            SlotMiss::Kind,
            f"{self.tu.str(v)}, not a '{self.tu.str(w)}'",
        )
    }

    /// The type of any value node that has one.
    pub fn value_type(self, v: *Type) -> *Type? {
        var *t? = self.type_of(v)
        if t != &null {
            return t
        }

        var *g? = dyn_cast<GenericParamType>(v)
        var *e? = dyn_cast<TypeExpr>(v)
        if g != &null {
            return canon_unqual(ValueSlot::_param_type(unwrap!(g)))
        }

        t = self._object_type(v)
        if t != &null || e == &null || !e->is_value {
            return t
        }

        if e->vop == ValueOp::List {
            return canon_unqual(e->vty)
        }

        return canon_unqual(self._named_type(unwrap!(e)))
    }

    /// `a` and `b` name one record that is no generic's instance.
    priv fn _one_record(self, a: *Type, b: *Type) -> bool {
        var *ra? = dyn_cast<RecordType>(a)
        var *rb? = dyn_cast<RecordType>(b)
        return ra != &null
            && rb != &null
            && ra->args.size() == 0
            && rb->args.size() == 0
            && NameLookup::representative(ra->decl) == NameLookup::representative(
                rb->decl,
            )
    }

    /// The type of a value node that is a plain enum's variant, an eval
    /// class's object, or a name or call of such a type. Null for a scalar
    /// and when the type is not known yet.
    priv fn _object_type(self, v: *Type) -> *Type? {
        var t:  *Type? = null
        var *g?        = dyn_cast<GenericParamType>(v)
        var *e?        = dyn_cast<TypeExpr>(v)
        if g != &null {
            t = ValueSlot::_param_type(unwrap!(g))
        } else if e != &null
            && e->is_value
            && e->vop == ValueOp::Call
            && !isa_and_present<FunctionDecl>(e->vdecl) {
            t = if (e->vty != &null) => (e->vty) else => self.record_of(e->vdecl)
        } else if e != &null && e->is_value && e->vop == ValueOp::List {
            t = e->vty
        } else if e != &null && e->is_value && isa_and_present<EnumVariantDecl>(e->vdecl) {
            var *dc? = unwrap!(e->vdecl)->semantic_dc
            t = if (dc != &null) => (self.record_of(dc->dc_owner)) else => &null
        } else if e != &null && e->is_value {
            t = self._named_type(unwrap!(e))
        }

        var *u? = canon_unqual(t)
        return if (isa_and_present<RecordType>(u)) => (u) else => &null
    }

    /// The type of record `d`; null for a generic one, whose arguments say.
    pub fn record_of(self, d: *Decl?) -> *Type? {
        var *rep? = NameLookup::representative(d)
        if rep == &null || decl_generic_params(rep).size() > 0 {
            return &null
        }

        var a: [*Type]
        return self.sc->types->record(rep, unsafe &a)
    }

    /// The declared type of value parameter `g`.
    priv static fn _param_type(g: *GenericParamType) -> *Type? {
        var gps = decl_generic_params(g->owner)
        var ix  = g->param_index as usize
        if ix >= gps.size() || is_null_addr(gps[ix]) || gps[ix]->value_type == &null {
            return &null
        }

        return unwrap!(gps[ix]->value_type)->canonical
    }

    /// The declared type of the constant `e` names, of the eval fn it calls, or
    /// of the field or element it reads.
    priv fn _named_type(self, e: *TypeExpr) -> *Type? {
        if e->vop == ValueOp::Element {
            var *a? = dyn_cast_if_present<FixedArrayType>(
                self.value_type(e->vops[0]),
            )

            return if (a != &null) => (a->element) else => &null
        }

        var t: *Type? = null
        if e->vop == ValueOp::Decl && isa_and_present<VariableDecl>(e->vdecl) {
            t = cast<VariableDecl>(unwrap!(e->vdecl))->type_
        } else if e->vop == ValueOp::Decl && isa_and_present<FieldDecl>(e->vdecl) {
            t = cast<FieldDecl>(unwrap!(e->vdecl))->type_
        } else if e->vop == ValueOp::Call && isa_and_present<FunctionDecl>(e->vdecl) {
            t = cast<FunctionDecl>(unwrap!(e->vdecl))->return_type
        } else if e->vop == ValueOp::Member {
            t = cast<FieldDecl>(unwrap!(e->vdecl))->type_
        }

        var *c? = if (t != &null) => (t->canonical) else => &null
        if e->vop != ValueOp::Member || c == &null || !c->is_dependent() {
            return c
        }

        var sub = Substitution(self.sc)
        sub.bind_from_record(self._object_type(e->vops[0]))
        return sub.substitute(c)
    }

    /// Field `name` of object node `v0` (`P.first` of `<T, eval P: Pair<T>>`)
    /// as a node; null when it is no object with such a field. `named`: the
    /// field itself, not the value a struct literal wrote for it.
    pub fn member(self, v0: *Type, const name: string, named: bool = false) -> *Type? {
        // one that gives no value stays a read of the call, the backend's
        var *bv? = self.built(v0)
        var *v   = if (bv != &null) => (unwrap!(bv)) else => v0
        // A tuple nothing typed has no record to find a field in: its parts
        // are `_0`, `_1`, ... in order.
        if ValueSlot::untyped_list(v) && cast<TypeExpr>(v)->vtok == TokenKind::OpLParen {
            var *tup = cast<TypeExpr>(v)
            for var i: usize = 0; i < tup->vops.size(); ++i {
                if tuple_field_name(i) == name {
                    return tup->vops[i]
                }
            }

            return &null
        }

        var *t? = self._object_type(v)
        if t == &null {
            return &null
        }

        var *body? = self.sc->record_body(t)
        var fields = decl_fields(
            if (body != &null) => (body) else => self.tu.record_decl(t),
        )

        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() || f->is_eval() || self.tu.decl_name(f) != name {
                continue
            }

            // a struct literal's field is the value written for it
            var *e? = dyn_cast<TypeExpr>(v)
            if !named && e != &null && e->is_value && e->vop == ValueOp::List {
                var own = self.fields_of(unwrap!(t))
                var at  = self.bases_of(unwrap!(t)).size()
                for var k: usize = 0; k < own.size() && at + k < e->vops.size(); ++k {
                    if own[k] == f {
                        return e->vops[at + k]
                    }
                }
            }

            var ops: [*Type]
            ops.push(v)
            return self.sc->types->value_expr(
                ValueOp::Member,
                TokenKind::TkUnknown,
                f,
                unsafe &ops,
                &null,
            )
        }

        return &null
    }

    /// Element `at` of array value `v` (`A[0]`) as a node: the value itself where
    /// `v` is written out, else a read of it. Null (`miss`, `why`) when `v` is
    /// no array, or has no such element. `named` as in member().
    pub fn element(self, v: *Type, at: *Type, named: bool = false) -> *Type? {
        self.miss = SlotMiss::None
        self.why  = ""
        var *l? = dyn_cast<TypeExpr>(v)
        if l != &null && (!l->is_value || l->vop != ValueOp::List) {
            l = &null
        }

        var *t? = self.value_type(v)
        var *a? = dyn_cast_if_present<FixedArrayType>(t)
        if a == &null && (l == &null || t != &null || l->vtok == TokenKind::OpLParen) {
            return self._miss(
                SlotMiss::Kind,
                f"an element of {self.tu.str(v)}, which is no array here",
            )
        }

        var *it? = self.type_of(at)
        if ValueSlot::untyped_float(at)
            || it != &null && !self.tu.is_integer(it)
            || self._object_type(at) != &null {
            return self._miss(
                SlotMiss::Kind,
                f"an element at {self.tu.str(at)}, which is no integer",
            )
        }

        var n = u64::MAX
        if l != &null {
            n = l->vops.size() as u64
        } else if a != &null && a->has_number() {
            n = a->size_bits as u64
        }

        var *i? = dyn_cast<TypeExpr>(at)
        if i != &null && i->is_exact() {
            if i->vneg || i->vmag >= n {
                var of = if (t != &null) => (self.tu.str(t)) else => self.tu.str(v)
                return self._miss(
                    SlotMiss::Range,
                    f"element {self.tu.str(at)} of a '{of}', which has {n}",
                )
            }

            if l != &null && !named {
                return l->vops[i->vmag as usize]
            }
        }

        var ops: [*Type]
        ops.push(v)
        ops.push(at)
        return self.sc->types->value_expr(
            ValueOp::Element,
            TokenKind::TkUnknown,
            &null,
            unsafe &ops,
            &null,
        )
    }

    /// Member or Element node `v` over `ops`, its operands under a
    /// substitution: the part itself once the object is written out. An
    /// element that is not there stays a node, which holds() refuses.
    pub fn part(self, v: *TypeExpr, ops: unsafe *[*Type]) -> *Type {
        var *x? = if (v->vop == ValueOp::Element) => (self.element(
                      (*ops)[0],
                      (*ops)[1],
                  ))
                  else => self.member((*ops)[0], self.tu.decl_name(v->vdecl))
        if x != &null {
            return unwrap!(x)
        }

        return self.sc->types->value_expr(v->vop, v->vtok, v->vdecl, ops, &null)
    }

    /// `v` with the literals in it typed at scalar type `w`, folded where
    /// that makes it a value; null when `v` is not a `w` (`miss`, `why`).
    /// An operand, unlike a slot, keeps `true` a bool for an integer `w`.
    pub fn typed(self, v: *Type, w: *Type) -> *Type? {
        var *e? = dyn_cast<TypeExpr>(v)
        if e != &null && (e->is_exact() || ValueSlot::untyped_float(v)) {
            return self._typed_literal(unwrap!(e), w)
        }

        // An arithmetic operator is of its operands' type.
        if e != &null
            && e->is_value
            && (e->vop == ValueOp::Unary || e->vop == ValueOp::Binary)
            && !ValueSlot::gives_bool(e->vtok) {
            var ops: [*Type]
            for var i: usize = 0; i < e->vops.size(); ++i {
                var *o? = self.typed(e->vops[i], w)
                if o == &null {
                    return &null
                }

                ops.push(o)
            }

            return self.arith(e->vop, e->vtok, unsafe &ops, e->vty)
        }

        var *t? = self.type_of(v)
        if t == &null || t == w || self.tu.is_integer(t) && self.tu.is_integer(w) {
            return v
        }

        // `Flag<true>` of an integer parameter is 1, as C++ converts it.
        if e != &null && e->scalar() != &null && self.tu.is_integer(w) {
            return v
        }

        return self._miss(
            SlotMiss::Kind,
            f"a '{self.tu.str(t)}', not a '{self.tu.str(w)}'",
        )
    }

    priv fn _typed_literal(self, e: *TypeExpr, w: *Type) -> *Type? {
        if self.tu.is_float(w) {
            var *f? = self.ce.float_of(e, w)
            if f == &null {
                return self._miss(
                    SlotMiss::Range,
                    f"{self.tu.str(e)}, which a '{self.tu.str(w)}' cannot hold",
                )
            }

            return f
        }

        if e->is_float() {
            return self._miss(
                SlotMiss::Kind,
                f"a float, not a '{self.tu.str(w)}'",
            )
        }

        if self.tu.is_integer(w) {
            return e
        }

        if self.tu.is_bool(w) {
            return self._miss(SlotMiss::Kind, "an integer, not a 'bool'")
        }

        // `byte` or `char`, as a variable of it takes the literal
        var bk = cast<BuiltinType>(w)->builtin
        if !literal_fits_int(e->vmag, 0, false, e->vneg, bk, 64) {
            return self._miss(
                SlotMiss::Range,
                f"{self.tu.str(e)}, which a '{self.tu.str(w)}' cannot hold",
            )
        }

        return self.ce.scalar_node(bk, e->vmag)
    }

    /// The operands of a comparison at their one type: the type either has,
    /// f64 for two literals with a float among them. False when they have
    /// two (`miss`, `why`).
    pub fn pair(self, l: *(*Type), r: *(*Type)) -> bool {
        self.miss = SlotMiss::None
        var *t? = self.type_of(*l)
        if t == &null {
            t = self.type_of(*r)
        }

        if t == &null && (ValueSlot::untyped_float(*l) || ValueSlot::untyped_float(*r)) {
            t = self.tu.builtin(BuiltinKind::F64)
        }

        if t == &null {
            return true
        }

        // two integer types have no common one, as in any comparison
        var *u? = self.type_of(*r)
        if u != &null && u != t && self.tu.is_integer(t) && self.tu.is_integer(u) {
            self._miss(
                SlotMiss::Kind,
                f"a '{self.tu.str(u)}' compared with a '{self.tu.str(t)}'",
            )

            return false
        }

        var *x? = self.typed(*l, unwrap!(t))
        var *y? = self.typed(*r, unwrap!(t))
        if x == &null || y == &null {
            return false
        }

        *l = unwrap!(x)
        *r = unwrap!(y)
        return true
    }

    /// `v` as an argument of a call, or a constant's initializer, at type
    /// `want`; a float literal nothing types is an f64, as a variable
    /// initialized with it is. `v` itself when it is not a `want`: the
    /// call's own check reports that.
    pub fn operand(self, v: *Type, want: *Type?) -> *Type {
        var *w? = canon_unqual(want)
        if w != &null && w->is_dependent() {
            return self._later(v, unwrap!(w))
        }

        if ValueSlot::untyped_list(v) {
            var *l? = if (w != &null) => (self.fit(v, w)) else => &null
            return if (l != &null) => (unwrap!(l)) else => v
        }

        if !self.scalar_type(w) {
            w = self.type_of(v)
        }

        if w == &null {
            w = self.tu.builtin(BuiltinKind::F64)
            var *e? = dyn_cast<TypeExpr>(v)
            if e == &null || !self._has_float(v) {
                return v
            }
        }

        var *t? = self.typed(v, unwrap!(w))
        if t == &null {
            return v
        }

        // `C(N)` of an `N: i32` at a `u8` parameter: the instance says
        // whether N fits
        var *vt? = if (t->is_dependent()) => (self.type_of(t)) else => &null
        if vt != &null && vt != w && self.tu.is_integer(vt) && self.tu.is_integer(w) {
            return self._implicit(unwrap!(t), unwrap!(w))
        }

        return unwrap!(t)
    }

    /// An arithmetic expression over literals with a float among them.
    priv fn _has_float(self, v: *Type) -> bool {
        if ValueSlot::untyped_float(v) {
            return true
        }

        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value || (e->vop != ValueOp::Unary && e->vop != ValueOp::Binary) {
            return false
        }

        for var i: usize = 0; i < e->vops.size(); ++i {
            if self._has_float(e->vops[i]) {
                return true
            }
        }

        return false
    }

    /// The first reason record type `t` is not structural, into `why` /
    /// `at`. Its fields come from the decl it takes them from
    /// (SemaContext::record_body: an instance's pattern, or the partial
    /// or explicit spec selected for it), and each field's type is read
    /// through `t`'s arguments: `Cfg<*i32>`'s `x: T` is a `*i32`.
    /// `in_opt`: `t` is held in a nullable somewhere above.
    pub fn structural(self,
                      t:      *Type,
                      why:    *string,
                      at:     *(*Decl?),
                      depth:  u32,
                      in_opt: bool = false) {
        if depth > (8 as u32) {
            return
        }

        var *own? = self.tu.record_decl(t)
        if own == &null {
            return
        }

        var *body? = self.sc->record_body(t)
        var *rd    = if (body != &null) => (body) else => own
        var sub    = Substitution(self.sc)
        sub.bind_from_record(t)

        var tn = self.tu.decl_name(rd)
        var fields:  unsafe *FrozenList<*Declarations::FieldDecl>    = &null
        var methods: unsafe *FrozenList<*Declarations::FunctionDecl> = &null
        if isa<Declarations::ClassDecl>(rd) {
            fields  = unsafe &cast<Declarations::ClassDecl>(rd)->fields
            methods = unsafe &cast<Declarations::ClassDecl>(rd)->methods
        } else if isa<Declarations::StructDecl>(rd) {
            fields  = unsafe &cast<Declarations::StructDecl>(rd)->fields
            methods = unsafe &cast<Declarations::StructDecl>(rd)->methods
        } else {
            return
        }

        var *dt? = ValueSlot::user_dtor(rd)
        if dt != &null {
            *why = f"'{tn}' has a destructor"
            *at  = dt
            return
        }

        // The parameter's own class is built at compile time, so its
        // constructors are `eval`; a field's class needs only to be
        // structural (the builtin string's are constexpr).
        var on = tn.copy()
        for var i: usize = 0; depth == (0 as u32) && i < methods->size(); ++i {
            var *m = (*methods)[i]
            if is_null_addr(m) || m->is_operator || m->is_implicit {
                continue
            }

            if self.tu.decl_name(m) != on {
                continue
            }

            if !m->is_eval() {
                *why = f"a constructor of '{tn}' is not 'eval'"
                *at  = m
                return
            }
        }

        for var i: usize = 0; i < fields->size(); ++i {
            var *f = (*fields)[i]
            if is_null_addr(f) || f->is_static() || f->is_eval() {
                continue
            }

            var fnm = self.sc->ctx->get_spelling(f->name)
            var vis = f->visibility
            if vis == VisibilityKind::None {
                vis = default_visibility_of(f)
            }

            if vis != VisibilityKind::Public {
                *why = f"its field '{fnm}' is not 'pub'"
                *at  = f
                return
            }

            if f->is_mutable {
                *why = f"its field '{fnm}' is 'mutable'"
                *at  = f
                return
            }

            if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
                continue
            }

            // Unread (null) when a parameter stays unbound, as in a
            // dependent `<eval C: Cfg<T>>`: the written type is checked.
            var *raw? = unwrap!(f->type_)->canonical
            var *st?  = sub.substitute(raw)
            var *ft?  = canon_unqual(if (st != &null) => (st) else => raw)
            var *pt?  = dyn_cast_if_present<PointerType>(ft)
            if pt != &null && (canon_quals(pt->pointee) & QUAL_CONST) == 0 {
                *why = f"its field '{fnm}' points to mutable memory"
                *at  = f
                return
            }

            // C++ takes an array or a nullable only when what it holds is
            // structural
            var *held? = ft
            var under  = in_opt
            while held != &null {
                var *arr? = dyn_cast_if_present<FixedArrayType>(held)
                var *opt? = dyn_cast_if_present<NullableType>(held)
                if arr != &null {
                    held = canon_unqual(arr->element)
                } else if opt != &null {
                    under = true
                    held  = canon_unqual(opt->inner)
                } else {
                    break
                }
            }

            var *frd? = self.tu.record_decl(held)
            // builtin string is structural for a value arg, it points at a
            // constant literal object and C++ sees its fields public
            var *fcd? = dyn_cast_if_present<ClassDecl>(frd)
            if fcd != &null && fcd->cxx_structural {
                // only type with a destructor that gets here, so a nullable
                // of it (or of a record holding one) is no literal type
                if under {
                    *why = f"its field '{fnm}' is a 'string' held in a nullable, and a nullable of a type with a destructor is no compile-time value"
                    *at = f
                    return
                }

                continue
            }

            if frd != &null && pt == &null {
                self.structural(unwrap!(held), why, at, depth + (1 as u32), under)
                if why->size() > 0 {
                    var inner = why->copy()
                    *why = f"its field '{fnm}' is a '{self.tu.decl_name(frd)}', and " + inner
                    return
                }
            }
        }
    }

    /// `d`'s user-written `op delete`, or null.
    pub static fn user_dtor(d: *Decl?) -> *Declarations::FunctionDecl? {
        if d == &null {
            return &null
        }

        var ms: unsafe *FrozenList<*Declarations::FunctionDecl> = &null
        if isa<Declarations::ClassDecl>(d) {
            ms = unsafe &cast<Declarations::ClassDecl>(d)->methods
        } else if isa<Declarations::StructDecl>(d) {
            ms = unsafe &cast<Declarations::StructDecl>(d)->methods
        }

        if ms == &null {
            return &null
        }

        for var i: usize = 0; i < ms->size(); ++i {
            var *m = (*ms)[i]
            if is_null_addr(m) || !m->is_operator || m->op_token.size() == 0 {
                continue
            }

            if m->op_token[0].kind != TokenKind::KwFinally {
                continue
            }

            if m->body_kind == Declarations::FnBodyKind::Default {
                continue
            }

            // A constexpr destructor (the string lang item's; NameResolution::
            // _literal_ctor_constexpr) runs in a constant expression, so a
            // compile-time object of the type is constant-destructible.
            if m->is_constexpr() {
                continue
            }

            return m
        }

        return &null
    }

    priv fn _miss(self, m: SlotMiss, const why: string) -> *Type? {
        if self.miss == SlotMiss::None {
            self.miss = m
            self.why  = why.copy()
        }

        return &null
    }
}
