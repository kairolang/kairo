/// --- The Kairo Project ----------------------------- Sema/Type/Cast.k --- ///
///
/// The `as` family. The written target is the result type, always.
///
///   \detail
///     Dispatch on (source, target), first match, no fallthrough:
///
///       1. target = source + const           const cast (one-way); on a
///                                            pointee too, by [conv.qual].
///                                            A drop at any level is an
///                                            error naming `as unsafe *`
///       1a'. `T as T?`                       the implicit wrap; MoveCheck
///                                            moves the operand in
///                                            (TypeCastExpr::nullable_wrap)
///       1c. `T? as U?`, no conversion of     judged as `T as U?`; null kept
///           the nullable's own               (TypeCastExpr::null_lift)
///       2. target is `unsafe *X`             reinterpret; needs unsafe ctx
///                                            unless the conversion is implicit
///          source neither pointer nor int    goes on to 5; SC026E if 5 refuses
///       3. target is `*X`, source `*S`,
///          S/X derives-related               upcast: static, lint redundant
///                                            downcast: ASSERTING, crashes on a
///                                            miss (SC001W), S polymorphic
///       3b. target is `*X`, X a generic      the CRTP downcast: static, no
///           parameter whose `derives`        vtable, no `unsafe`; a `: type`
///           bound reaches S, and S names X   X is C++'s to check (D1)
///           (`Mixin<X>`). S without X         SC091E: a T is an S, but an S
///           (`T derives B` from `*B`)         need not be a T
///       4. target is `*X?`, same relation    checked downcast, null on miss
///       5. static ladder: lattice I/W (lint) / E / U / X -> plain enum <->
///          exact underlying -> `op as` on the source -> one-param ctor on
///          the target -> error.  `op as` beats ctor. A slice to a vector
///          that is not the slice's own `op as`, and an array to any
///          vector, are refused before the ctor rung (SC027E; an array's
///          fix-it is `a.to_vec()`): that copy is a call, not a cast.
///
///     Integer -> Kairo enum needs EXACTLY the enum's underlying type (the
///     `derives` type); a closed enum without `derives` takes any integer,
///     checked against its variants. Anything else is SC127E
///     with a fix-it casting to the underlying type first. An imported C++
///     enum keeps SC092E for the same mismatch.
///
///     Enum -> integer needs the exact underlying type too, except from a
///     closed plain enum without `derives`: its word is the compiler's and
///     widens when a variant is added, so it casts to any integer type that
///     holds every variant's value. One that does not is SC092E naming the
///     variant.
///
///     Into a CLOSED plain enum (the default; EnumDecl::is_open is false)
///     the value must be one of its variants', so a closed enum never holds
///     another and its spare values are a niche (EnumNiche). A constant
///     operand is checked here: a miss is SC252E with a fix-it
///     adding `@open` to an enum this file declares. Any other operand is
///     given TypeCastExpr::enum_check and checked at run time
///     (OperatorLowering), crashing on a miss. An `@open` enum (and every
///     imported one) holds any value of its underlying type, as in C++:
///     the cast never fails and never checks.
///
///     `as static T` runs the ladder with 3-4 disabled and errors when the
///     answer would have been dynamic; a static downcast is forbidden
///     outright (it is a reinterpret wearing a hat). `as const T` asserts 1.
///     `T? as T` is an error naming `??` / `!`; there is no collapsing cast.
///
///     Pointer <-> integer: `ptr as usize` needs no unsafe; `ptr as u8` is an
///     error, not a warning; `int as unsafe *T` needs unsafe; `int as *T` is
///     an error; `*T as unsafe *T` needs unsafe, and so does the way back,
///     `unsafe *T as *T` (same pointee, cv kept).
///
///     Raw -> raw needs unsafe exactly when no implicit conversion does it
///     (another pointee, a dropped `const`, base to derived). Adding `const`,
///     `unsafe *void` and derived to base need none. A generic body is judged
///     on what its bounds prove, as the implicit conversion is.
///
///     Safe <-> raw goes through a nullable on the safe side, both ways,
///     inside `unsafe`: `unsafe *T as *T?` and `*T? as unsafe *T` (or
///     `unsafe *void`), null and `&null` mapping onto each other. Any other
///     pointee is a second, chained cast (_safety_cross).
///
///     Which of the four the source wrote is `TypeCastExpr::mode`; the
///     parser leaves `const` / `unsafe` in the target's qualifiers too, so
///     the const rung can compare the WRITTEN type and `as unsafe *T` lands
///     on the `unsafe *T` canonical rather than on `*T` plus a bit.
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
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::MixinCast
import AST::Context::SymbolTable::DeclName
import AST::Context::SymbolTable::OverloadCell
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
}
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
    quals_fit,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    EnumDecl,
    FunctionDecl,
    GenericParamDecl,
    GenericParamKindBound,
    IntConst,
    ParamDecl,
    TransferKind,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    IfExpr,
    ListLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FunctionPointerType,
    GenericParamType,
}
import Diagnostic::NoteText::{
    declared_here,
    named_declared_here,
}
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::ConstEval::ConstEval
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::NameLookup::SemaLookupResult
import Sema::Type::Conversion::{
    ConvClass,
    ImplicitRank,
}
import Sema::Type::GenericBodyUse::mentions
import Sema::Type::LaneRules::{
    LaneCast,
    LaneOps,
    as_lane,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    OvlOutcome,
    OvlResult,
}
import Sema::Type::Substitution::Substitution
import Support::Ascii::is_blank
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

// TODO(DUCK-GENERIC): T uses arg_info, conv, defer_enum_cast, fail, finish_call_args, fn_return_type, in_unsafe, mark_unknown, ml, needs_bound, note_panic_site, ovl, ... (17). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> CastTyping {
    @move
    fn CastTyping(self, other: Self) = default
    fn CastTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// One of `a`, `b` is an f8 format and the other f256 or f512.
    priv fn _f8_wide_pair(self, a: *Type, b: *Type) -> bool {
        var ka  = self.dyn()->tu.kind_of(canon_unqual(a))
        var kb  = self.dyn()->tu.kind_of(canon_unqual(b))
        var f8a = ka == BuiltinKind::F8E4M3 || ka == BuiltinKind::F8E5M2
        var f8b = kb == BuiltinKind::F8E4M3 || kb == BuiltinKind::F8E5M2
        var wa  = ka == BuiltinKind::F256 || ka == BuiltinKind::F512
        var wb  = kb == BuiltinKind::F256 || kb == BuiltinKind::F512
        return (f8a && wb) || (wa && f8b)
    }

    fn type_cast(self, n: *TypeCastExpr, expected: *Type?) -> *Type? {
        if is_null_addr(n->target) || n->target->is_poisoned() {
            self.dyn()->type_of(n->operand, &null)
            self.dyn()->poison_only(n)
            return &null
        }

        var target: *Type? = n->target->canonical
        if target == &null {
            self.dyn()->type_of(n->operand, &null)
            self.dyn()->mark_unknown(n) // dependent target: M2.
            return &null
        }

        var mode = n->mode
        var target_unsafe_ptr = mode == CastMode::Unsafe || self.dyn()->tu.is_unsafe_ptr(target)

        // The literal-takes-the-type rule applies through a cast too: `10 as u8`
        // is a u8 literal, not an i32 narrowed. Into a plain enum the literal
        // takes the enum's underlying type, the one rung 5b accepts: `3 as
        // Color` is the u8 3, so a closed enum can check it as a constant.
        var *op_expected? = target
        var ped: *EnumDecl? = dyn_cast_if_present<EnumDecl>(
            self.dyn()->tu.record_decl(self.dyn()->tu.strip_nullable(target)),
        )

        if ped != &null && !unwrap!(ped)->is_adt && !ped->is_imported() {
            op_expected = self._enum_underlying(ped)
        }

        // Into `char` an explicit `as` from an integer literal is the u32 to
        // char conversion, which is UNCHECKED (decided 2026-11-04: `0xFFFFFFFF
        // as char` is the sentinel, not a trap). The scalar-value range
        // test belongs to the IMPLICIT literal adaptation only, so the
        // literal is typed as the u32 it must fit and the cast does the rest.
        if self.dyn()->tu.is_builtin(canon_unqual(target), BuiltinKind::Char)
            && isa_and_present<IntegerLiteralExpr>(
                self.dyn()->tu.strip_parens(n->operand),
            ) {
            op_expected = self.dyn()->tu.builtin(BuiltinKind::U32)
        }

        var src: *Type? = self.dyn()->type_of(n->operand, op_expected)
        if self.dyn()->propagate(n, n->operand) {
            return &null
        }

        if src == &null {
            return &null
        }

        // A C++ reference converts as what it refers to: `v[i] as i64` with
        // `v[i]: u32&` is a cast of the u32, as in C++.
        var *src_c? = canon_unqual(src)
        if src_c != &null
            && (isa_and_present<CXXLValueRefType>(src_c) || isa<CXXRValueRefType>(src_c)) {
            src = self.dyn()->tu.as_value(src_c)
        }

        // An atomic is loaded, and the plain value is what converts.
        if canon_has_atomic(src) {
            src = unwrap!(canon_unqual(src))
        }

        // A non-nullable target consumes the operand's value: a nullable
        // place proven non-null here (`if !x? { return }` above) casts as
        // its `T` (Compiler/Spec/Nullables.md#narrowed-reads), so `x as
        // i64` converts the value and `p as usize` the address. Unproven,
        // it stays the `T?` and the rungs below say why it does not
        // convert.
        var narrowed = false
        if self.dyn()->tu.nullable_inner(target) == &null {
            var unsafe *vt = self.dyn()->value_if_proven(n->operand, src)
            narrowed = vt != src
            src      = vt
        }

        // A type the declaration's `requires __builtin_is_same` equates with
        // another is that type here, as it is wherever a conversion is judged
        // (Conversion::unified): `x as i64` on an `I::Item` the clause
        // makes an `i64` is the identity, not a cast through a bound.
        src = self.dyn()->conv.unified(src)
        if src == self.dyn()->conv.unified(target) {
            src = target
        }

        if src == target {
            // A narrowed operand's cast is what makes the value a `T`: `var
            // a = x as i64` without it is the `i64?`. It is redundant only
            // into a slot of exactly that type, where the read narrows anyway.
            if narrowed {
                if expected != &null && canon_unqual(expected) == canon_unqual(target) {
                    self._lint_redundant(n, unwrap!(src), target)
                }

                return target
            }

            // A literal takes its type from the cast (`0 as usize` is a usize
            // literal, not an i32), so against no slot that already holds the
            // type (`var i = 0 as usize`, `(1 as u64) << 63`, a range bound, an
            // overloaded callee), so removing the cast changes what the code
            // means. It is redundant only into a slot of exactly that type.
            if self._is_literal_shape(n->operand) {
                n->widening = true
                if expected != &null && canon_unqual(expected) == canon_unqual(target) {
                    self._lint_redundant(n, unwrap!(src), target)
                }

                return target
            }

            n->identity = true
            // A list literal takes its lane type from the cast: without it the literal is an array.
            if isa_and_present<ListLiteralExpr>(
                self.dyn()->tu.strip_parens(n->operand),
            )
                && as_lane(target) != &null {
                if expected != &null && canon_unqual(expected) == canon_unqual(target) {
                    self._lint_redundant(n, unwrap!(src), target)
                }

                return target
            }

            self._lint_redundant(n, unwrap!(src), target)
            return target
        }

        // 1. const cast, one-way: the target is the operand's own type with
        //    qualifiers added. Read off the canonicals: `as const T` is
        //    qualified(CONST, T) against a T.
        if canon_unqual(target) == canon_unqual(src)
            && (canon_quals(src) & ~canon_quals(target)) == 0 {
            return target
        }

        // 1b. the same, one level down: `*T as *const T`. The top-level
        //     rung above only sees the pointer's own cv, so without this a
        //     pointee qualifier fell through to the record rung and read as
        //     "unrelated types". Adding follows [conv.qual]; dropping at any
        //     level (including a drop hidden beside an addition at another
        //     level) is not a const cast and stays behind `as unsafe *`.
        if !self.dyn()->tu.is_unsafe_ptr(target)
            && mode != CastMode::Unsafe
            && self._same_pointer_shape(src, unwrap!(target)) {
            if self.dyn()->conv.qualification(unwrap!(src), target) {
                return target
            }

            self._qual_cast_error(n, src, unwrap!(target))
            return &null
        }

        // 1d. `m as void`: a zero-sized value, evaluated and dropped to the
        //     unit (ZstParamLowering). The one explicit conversion into
        //     `void`; nothing converts out of it, and a sized value stays
        //     SC027E below.
        if mode == CastMode::Default && self.dyn()->tu.zst_to_void_arg(src, target) {
            return target
        }

        // A lane vector or mask on either side: a value conversion
        // lane by lane at one count, or a refusal. Never a scalar rung.
        if mode != CastMode::Unsafe || (as_lane(src) != &null && as_lane(target) != &null) {
            var lane = LaneOps(self.dyn()->sc, &self.dyn()->tu).check_cast(
                n,
                unwrap!(src),
                unwrap!(target),
            )

            if lane == LaneCast::Refused {
                self.dyn()->poison_only(n)
                return &null
            }

            if lane != LaneCast::NotLane {
                return target
            }
        }

        if mode == CastMode::Const {
            self.dyn()->fail(
                n,
                DiagID::SC030E,
                f"'as const' only adds qualifiers: '{self.dyn()->tu.str(target)}' is not '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' with 'const' added",
            )

            return &null
        }

        // f8e4m3 / f8e5m2 against f256 / f512: both sides are library
        // classes in C++ (num/Float8.k, num/f256_t.k) that do not know
        // each other, so clang found the conversion ambiguous, and through
        // f64 it would round twice. Said here, with the route that works.
        if self._f8_wide_pair(src, unwrap!(target)) {
            self.dyn()->fail(
                n,
                DiagID::SC116E,
                f"a conversion between '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' and '{self.dyn()->tu.str(target)}' is not supported yet; convert through 'f32' or 'f64' with 'as'",
            )

            return &null
        }

        // 1a'. `T as T?`: the implicit T -> T? (type-system.mdx) written
        //      out, for any T: a record, an enum, a pointer, a generic
        //      parameter. must come before the rungs below, they strip the
        //      `?` and judge `T as T`, which a record has no conversion
        //      for (the ctor rung reads it as `T(x)`, a bounds-checked T
        //      asks its bounds). Lowered as the implicit site is, and
        //      MoveCheck moves the operand into the nullable as it does
        //      there (TypeCastExpr::nullable_wrap).
        if mode != CastMode::Unsafe && self._wraps(unwrap!(src), unwrap!(target)) {
            n->nullable_wrap = true
            self._lint_widening(n, src, target, expected)
            return target
        }

        // 1c. `T? as U?` that the nullable itself does not convert (no
        //     implicit conversion, no `op as` of the nullable's own): the
        //     value converts and null stays null, so the rungs below judge
        //     `T as U?` and CoalesceLowering adds the null test
        //     (TypeCastExpr::null_lift).
        if self._lifts(src, unwrap!(target)) {
            n->null_lift = true
            src          = self.dyn()->tu.nullable_inner(canon_unqual(src))
        }

        // 2a. `*T? as unsafe *T`: the value crosses, null stays `&null`.
        var crossed: *Type? = self._safety_cross(n, unwrap!(src), unwrap!(target))
        if crossed == &null {
            return &null
        }

        src = crossed

        // 2. reinterpret to `unsafe *X`. A source with no address to
        //    reinterpret (neither a pointer nor an integer) is not one: its
        //    own `op as` may yield the pointer (rung 5c), and 5e says so when
        //    none does.
        var no_address = target_unsafe_ptr
            && self.dyn()->tu.pointee(target) != &null
            && self.dyn()->tu.pointee(src) == &null
            && !self.dyn()->tu.is_integer(src)

        if target_unsafe_ptr && self.dyn()->tu.pointee(target) != &null && !no_address {
            // A conversion that is implicit reinterprets nothing, so writing
            // it asks for no more than leaving it out.
            if !self.dyn()->in_unsafe()
                && self.dyn()->conv.implicit(src, target) == ImplicitRank::None {
                self.dyn()->sc->diag->report(
                    DiagID::SC023E,
                    n->range.start,
                    f"cast to '{self.dyn()->tu.str(target)}' requires an unsafe context",
                ).first(n->range)->note(
                    n->range.start,
                    "wrap the expression in 'unsafe { ... }'; this cast discards pointer provenance",
                )->emit()
                n->poison()
                return &null
            }

            self._mark_reinterpret(n, unwrap!(src), target)
            return target
        }

        // 2b. `(unsafe *X)?` from a raw pointer: the pointer is cast as to
        // `unsafe *X` and then wrapped (CoalesceLowering), so the node takes
        // that cast's flags. The rungs below judge the safety. A safe
        // pointer's may be the checked downcast of rung 4, whose null is a
        // miss.
        var held: *Type? = self.dyn()->tu.nullable_inner(target)
        if held != &null
            && self.dyn()->tu.is_unsafe_ptr(held)
            && self.dyn()->tu.is_unsafe_ptr(unwrap!(src)) {
            self._mark_reinterpret(n, unwrap!(src), unwrap!(held))
        }

        // 3 / 4. pointer casts between related records.
        var sp: *Type? = self.dyn()->tu.pointee(src)
        var tp: *Type? = self.dyn()->tu.pointee(
            self.dyn()->tu.strip_nullable(target),
        )

        if sp != &null && tp != &null {
            if self.dyn()->tu.is_unsafe_ptr(unwrap!(src)) {
                // raw -> safe: the mirror of `as unsafe *T`, and the only way
                // memory born raw (every C allocation) becomes a safe pointer.
                // The `unsafe` block is the programmer's claim that the
                // pointer is valid; this cast is what the claim is about.
                // When AMT can adopt a pointer, the adoption hooks this
                // spelling: the checked construction gets a new lowering,
                // not a new syntax. The pointee was checked by
                // _safety_cross.
                // A `T?` target holding a raw pointer makes nothing safe.
                if self.dyn()->tu.is_unsafe_ptr(
                    self.dyn()->tu.strip_nullable(target),
                ) {
                    if !self.dyn()->in_unsafe()
                        && self.dyn()->conv.implicit(src, target) == ImplicitRank::None {
                        self.dyn()->fail(
                            n,
                            DiagID::SC023E,
                            f"cast to '{self.dyn()->tu.str(target)}' requires an unsafe context",
                        )

                        return &null
                    }

                    return target
                }

                if !self.dyn()->in_unsafe() {
                    self.dyn()->sc->diag->report(
                        DiagID::SC023E,
                        n->range.start,
                        f"cast from the raw pointer '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to the safe pointer '{self.dyn()->tu.str(target)}' requires an unsafe context",
                    ).first(n->range)->note(
                        n->range.start,
                        "wrap it in 'unsafe { ... }': the block is your claim that the pointer is valid",
                    )->emit()
                    n->poison()
                    return &null
                }

                return target
            }

            var sd: *Decl? = self.dyn()->tu.record_decl(sp)
            var td: *Decl? = self.dyn()->tu.record_decl(tp)
            var to_nullable = self.dyn()->tu.nullable_inner(target) != &null
            if sd == &null || td == &null {
                // `*T` up to a base T's `derives` bound reaches: static, as
                // the implicit conversion is, and decided here before the
                // nullable form below would leave it to a per-instance check.
                if sd == &null
                    && td != &null
                    && Substitution(self.dyn()->sc).bound_derives_from(sp, tp) {
                    if !quals_fit(sp, tp) {
                        self._qual_cast_error(n, src, unwrap!(target))
                        return &null
                    }

                    self._lint_widening(n, src, target, expected)
                    return target
                }

                // A pointee that is a generic parameter: which classes meet is
                // the instance's question. The checked form is a dynamic_cast
                // either way, which C++ checks per instance (an upcast or the
                // same class passes, an unrelated or non-polymorphic downcast
                // is its error there).
                if to_nullable && (sp->is_dependent() || tp->is_dependent()) {
                    n->checked_downcast = true
                    return target
                }

                // 3b. the CRTP downcast: `&self as *X` in a base whose X is
                //     bounded `derives Mixin<X>`. The bound proves every X
                //     is a Mixin<X>, and the object is a Mixin<X> made for
                //     X, so the target is known statically and the cast is
                //     C++'s static_cast (EmitIR's default kind), with no
                //     vtable and no `unsafe`. A reinterpret there is
                //     wrong: a mixin that is not the first base sits at a
                //     nonzero offset. A source that does not name X says
                //     nothing about which class the object is.
                if !to_nullable && sd != &null && self._bound_downcast(unwrap!(sp), tp) {
                    if !self._is_duck(tp) && self._param_arg(unwrap!(sp), tp) == usize::MAX {
                        self._other_class_cast(n, unwrap!(src), unwrap!(target), unwrap!(sp), tp)
                        return &null
                    }

                    if !quals_fit(sp, tp) {
                        self._qual_cast_error(n, src, unwrap!(target))
                        return &null
                    }

                    self._note_mixin_cast(n, unwrap!(src), unwrap!(target), unwrap!(sp), tp)
                    return target
                }

                if self.dyn()->tu.is_void(tp) {
                    self.dyn()->fail(
                        n,
                        DiagID::SC091E,
                        f"cannot cast '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to the safe pointer '{self.dyn()->tu.str(target)}'; erasing the pointee type needs 'as unsafe *void' inside an 'unsafe' block",
                    )

                    return &null
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC091E,
                    f"pointer cast between unrelated types '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' and '{self.dyn()->tu.str(target)}'; use 'as unsafe *' to reinterpret",
                )

                return &null
            }

            if Substitution(self.dyn()->sc).derives_from(sp, tp) {
                // upcast: static, implicit already does it.
                self._lint_widening(n, src, target, expected)
                return target
            }

            if Substitution(self.dyn()->sc).derives_from(tp, sp) {
                if mode == CastMode::Static {
                    self.dyn()->sc->diag->report(
                        DiagID::SC024E,
                        n->range.start,
                        f"static downcast from '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to '{self.dyn()->tu.str(target)}' is not allowed",
                    ).first(n->range)->note(
                        n->range.start,
                        "write 'as *X' for a checked cast that crashes on a miss, 'as *X?' for one that yields null, or 'as unsafe *X' to reinterpret",
                    )->emit()
                    n->poison()
                    return &null
                }

                if !self.dyn()->tu.is_polymorphic(sd) {
                    self.dyn()->sc->diag->report(
                        DiagID::SC025E,
                        n->range.start,
                        f"cannot downcast from '{self._src_name(n->null_lift, n->operand, unwrap!(src))}': '{self.dyn()->tu.decl_name(sd)}' has no virtual methods, so there is no runtime type to check",
                    ).first(n->range)->note(unwrap!(sd)->range.start, declared_here())->child_first(
                        sd->range,
                    )->emit()
                    n->poison()
                    return &null
                }

                if !to_nullable {
                    self.dyn()->note_panic_site(n) // PanicEffectChecking reads it.
                    // Compiler/Spec/Panic.md#crashes-are-not-panics: a miss CRASHES (OperatorLowering builds the
                    // check), joins no panic set, and always warns: the
                    // checked form says what to do on a miss instead.
                    n->asserting_downcast = true
                    self._warn_asserting_downcast(unsafe (n as *TypeCastExpr), unwrap!(td))
                } else {
                    n->checked_downcast = true
                }

                return target
            }

            self.dyn()->fail(
                n,
                DiagID::SC091E,
                f"'{self.dyn()->tu.decl_name(sd)}' and '{self.dyn()->tu.decl_name(td)}' are unrelated; use 'as unsafe *' to reinterpret",
            )

            return &null
        }

        // pointer -> integer, integer -> pointer
        if sp != &null && self.dyn()->tu.is_integer(target) {
            if self.dyn()->tu.kind_of(target) != BuiltinKind::USize {
                // Every other integer is refused, u64 and isize included:
                // usize is the one type that holds an address on every
                // target, and the two-step spelling is the honest one.
                var ts = self.dyn()->tu.str(target)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC026E,
                    n->range.start,
                    f"a pointer converts to 'usize' only; write 'as usize as {ts}' if you mean to narrow the address",
                )

                b.first(n->range, f"pointer cast to '{ts}'")
                b.note(
                    n->operand->range.start,
                    f"'{self._src_name(n->null_lift, n->operand, unwrap!(src))}' is a pointer; its address is a 'usize', and narrowing that is an ordinary integer cast",
                )

                if !is_null_addr(n->target) && n->target->range.is_valid() {
                    b.insert(
                        n->target->range.start,
                        "usize as ",
                        "read the address as 'usize' first",
                    )
                }

                b.emit()
                n->poison()
                return &null
            }

            return target
        }

        if tp != &null && self.dyn()->tu.is_integer(src) {
            self.dyn()->sc->diag->report(
                DiagID::SC026E,
                n->range.start,
                f"cannot cast the integer type '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to the safe pointer '{self.dyn()->tu.str(target)}'; only 'as unsafe *T' can turn an integer into an address",
            ).first(n->range)->emit()
            n->poison()
            return &null
        }

        // 5. the static ladder.
        // 5a. lattice
        var sk = self.dyn()->tu.kind_of(src)
        var tk = self.dyn()->tu.kind_of(self.dyn()->tu.strip_nullable(target))
        if sk != BuiltinKind::COUNT && tk != BuiltinKind::COUNT {
            var cls = self.dyn()->conv.classify(sk, tk)
            match cls {
                case ConvClass::I {
                    self._lint_widening(n, src, target, expected)
                    return target
                } case ConvClass::W {
                    self._lint_widening(n, src, target, expected)
                    return target
                } case ConvClass::E {
                    return target
                } case ConvClass::U {
                    if !self.dyn()->in_unsafe() {
                        self.dyn()->fail(
                            n,
                            DiagID::SC023E,
                            f"cast from '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to '{self.dyn()->tu.str(target)}' requires an unsafe context",
                        )

                        return &null
                    }

                    return target
                } case ConvClass::X {
                    self.dyn()->sc->diag->report(
                        DiagID::SC027E,
                        n->range.start,
                        f"no conversion from '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to '{self.dyn()->tu.str(target)}'",
                    ).first(n->range)->note(
                        n->range.start,
                        "these types have no meaningful representation change; use a library function",
                    )->emit()
                    n->poison()
                    return &null
                }
            }
        }

        // T? as T: no collapsing cast.
        if self.dyn()->tu.nullable_inner(src) != &null
            && self.dyn()->tu.strip_nullable(src) == self.dyn()->tu.strip_nullable(
                target,
            ) {
            self.dyn()->sc->diag->report(
                DiagID::SC029E,
                n->range.start,
                f"cannot cast '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to '{self.dyn()->tu.str(target)}'; a cast cannot fabricate a value for null",
            ).first(n->range)->note(
                n->range.start,
                "use 'x ?? default' to supply a fallback, or 'unwrap!(x)' to assert non-null",
            )->emit()
            n->poison()
            return &null
        }

        // 5b. plain enum <-> exact underlying
        var sed: *EnumDecl? = dyn_cast_if_present<EnumDecl>(
            self.dyn()->tu.record_decl(src),
        )

        var ted: *EnumDecl? = dyn_cast_if_present<EnumDecl>(
            self.dyn()->tu.record_decl(self.dyn()->tu.strip_nullable(target)),
        )

        if sed != &null && tk != BuiltinKind::COUNT {
            if unwrap!(sed)->is_adt {
                self.dyn()->fail(
                    n,
                    DiagID::SC092E,
                    "ADT enums cannot be cast to integers; expose the tag through an 'extend' method",
                )

                return &null
            }

            var *under? = self._enum_underlying(sed)
            var *tt?    = self.dyn()->tu.strip_nullable(target)
            var *sd? = if (under != tt && self.dyn()->tu.is_integer(tt)) => (self._compiler_width_enum(unwrap!(sed))) else => &null
            if sd != &null {
                // the word is the compiler's and moves when a variant is
                // added, so any integer holding every value is accepted
                var ce = ConstEval(self.dyn()->sc)
                for var i: usize = 0; i < sd->variants.size(); ++i {
                    var *v = sd->variants[i]
                    if is_null_addr(v) || ce.fits(v->value, tt) {
                        continue
                    }

                    var nm = self.dyn()->tu.decl_name((unsafe (sed as *Decl)))
                    var vn = self.dyn()->tu.decl_name(v)
                    var ts = self.dyn()->tu.str(tt)
                    var b = self.dyn()->sc->diag->report(
                        DiagID::SC092E,
                        n->range.start,
                        f"'{ts}' does not hold every value of '{nm}'; '{vn}' is {ce.str(v->value)}",
                    )

                    b.first(n->range, f"cast to '{ts}'")
                    b.note(v->range.start, f"'{nm}::{vn}' is declared here")
                    b.emit()
                    n->poison()
                    return &null
                }

                return target
            }

            if under != tt {
                self.dyn()->fail(
                    n,
                    DiagID::SC092E,
                    f"'{self.dyn()->tu.decl_name((unsafe (sed as *Decl)))}' is backed by '{self.dyn()->tu.str(under)}'; cast to that first",
                )

                return &null
            }

            return target
        }

        if ted != &null && sk != BuiltinKind::COUNT {
            if unwrap!(ted)->is_adt {
                self.dyn()->fail(
                    n,
                    DiagID::SC092E,
                    "an integer cannot be cast to an ADT enum",
                )

                return &null
            }

            // the word is the compiler's and moves when a variant is added,
            // so any integer goes in: check_closed_enum_cast checks the value
            var any_int = self._compiler_width_enum(unwrap!(ted)) != &null
                && self.dyn()->tu.is_integer(canon_unqual(src))
            var *under? = self._enum_underlying(unwrap!(ted))
            // A `const u8` operand is a u8: the qualifier is the variable's,
            // not the value's.
            if !any_int && under != canon_unqual(src) {
                var en = self.dyn()->tu.decl_name(ted)
                if ted->is_imported() {
                    self.dyn()->fail(
                        n,
                        DiagID::SC092E,
                        f"'{en}' is backed by '{self.dyn()->tu.str(under)}'; the source must have exactly that type",
                    )

                    return &null
                }

                // A Kairo enum: the one place a value could be truncated on
                // the way in is its own, visible cast to the underlying type.
                var u = self.dyn()->tu.str(under)
                var b = self.dyn()->sc->diag->report(
                    DiagID::SC127E,
                    n->range.start,
                    f"casting '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' to '{en}' needs its underlying type '{u}'; cast to '{u}' first",
                )

                b.first(n->range)
                if !is_null_addr(n->operand) {
                    var _op = self.dyn()->sc->ctx->get_spelling(
                        n->operand->range,
                    )

                    b.fix(
                        n->operand->range,
                        f"({_op} as {u})",
                        f"cast to '{u}' first",
                    )
                }

                b.emit()
                n->poison()
                return &null
            }

            if !unwrap!(ted)->is_open {
                // The values are written as StmtTyping walks the enum: one
                // declared below this cast has none yet (run() checks it).
                if self._enum_values_known(ted) {
                    self.check_closed_enum_cast(n, ted)
                } else {
                    self.dyn()->defer_enum_cast(n)
                }
            }

            return target
        }

        // 5b'. `[T; N] as [T;]`: the view an implicit site takes, written out.
        if self.dyn()->conv.array_views_as(unwrap!(src), canon_unqual(target)) {
            return target
        }

        // 5b''. a function as a `fn` value, written out: a named function is
        //       its raw `unsafe fn` pointer and widens to the `fn` value of
        //       its signature implicitly (type-system.mdx), as does a `fn`
        //       into a wider panic effect. The cast is that same conversion,
        //       so it is the implicit rule's verdict and EmitIR lowers it as
        //       the implicit site does (_value). Without this rung the one
        //       explicit spelling of an accepted conversion was SC027E.
        var tfn: *Type? = canon_unqual(self.dyn()->tu.strip_nullable(target))
        if tfn != &null
            && isa<FunctionPointerType>(tfn)
            && isa_and_present<FunctionPointerType>(canon_unqual(src))
            && (self.dyn()->conv.implicit(src, target) != ImplicitRank::None
                || self.dyn()->take_noexcept(n->operand, src, target)) {
            self._lint_widening(n, src, target, expected)
            return target
        }

        // A raw `unsafe fn` that may unwind as an `@unwind(never)` one: the
        // program's word that no exception leaves it, so only in an unsafe
        // context.
        var *ufn? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(src))
        var *nfn? = dyn_cast_if_present<FunctionPointerType>(tfn)

        if ufn != &null
            && nfn != &null
            && nfn->is_noexcept
            && ufn->is_raw
            && !ufn->is_noexcept
            && self.dyn()->conv.implicit(
                self.dyn()->sc->types->fn_with_raw(ufn, true, true),
                target,
            ) != ImplicitRank::None {
            if !self.dyn()->in_unsafe() {
                self.dyn()->sc->diag->report(
                    DiagID::SC023E,
                    n->range.start,
                    f"cast to '{self.dyn()->tu.str(target)}' requires an unsafe context",
                ).first(n->range)->note(
                    n->range.start,
                    "wrap the expression in 'unsafe ( ... )'; an exception from a call through the result is undefined behavior",
                )->emit()
                n->poison()
                return &null
            }

            n->reinterpret = true
            return target
        }

        // 5b'''. `T? as U?` where the implicit rules convert it (`*D? as
        //        *B?`, `*B? as *const B?`): the same conversion written out,
        //        lowered as the implicit site is (EmitIR::_nullable_convert).
        //        Without it the explicit spelling was SC027E.
        if self.dyn()->tu.nullable_inner(src) != &null
            && self.dyn()->tu.nullable_inner(target) != &null
            && self.dyn()->conv.implicit(src, target) != ImplicitRank::None {
            self._lint_widening(n, src, target, expected)
            return target
        }

        // 5c. `fn op as (self) -> T` on the source
        //     A bounds-checked parameter's `op as` is its bounds' (Compiler/Spec/Generics.md
        //     D0): looked up in them, and absent there is the error below,
        //     never a conversion C++ might find per instance.
        var cands:  [*Decl]
        var cfrom:  [*Type] // the bound each of `cands` was read from (a checked source)
        var cg              = self.dyn()->tu.checked_head(src)
        var cbound: [*Type] = Substitution(self.dyn()->sc).bound_ifaces(src)

        if cg != &null {
            for var i: usize = 0; i < cbound.size(); ++i {
                var before = cands.size()
                self.dyn()->ml.lookup(
                    cbound[i],
                    DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
                    &cands,
                )

                for var k: usize = before; k < cands.size(); ++k {
                    cfrom.push(cbound[i])
                }
            }
        } else if self.dyn()->tu.nullable_inner(canon_unqual(src)) == &null {
            self.dyn()->ml.lookup(
                src,
                DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
                &cands,
            )
        } else {
            // A nullable's own conversions, which only an extension of the
            // nullable declares (`extend Foo? { fn op as ... }`). The
            // value's `op as` takes a `T`, never the `T?`: a nullable
            // target lifted above, so here it is an unproven read.
            self.dyn()->ml.lookup(
                src,
                DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
                &cands,
            )

            if cands.size() == 0 && self._value_converts(src, unwrap!(target)) {
                return self._unproven_value_cast(n, src, unwrap!(target))
            }
        }

        // an `op as` whose clause is false for this source is no conversion:
        // another one, or a constructor of the target, takes the cast
        var off: [*Decl]
        if cands.size() > 0 {
            var exact: [*Decl]
            for var i: usize = 0; i < cands.size(); ++i {
                var *f? = dyn_cast<FunctionDecl>(cands[i])
                if f == &null {
                    continue
                }

                // An extension's `op as`: whether it applies to this source,
                // and what it yields there, read through the extension's own
                // parameters (Conversion::conversion_yields).
                var *uf = cast<FunctionDecl>(cands[i])
                if decl_extension_of(uf) != &null {
                    var eu: *Type? = canon_unqual(src)
                    var ei: *Type? = canon_unqual(
                        self.dyn()->tu.strip_nullable(src),
                    )

                    var et: *Type? = canon_unqual(
                        self.dyn()->tu.strip_nullable(target),
                    )

                    if self.dyn()->conv.conversion_yields(uf, eu, et)
                        || (ei != eu && self.dyn()->conv.conversion_yields(uf, ei, et)) {
                        exact.push(cands[i])
                    }

                    continue
                }

                var rt: *Type? = self.dyn()->fn_return_type(f)
                // A generic record's `op as -> T`: the target is T as the
                // source instance binds it (`Wrap<i64> as i64`). A bound's
                // requirement reads through the bound it came from, whose
                // arguments are the body's own (`T impl To<U>`: `op as -> U`
                // is the function's `U`).
                if rt != &null && rt->is_dependent() {
                    var *from? = self.dyn()->tu.strip_nullable(src)
                    if cg != &null {
                        from = cfrom[i]
                    }

                    var sb = Substitution(self.dyn()->sc)
                    sb.bind_from_record(from)
                    var *srt? = sb.substitute(rt)
                    if srt != &null {
                        rt = srt
                    }
                }

                if rt != &null && rt == self.dyn()->tu.strip_nullable(target) {
                    exact.push(cands[i])
                }
            }

            var cc              = ConformanceChecking(self.dyn()->sc)
            var *src_v?         = self.dyn()->tu.strip_nullable(src)
            var live:   [*Decl]
            for var i: usize = 0; i < exact.size(); ++i {
                if cc.value_dropped(cast<FunctionDecl>(exact[i]), src_v) {
                    off.push(exact[i])
                } else {
                    live.push(exact[i])
                }
            }

            if live.size() > 0 {
                return self._by_op_as(n, unwrap!(src), target, &live)
            }
        }

        // 5c'. A slice reaches a vector only through its own `op as` (5c),
        //      `[T;] as [T]`. Anything else that gets here is an error:
        //      Vector's range constructor would otherwise take it on the next
        //      rung, with no Copyable check and no `op as` to lower. An array
        //      has no conversion to a vector at all (collections.mdx), and
        //      the same constructor would leave it to the backend.
        var unsafe *vec_target = self.dyn()->tu.strip_nullable(target)
        if (self.dyn()->tu.is_slice(src) || self.dyn()->tu.element_of(src) != &null)
            && self.dyn()->tu.is_vector_like(vec_target) {
            return self._slice_to_vector(n, unwrap!(src), vec_target)
        }

        // 5d. a converting constructor on the target
        var td2 = self.dyn()->tu.record_decl(
            self.dyn()->tu.strip_nullable(target),
        )

        if td2 != &null {
            var body               = self.dyn()->sc->body_of(td2) // a partial spec's ctors for an instance it was selected for.
            var dc:  *DeclContext? = NameLookup::context_of(body)
            if dc != &null {
                var scope: *DeclContext = dc
                var cell: SemaLookupResult = self.dyn()->sc->lookup.in_context(
                    scope,
                    DeclName::ctor(),
                )

                if cell.found() {
                    var ocell: *OverloadCell = unwrap!(cell.cell)
                    var ctors: [*Decl]
                    for var i: usize = 0; i < ocell->size(); ++i {
                        var f: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(
                            ocell->get(i),
                        )

                        // A @copy/@move ctor takes the target itself: never a
                        // conversion from another type, and on a dependent
                        // source it would turn 5e's bound diagnostic into a
                        // bare "no matching overload".
                        if f == &null || unwrap!(f)->transfer != TransferKind::NotTransfer {
                            continue
                        }

                        // exactly one non-self parameter, and not C++ `explicit`:
                        // this rung IS the converting-constructor rule, and
                        // `explicit` is a header's own statement that a ctor
                        // is not a conversion.
                        var nreal: usize       = 0
                        var only:  *ParamDecl? = &null
                        for var j: usize = 0; j < unwrap!(f)->params.size(); ++j {
                            if !is_null_addr(unwrap!(f)->params[j]) && !unwrap!(f)->params[j]->is_self {
                                nreal += 1
                                only = unwrap!(f)->params[j]
                            }
                        }

                        // A bounds-checked source (`T as string`, T a
                        // generic parameter) converts only through what its
                        // bounds declare: a constructor whose parameter is a
                        // concrete type (string's `*const u8`) can never take
                        // it, and trying it would turn 5e's bound diagnostic
                        // into a bare "no matching overload".
                        if cg != &null
                            && only != &null
                            && only->type_ != &null
                            && unwrap!(only->type_)->canonical != &null
                            && !unwrap!(unwrap!(only->type_)->canonical)->is_dependent() {
                            continue
                        }

                        if nreal == 1 && !f->ffi_explicit {
                            var cand: *Decl? = ocell->get(i)
                            ctors.push(unwrap!(cand))
                        }
                    }

                    if ctors.size() > 0
                        && (off.size() == 0
                            || self._ctor_takes(n, unwrap!(src), &ctors, td2)) {
                        var args: [ArgInfo]
                        args.push(self.dyn()->arg_info(n->operand))
                        // A lifted cast passes the value (null_lift).
                        if n->null_lift {
                            args[0].ty = src
                        }

                        var r: OvlResult = self.dyn()->ovl.resolve(
                            &ctors,
                            &args,
                            true,
                            n->range,
                            self.dyn()->tu.decl_name(td2),
                        )

                        if r.outcome == OvlOutcome::Dependent {
                            self.dyn()->mark_unknown(n)
                            return &null
                        }

                        if r.outcome != OvlOutcome::Selected {
                            self.dyn()->poison_only(n)
                            return &null
                        }

                        // A generic constructor (string's `<S impl
                        // ByteRange>`) takes a source only when its bounds
                        // hold: a bounds-checked source by its own bounds, a
                        // concrete one by conforming. Otherwise nothing
                        // converts it, and 5e says so.
                        var met: bool = true
                        if cg != &null {
                            met = self.dyn()->check_forwarded_bounds(
                                &null,
                                r.decl,
                                &r,
                            )
                        } else {
                            met = ConformanceChecking(self.dyn()->sc).ctor_bounds_met(
                                r.decl,
                                self.dyn()->tu.strip_nullable(target),
                                &r.ded,
                            )
                        }

                        if !met {
                            return self._no_conversion(
                                n,
                                unwrap!(src),
                                target,
                                cg,
                                cbound.size() > 0,
                            )
                        }

                        // resolved_op stays NULL on this rung: a constructor
                        // has no op_token to spell. resolved_ctor carries the
                        // choice, and OperatorLowering turns the cast into the
                        // construction it is.
                        n->resolved_ctor = r.decl
                        n->inout_rivals  = r.inout_rivals
                        r.ded.bind_from_record(
                            self.dyn()->tu.strip_nullable(target),
                        )

                        // A lifted cast's operand is the `T?`, which the
                        // argument checks would read as a value; the
                        // expansion passes the value (CoalesceLowering).
                        if !n->null_lift {
                            self.dyn()->finish_call_args(unwrap!(r.decl), &args, &r)
                        }

                        return target
                    }
                }
            }
        }

        // 5e. nothing
        if no_address {
            self.dyn()->fail(
                n,
                DiagID::SC026E,
                f"only a pointer or an integer can be cast to '{self.dyn()->tu.str(target)}'; '{self._src_name(n->null_lift, n->operand, unwrap!(src))}' is neither",
            )

            return &null
        }

        // nothing else takes it: the error is the `op as`'s, with the part
        // of its clause that is false
        if off.size() > 0 {
            return self._by_op_as(n, unwrap!(src), target, &off)
        }

        return self._no_conversion(n, unwrap!(src), target, cg, cbound.size() > 0)
    }

    /// The cast `n` through the one of `exact`, `op as` members of the
    /// source yielding the target, that overload resolution picks.
    priv fn _by_op_as(self,
                      n:      *TypeCastExpr,
                      src:    *Type,
                      target: *Type?,
                      exact:  *[*Decl]) -> *Type? {
        if exact->size() > 1 {
            var ops: [*FunctionDecl]
            for var i: usize = 0; i < exact->size(); ++i {
                ops.push(cast<FunctionDecl>((*exact)[i]))
            }

            if self.dyn()->report_ambiguous_conversion(
                n->range,
                src,
                unwrap!(target),
                &ops,
            ) {
                self.dyn()->poison_only(n)
                return &null
            }
        }

        var args: [ArgInfo]
        var r: OvlResult = self.dyn()->ovl.resolve(
            exact,
            &args,
            true,
            n->range,
            "op as",
            src,
        )

        if r.outcome == OvlOutcome::Dependent {
            self.dyn()->mark_unknown(n)
            return &null
        }

        if r.outcome != OvlOutcome::Selected {
            self.dyn()->poison_only(n)
            return &null
        }

        // `s as [E]` in `fn <E>`: the slice's `op as` requires E
        // impl Copyable, which E's bounds must grant. A dependent
        // source binds nothing in resolve (defer mode), so the
        // clause's T := E comes from the source here.
        r.ded.bind_from_record(self.dyn()->tu.strip_nullable(src))
        if !self.dyn()->check_forwarded_bounds(n, r.decl, &r) {
            self.dyn()->poison_only(n)
            return &null
        }

        n->resolved_op = r.decl
        n->op_via_free = r.via_free
        // A generic extension's operator: the instance its call's
        // template arguments are spelled from.
        if decl_extension_of(n->resolved_op) != &null {
            var src_v: *Type? = self.dyn()->tu.strip_nullable(src)
            n->op_instance = self.dyn()->conversion_instance(
                unwrap!(r.decl),
                unwrap!(src_v),
            )

            if n->op_instance == &null {
                n->op_instance = self.dyn()->conversion_instance(
                    unwrap!(r.decl),
                    src,
                )
            }
        }

        return target
    }

    /// Whether a constructor of `ctors` takes the operand, asked without a word.
    priv fn _ctor_takes(self, n: *TypeCastExpr, src: *Type, ctors: *[*Decl], td: *Decl?) -> bool {
        var args: [ArgInfo]
        args.push(self.dyn()->arg_info(n->operand))
        if n->null_lift {
            args[0].ty = src
        }

        self.dyn()->sc->diag->push_suppress()
        self.dyn()->ovl.trial = true
        var r: OvlResult = self.dyn()->ovl.resolve(
            ctors,
            &args,
            true,
            n->range,
            self.dyn()->tu.decl_name(td),
        )

        self.dyn()->ovl.trial = false
        self.dyn()->sc->diag->pop_suppress()
        if r.outcome != OvlOutcome::Selected {
            return r.outcome == OvlOutcome::Dependent
        }

        // the one viable candidate stays selected with its clause false
        // (string's `<S impl ByteRange>`): that one does not take it
        var cc = ConformanceChecking(self.dyn()->sc)
        return !cc.clause_false(
            dyn_cast_if_present<FunctionDecl>(r.decl),
            &r.ded,
        ).known
    }


    /// The source type a diagnostic names: the operand's `T?` as written
    /// for a lifted cast (TypeCastExpr::null_lift), whose rungs judge `T`.
    /// `against`: the other type the message quotes (str_apart).
    priv fn _src_name(self,
                      lifted:  bool,
                      operand: *Expr?,
                      src:     *Type,
                      against: *Type? = null) -> string {
        if lifted && operand != &null && operand->type_ != &null {
            return self.dyn()->tu.str_apart(operand->type_, against)
        }

        return self.dyn()->tu.str_apart(src, against)
    }

    /// The flags of a reinterpret of `src` as the raw pointer `target`.
    ///
    /// Between related records the address is a base subobject's, not the
    /// same bits: C++'s static_cast moves it, a reinterpret does not, and
    /// only a first base sits at offset 0. Either direction: the downcast is
    /// the unchecked one the spelling asks for, but still to the right
    /// address.
    priv fn _mark_reinterpret(self, n: *TypeCastExpr, src: *Type, target: *Type) {
        var rsp: *Type? = self.dyn()->tu.pointee(src)
        var rtp: *Type? = self.dyn()->tu.pointee(target)
        if rsp != &null && rtp != &null {
            var rsd = self.dyn()->tu.record_decl(rsp)
            var rtd = self.dyn()->tu.record_decl(rtp)
            if rsd != &null && rtd != &null && rsd != rtd {
                if Substitution(self.dyn()->sc).derives_from(rsp, rtp)
                    || Substitution(self.dyn()->sc).derives_from(rtp, rsp) {
                    n->base_adjust = true
                }
            }
        }

        n->reinterpret = true
    }

    /// `src as target` is `T as T?`, `T` itself not nullable: the one
    /// conversion left is the wrap.
    priv fn _wraps(self, src: *Type, target: *Type) -> bool {
        return self.dyn()->tu.nullable_inner(canon_unqual(src)) == &null
            && self.dyn()->conv.wraps(src, target)
    }

    /// `src as target` is a `T? as U?` whose nullable has no conversion
    /// of its own: neither implicit nor an `op as` declared on the
    /// nullable. Its value is cast instead (TypeCastExpr::null_lift). A
    /// dependent side whose value this body cannot judge (a `: type`
    /// parameter, a pointer to one) is the instance's question and never
    /// lifts.
    priv fn _lifts(self, src: *Type, target: *Type) -> bool {
        var *inner? = self.dyn()->tu.nullable_inner(canon_unqual(src))
        var *tin?   = self.dyn()->tu.nullable_inner(canon_unqual(target))
        if inner == &null || tin == &null {
            return false
        }

        // The value's conversion is read at the definition from a checked
        // parameter's bounds (5c) or a record's members, as for a `T as U`.
        if (src->is_dependent() && !self._value_judged(inner))
            || (target->is_dependent() && !self._value_judged(tin)) {
            return false
        }

        if self.dyn()->conv.implicit(src, target) != ImplicitRank::None {
            return false
        }

        var cands: [*Decl]
        self.dyn()->ml.lookup(
            src,
            DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
            &cands,
        )

        return cands.size() == 0
    }

    /// A dependent `v` the definition can reason about: a checked parameter
    /// or associated type (its bounds), or a record (its members).
    priv fn _value_judged(self, v: *Type?) -> bool {
        return self.dyn()->tu.checked_head(v) != &null || self.dyn()->tu.record_decl(v) != &null
    }

    /// The pointee rule between a safe pointer and a raw one, both ways
    /// (casting.md), for `src` as the rungs below would judge it.
    ///
    ///   `unsafe *T as *T` / `*T?`    same pointee, cv kept (SC091E, SC030E)
    ///   `*T? as unsafe *T`           the value crosses and null becomes
    ///   `*T? as unsafe *void`        `&null` (TypeCastExpr::null_lift)
    ///   `*T? as unsafe *U`           SC091E: a second cast, chained, retypes
    ///
    /// A `*T?` the cast narrowed (`if p? { p as unsafe *U }`) is a `*T` here
    /// and crosses as one. A non-nullable `*T` still crosses to any raw
    /// pointer, and a raw one still becomes a non-nullable `*T`: toolchain
    /// source uses both throughout and builds with the previous release,
    /// which has no `*T? as unsafe *T` to rewrite them into.
    ///
    /// Returns the type to judge on (the value's `*T` for a lifted `*T?`),
    /// &null after an error.
    priv fn _safety_cross(self, n: *TypeCastExpr, src: *Type, target: *Type) -> *Type? {
        // raw -> safe: the mirror of `as unsafe *T`, and the only way memory
        // born raw (every C allocation) becomes a safe pointer. Retyping or
        // dropping `const` is still `as unsafe *`.
        var safe_t: *Type? = self.dyn()->tu.strip_nullable(target)
        if self.dyn()->tu.is_unsafe_ptr(src)
            && !self.dyn()->tu.is_unsafe_ptr(safe_t)
            && self.dyn()->tu.pointee(safe_t) != &null {
            if self.dyn()->tu.pointee(src) == &null {
                return src
            }

            var raw_twin: *Type? = self.dyn()->sc->types->pointer(
                self.dyn()->tu.pointee(safe_t),
                true,
            )

            if !self._same_pointer_shape(src, unwrap!(raw_twin)) {
                self.dyn()->fail(
                    n,
                    DiagID::SC091E,
                    f"cannot cast '{self._src_name(n->null_lift, n->operand, src)}' to '{self.dyn()->tu.str(target)}': a raw pointer becomes safe only with its own pointee; reinterpret with 'as unsafe *' first",
                )

                return &null
            }

            if !self.dyn()->conv.qualification(src, unwrap!(raw_twin)) {
                self._qual_cast_error(n, src, target)
                return &null
            }

            return src
        }

        // safe -> raw from a `*T?` that is still nullable here.
        if !self.dyn()->tu.is_unsafe_ptr(target) || self.dyn()->tu.pointee(target) == &null {
            return src
        }

        var inner: *Type? = self.dyn()->tu.nullable_inner(canon_unqual(src))
        if inner == &null
            || self.dyn()->tu.is_unsafe_ptr(inner)
            || self.dyn()->tu.pointee(inner) == &null {
            return src
        }

        // typed locals: unwrap! of a call result in this generic body does
        // not lower
        var sp_or: *Type? = self.dyn()->tu.pointee(inner)
        var tp_or: *Type? = self.dyn()->tu.pointee(target)
        if sp_or == &null || tp_or == &null {
            return src
        }

        var sp: *Type = unwrap!(sp_or)
        var tp: *Type = unwrap!(tp_or)
        if canon_unqual(sp) != canon_unqual(tp) && !self.dyn()->tu.is_void(tp) {
            var own = f"unsafe *{self.dyn()->tu.str(sp)}"
            var b = self.dyn()->sc->diag->report(
                DiagID::SC091E,
                n->range.start,
                f"cannot cast '{self.dyn()->tu.str(src)}' to '{self.dyn()->tu.str(target)}': a nullable pointer becomes raw only with its own pointee or as 'unsafe *void'",
            )

            b.first(n->range)
            b.note(
                n->operand->range.start,
                f"cast it to '{own}' first, then reinterpret that raw pointer as '{self.dyn()->tu.str(target)}'",
            )

            b.insert(n->operand->range.start, "(", "chain the casts")
            b.insert(n->operand->range.end, f" as {own})", "chain the casts")
            b.emit()
            n->poison()
            return &null
        }

        n->null_lift = true
        return inner
    }

    /// The value of nullable `src` has an `op as` yielding `target`
    /// (its `?` stripped): the conversion rung 5c would pick for a `T`.
    priv fn _value_converts(self, src: *Type, target: *Type) -> bool {
        var inner: *Type? = self.dyn()->tu.nullable_inner(canon_unqual(src))
        if inner == &null || inner->is_dependent() {
            return false
        }

        var cands: [*Decl]
        self.dyn()->ml.lookup(
            inner,
            DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
            &cands,
        )

        var unsafe *et = self.dyn()->tu.strip_nullable(target)
        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f == &null {
                continue
            }

            var *uf = cast<FunctionDecl>(cands[i])
            if decl_extension_of(uf) != &null {
                var inner_u: *Type? = canon_unqual(inner)
                var et_u:    *Type? = canon_unqual(et)
                if self.dyn()->conv.conversion_yields(uf, inner_u, et_u) {
                    return true
                }

                continue
            }

            var rt: *Type? = self.dyn()->fn_return_type(f)
            if rt != &null && rt->is_dependent() {
                var sb = Substitution(self.dyn()->sc)
                sb.bind_from_record(inner)
                var *srt? = sb.substitute(rt)
                if srt != &null {
                    rt = srt
                }
            }

            if rt != &null && rt == et {
                return true
            }
        }

        return false
    }

    /// SC027E on `x as U` from a `T?` not proven non-null where `T`
    /// converts to `U`: the conversion takes the value, which this read
    /// does not have. Always null.
    priv fn _unproven_value_cast(self, n: *TypeCastExpr, src: *Type, target: *Type) -> *Type? {
        var ss = self._src_name(n->null_lift, n->operand, src)
        var ts = self.dyn()->tu.str(target)
        var vs = self.dyn()->tu.str(
            self.dyn()->tu.nullable_inner(canon_unqual(src)),
        )

        var b = self.dyn()->sc->diag->report(
            DiagID::SC027E,
            n->range.start,
            f"no conversion from '{ss}' to '{ts}': '{vs}' converts, but this '{ss}' may be null",
        )

        b.first(n->range)
        if self.dyn()->tu.nullable_inner(canon_unqual(target)) == &null {
            b.note(
                n->operand->range.start,
                f"test it for null first ('if x?' proves it), supply a value with '??', or cast to '{ts}?' to keep null",
            )
        } else {
            b.note(
                n->operand->range.start,
                "test it for null first ('if x?' proves it), or supply a value with '??'",
            )
        }

        b.emit()
        n->poison()
        return &null
    }

    /// A slice cast to a vector that its `op as` (5c) did not take, or an
    /// array cast to a vector: SC027E. `target` is the vector, nullable
    /// stripped, spelled as written unless the written type is the nullable.
    /// A slice to a vector of other elements names the one the slice does
    /// convert to; an array to a vector of its own elements gets the
    /// owning copy, `to_vec()`, as the fix-it. Always null.
    priv fn _slice_to_vector(self, n: *TypeCastExpr, src: *Type, target: *Type?) -> *Type? {
        var vec = self.dyn()->tu.str(target)
        if !is_null_addr(n->target)
            && n->target->range.is_valid()
            && canon_unqual(n->target->canonical) == canon_unqual(target) {
            vec = self.dyn()->sc->ctx->get_spelling(n->target->range)
        }

        var unsafe *se = self.dyn()->tu.container_elem(src)
        var unsafe *te = self.dyn()->tu.container_elem(target)
        var same = se != &null && te != &null && canon_unqual(se) == canon_unqual(te)
        if self.dyn()->tu.element_of(src) != &null {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC027E,
                n->range.start,
                f"no conversion from '{self._src_name(n->null_lift, n->operand, src)}' to '{vec}': an array does not convert to a vector",
            )

            b.first(n->range)
            // the edit names the array's own members (`a.m()` is `a[0..].m()`),
            // so it only fits where the vector holds the array's elements and
            // the cast is the whole value (not a nullable target); appended
            // to the operand as written, which only a name or a member chain
            // binds tighter than
            var *bare? = self.dyn()->tu.strip_parens(n->operand)
            var as_at  = self._as_offset(n)
            if same
                && !n->null_lift
                && as_at != 0
                && canon_unqual(n->target->canonical) == canon_unqual(target)
                && (isa_and_present<NamedIdentExpr>(bare) || isa_and_present<ChainExpr>(bare)) {
                b.fix(
                    SourceRange::from_bounds(
                        n->range.start.advance(as_at),
                        n->range.end,
                    ),
                    ".to_vec()",
                    "copy the elements into a new vector",
                )
            }

            b.emit()
            n->poison()
            return &null
        }

        if !same && se != &null {
            var b = self.dyn()->sc->diag->report(
                DiagID::SC027E,
                n->range.start,
                f"no conversion from '{self._src_name(n->null_lift, n->operand, src)}' to '{vec}': a slice converts only to a vector of its own elements, '[{self.dyn()->tu.str(canon_unqual(se))}]'",
            )

            b.first(n->range)
            b.emit()
            n->poison()
            return &null
        }

        return self._no_conversion(n, src, target, &null, false)
    }

    /// The error for a cast no rung converts: the bound that would grant
    /// it when the source is a bounds-checked parameter `cg`, SC027E
    /// otherwise. Always null.
    priv fn _no_conversion(self,
                           n:       *TypeCastExpr,
                           src:     *Type,
                           target:  *Type?,
                           cg:      *Decl?,
                           bounded: bool) -> *Type? {
        if cg != &null {
            self.dyn()->needs_bound(
                n,
                cg,
                bounded,
                f"'as {self.dyn()->tu.str(target)}' on '{self.dyn()->tu.head_spelling(src)}' needs a bound that declares 'op as' returning '{self.dyn()->tu.str(self.dyn()->tu.strip_nullable(target))}'",
            )

            return &null
        }

        self.dyn()->fail(
            n,
            DiagID::SC027E,
            f"no conversion from '{self._src_name(n->null_lift, n->operand, src, target)}' to '{self.dyn()->tu.str_apart(target, src)}'",
        )

        return &null
    }

    /// Every variant of `en` has its value written (StmtTyping), or the
    /// enum has no variants at all.
    priv fn _enum_values_known(self, en: *EnumDecl) -> bool {
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || !v->value.ok {
                return false
            }
        }

        return true
    }

    /// The closed plain enum the cast `n` targets (through a `?`), or null.
    fn closed_enum_of(self, n: *TypeCastExpr?) -> *EnumDecl? {
        if n == &null || n->type_ == &null {
            return &null
        }

        var ted: *EnumDecl? = dyn_cast_if_present<EnumDecl>(
            self.dyn()->tu.record_decl(self.dyn()->tu.strip_nullable(n->type_)),
        )

        if ted == &null || unwrap!(ted)->is_adt || ted->is_open {
            return &null
        }

        return ted
    }

    /// A variant of `en` has the value `c`.
    priv fn _has_variant_of(self, en: *EnumDecl, const c: IntConst) -> bool {
        for var i: usize = 0; i < en->variants.size(); ++i {
            if en->variants[i]->value.neg == c.neg && en->variants[i]->value.mag == c.mag {
                return true
            }
        }

        return false
    }

    /// `v as E` into closed plain enum `en`: a constant `n`'s operand
    /// must be one of E's values (SC001E otherwise); anything else is
    /// checked at run time (TypeCastExpr::enum_check). A variant whose own
    /// value failed already said so, and the cast says nothing more.
    fn check_closed_enum_cast(self, n: *TypeCastExpr?, en: *EnumDecl?) {
        if n == &null || en == &null || n->is_poisoned() || is_null_addr(n->operand) {
            return
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || !v->value.ok {
                return
            }
        }

        var ce = ConstEval(self.dyn()->sc)
        var c  = ce.eval_int(n->operand)
        if !c.ok || c.overflow {
            n->enum_check = en
            return
        }

        if self._has_variant_of(unwrap!(en), c) {
            // checked where the run time may read another value, or is known to
            // compute no variant: an 'eval' takes no check, and an operand may
            // have no type yet
            var r = ce.value_of(n->operand)
            if ce.reads_volatile
                || r.ok && (r.overflow || !self._has_variant_of(unwrap!(en), r)) {
                n->enum_check = en
            }

            return
        }

        var *d  = unsafe (en as *Decl)
        var nm  = self.dyn()->tu.decl_name(d)
        var u   = self.dyn()->tu.str(self._enum_underlying(en))
        var val = ce.str(c)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC252E,
            n->range.start,
            f"{val} is not a value of '{nm}': a closed enum holds only its variants' values",
        )

        b.first(n->operand->range, f"this is {val}")
        b.note(
            en->range.start,
            f"'{nm}' is declared here; it is closed, so a value no variant has is an error",
        )

        if !self.dyn()->tu.is_foreign(d) {
            b.insert(
                en->range.start,
                LangAttrs::at(LangAttrs::open_enum()) + " ",
                f"declare '{nm}' {LangAttrs::quoted(LangAttrs::open_enum())} to let it hold any '{u}'",
            )
        }

        b.emit()
        n->poison()
    }

    /// The definition of plain enum `e` when its word is the compiler's
    /// pick: closed, no `derives`, Kairo's, values typed; else null. A
    /// value that failed is already reported; the exact rule stands in.
    priv fn _compiler_width_enum(self, e: *EnumDecl) -> *EnumDecl? {
        var unsafe *def           = e->definition()
        var        d:   *EnumDecl = if (def != &null) => (unsafe (def as *EnumDecl)) else => e
        if d->underlying != &null
            || d->is_open
            || d->is_adt
            || d->is_imported()
            || !self._enum_values_known(d) {
            return &null
        }

        return d
    }

    priv fn _enum_underlying(self, e: *EnumDecl) -> *Type? {
        if e->underlying != &null && unwrap!(e->underlying)->canonical != &null {
            return unwrap!(e->underlying)->canonical
        }

        return self.dyn()->enum_backing(e)
    }

    /// The declaration of the bare generic parameter pointee `tp` names;
    /// null for a pack or any other type.
    priv fn _param_decl(self, tp: *Type) -> *GenericParamDecl? {
        var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(tp))
        if g == &null || g->is_pack || g->owner == &null {
            return &null
        }

        var gps = decl_generic_params(g->owner)
        if (g->param_index as usize) >= gps.size() {
            return &null
        }

        var *gp = gps[g->param_index as usize]
        if is_null_addr(gp) {
            return &null
        }

        return gp
    }

    /// Pointee `tp` is a `: type` parameter, whose uses are C++'s to check.
    priv fn _is_duck(self, tp: *Type) -> bool {
        var *gp? = self._param_decl(tp)
        return gp != &null && gp->kind_bound == GenericParamKindBound::Duck
    }

    /// Pointee `tp` is a bare generic parameter X that every instance makes
    /// a class derived from record pointee `sp`: one of X's `derives`
    /// bounds is `sp` or reaches it (`X derives Stmts<X>` with `Stmts<T>
    /// derives Rav<T>` casts a `*Rav<X>` down too). A `: type` X is C++'s to
    /// check (`: type` bodies are checked per instance): the static_cast is written as is and clang
    /// rejects an instance whose X is not derived from the base, at that
    /// instance, never as a reinterpret. The upcast, `*X` to that base, is
    /// the implicit conversion's (Substitution::bound_derives_from).
    priv fn _bound_downcast(self, sp: *Type, tp: *Type) -> bool {
        if self._param_decl(tp) == &null {
            return false
        }

        if self._is_duck(tp) {
            return true
        }

        return Substitution(self.dyn()->sc).bound_derives_from(
            tp,
            canon_unqual(sp),
        )
    }

    /// The first argument of record pointee `sp` that names the parameter
    /// pointee `tp` is (`Mixin<X>` for X); usize::MAX when none does.
    priv fn _param_arg(self, sp: *Type, tp: *Type) -> usize {
        var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(tp))
        var args: FrozenList<*Type> = self.dyn()->tu.record_args(sp)
        for var i: usize = 0; i < args.size(); ++i {
            if mentions(args[i], g) {
                return i
            }
        }

        return usize::MAX
    }

    /// The static cast `n` from `*K<X>` to `*X` takes the object for part of
    /// an X, so every object with a `K<Q>` has to be one: MixinObjectCheck
    /// asks that of the program, given the cast.
    priv fn _note_mixin_cast(self,
                             n:      *TypeCastExpr,
                             src:    *Type,
                             target: *Type,
                             sp:     *Type,
                             tp:     *Type) {
        var arg: usize = self._param_arg(sp, tp)
        var base: *Decl? = NameLookup::representative(
            self.dyn()->tu.pattern_of(self.dyn()->tu.record_decl(sp)),
        )

        if self._is_duck(tp) || arg == usize::MAX || base == &null {
            return
        }

        var x = MixinCast()
        x.base = base
        x.arg  = arg as u32
        x.at   = n->range
        x.node = n as usize as u64
        x.from = self._src_name(n->null_lift, n->operand, src)
        x.to   = self.dyn()->tu.str(target)
        self.dyn()->sc->instances->add_mixin_cast(x)
    }

    /// SC091E: `T derives B` makes every T a B, but `sp`, a B that does not
    /// name T, may be the B of another class. The note gives the form that
    /// does say it: the checked cast when B has a runtime type to check, the
    /// claim in `unsafe` when it has none.
    priv fn _other_class_cast(self,
                              n:      *TypeCastExpr,
                              src:    *Type,
                              target: *Type,
                              sp:     *Type,
                              tp:     *Type) {
        var from: string = self._src_name(n->null_lift, n->operand, src)
        var to:   string = self.dyn()->tu.str(target)
        var base: string = self.dyn()->tu.str(canon_unqual(sp))
        var leaf: string = self.dyn()->tu.str(canon_unqual(tp))
        var virt: bool = self.dyn()->tu.is_polymorphic(
            self.dyn()->tu.record_decl(sp),
        )

        self.dyn()->sc->diag->report(
            DiagID::SC091E,
            n->range.start,
            f"cannot cast '{from}' to '{to}': every '{leaf}' is a '{base}', but a '{base}' need not be a '{leaf}'",
        ).first(n->range)->note(
            n->range.start,
            if (virt) => (f"'as {to}?' checks the class of the object and is null when it is not a '{leaf}'")
            else => f"'{base}' has no virtual method, so the class of the object cannot be checked; 'unsafe (p as unsafe {to} as {to})' is your claim that it is a '{leaf}'",
        )->emit()
        n->poison()
    }

    /// Two pointers of one safety whose chains meet on one canonical once
    /// every level's cv is stripped: the only thing a cast between them can
    /// change is qualifiers.
    priv fn _same_pointer_shape(self, a: *Type, b: *Type) -> bool {
        var au: *Type? = canon_unqual(a)
        var bu: *Type? = canon_unqual(b)
        var ap: *Type? = self.dyn()->tu.pointee(au)
        var bp: *Type? = self.dyn()->tu.pointee(bu)
        if ap == &null || bp == &null {
            return false
        }

        if self.dyn()->tu.is_unsafe_ptr(unwrap!(au)) != self.dyn()->tu.is_unsafe_ptr(unwrap!(bu)) {
            return false
        }

        var apu: *Type? = canon_unqual(ap)
        var bpu: *Type? = canon_unqual(bp)
        if apu == bpu {
            return true
        }

        return self._same_pointer_shape(unwrap!(apu), unwrap!(bpu))
    }

    /// First pointee level (outermost first) where `target` lost a
    /// qualifier `src` had, or &null. Walks the shape _same_pointer_shape
    /// already proved.
    priv fn _dropped_at(self, src: *Type, target: *Type) -> *Type? {
        var sp: *Type? = self.dyn()->tu.pointee(canon_unqual(src))
        var tp: *Type? = self.dyn()->tu.pointee(canon_unqual(target))
        if sp == &null || tp == &null {
            return &null
        }

        if (canon_quals(sp) & ~canon_quals(tp)) != 0 {
            return sp
        }

        return self._dropped_at(unwrap!(sp), unwrap!(tp))
    }

    /// A pointer cast that only moves qualifiers but is not [conv.qual]:
    /// either a level lost one, or one was added below a level that is not
    /// `const` (the `**T -> **const T` hole).
    priv fn _qual_cast_error(self, n: *TypeCastExpr, src: *Type, target: *Type) {
        var racy = self.dyn()->tu.atomic_mismatch(src, target)
        if racy.size() > 0 {
            self.dyn()->sc->diag->report(
                DiagID::SC030E,
                n->range.start,
                f"cast from '{self._src_name(n->null_lift, n->operand, src)}' to '{self.dyn()->tu.str(target)}' adds or drops 'atomic'",
            ).first(n->range)->note(n->range.start, racy)->emit()
            n->poison()
            return
        }

        var *lost? = self._dropped_at(src, target)
        if lost != &null {
            var what = if (canon_has_const(lost)) => ("const") else => "volatile"
            self.dyn()->sc->diag->report(
                DiagID::SC030E,
                n->range.start,
                f"cast from '{self._src_name(n->null_lift, n->operand, src)}' to '{self.dyn()->tu.str(target)}' drops '{what}' from the pointee '{self.dyn()->tu.str(lost)}'",
            ).first(n->range)->note(
                n->range.start,
                "'as' can add 'const' to a pointee, never remove it, and cannot add it on one level while removing it on another; that is a reinterpret: 'as unsafe *T' inside an 'unsafe' block",
            )->emit()
            n->poison()
            return
        }

        self.dyn()->sc->diag->report(
            DiagID::SC030E,
            n->range.start,
            f"cast from '{self._src_name(n->null_lift, n->operand, src)}' to '{self.dyn()->tu.str(target)}' adds 'const' below a pointer that is not 'const'",
        ).first(n->range)->note(
            n->range.start,
            "the result could store a '*const T' through a '*T'; make every level above the added 'const' 'const' too",
        )->emit()
        n->poison()
    }

    /// A widening cast is redundant only where the value lands in a slot
    /// that already takes the SOURCE: `f(x as u32)` into a u32 parameter,
    /// `var y: u32 = x as u32`, `return x as u32`. `expected` is that
    /// slot. Anywhere else the cast is doing work the implicit rule would
    /// not: `var y = x as u32` picks y's type, and in `(b as u16) << 8`
    /// it picks the width the shift runs at; without it a u8 shift loses
    /// the high byte. Operator operands arrive with no expected type (see
    /// cast_operand_expected), so those never lint.
    priv fn _lint_widening(self, n: *TypeCastExpr, src: *Type, target: *Type?, expected: *Type?) {
        // A lifted cast judged `T`; its operand is the `T?`, which no
        // slot takes implicitly where the cast is needed at all.
        if n->null_lift {
            return
        }

        n->widening = true
        if expected == &null {
            return
        }

        if self.dyn()->conv.implicit(src, expected) == ImplicitRank::None {
            return
        }

        // An arm of a value `if`, `match` or `try`: the other arms have a
        // say (ControlTyping::_lint_arm_casts).
        if self.dyn()->arm == n {
            self.dyn()->arm_bare = src
            return
        }

        self._lint_redundant(n, src, target)
    }

    /// The redundant-cast lint for a slot whose type arrives after the cast
    /// was typed: a call argument, whose parameter is known only once
    /// overload resolution has run (arguments are typed with no expected
    /// type, so type_cast could not decide it). Same test as _lint_widening.
    ///
    /// `overloaded`: the callee had other candidates, or the slot deduces
    /// its type from the argument. The cast may be what selected this one
    /// (`f(x as u64)` beside `f(u32)`) or what T deduced, and removing it
    /// would pick another, so neither ever lints.
    fn lint_cast_into_slot(self, e: *Expr, slot: *Type?, overloaded: bool) {
        if slot == &null || overloaded {
            return
        }

        var n: *TypeCastExpr? = dyn_cast_if_present<TypeCastExpr>(
            self.dyn()->tu.strip_parens(e),
        )

        if n == &null || !n->widening || n->is_poisoned() {
            return
        }

        var *src? = n->operand->type_
        if src == &null {
            return
        }

        // A literal cast is redundant only into a slot of exactly its type
        // (see type_cast's same-type rung).
        // And only a bare literal adapts to a parameter: an if/else or a
        // binary operator over literals is typed before the call is
        // resolved, so without the cast it is an i32 the callee refuses.
        if self._is_literal_shape(n->operand) {
            if !self._is_plain_literal(n->operand) || canon_unqual(slot) != canon_unqual(n->type_) {
                return
            }
        }

        if self.dyn()->conv.implicit(src, slot) == ImplicitRank::None {
            return
        }

        self._lint_redundant(unwrap!(n), unsafe (src as *Type), n->type_)
    }

    /// SC253W on `p as *D`: it crashes on a miss, and the
    /// checked `p as *D?` lets the caller decide. The edit appends the `?`
    /// (`*D?` is `(*D)?`, Compiler/Spec/Nullables.md#the-pointer-suffix).
    priv fn _warn_asserting_downcast(self, n: *TypeCastExpr, td: *Decl) {
        var cast_text = self.dyn()->sc->ctx->get_spelling(n->range)
        var dn        = self.dyn()->tu.decl_name(td)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC253W,
            n->range.start,
            f"'{cast_text}' crashes the program when the object is not a '{dn}'; use '{cast_text}?' and test the result for cleaner handling",
        )

        b.first(n->range, "asserting downcast")
        b.note(td->range.start, named_declared_here(dn))
        b.insert(
            n->range.end,
            "?",
            "make it the checked downcast, null on a miss",
        )

        b.emit()
    }

    /// Whether `e` is a literal, through parens, a prefix operator
    /// (`-1`, `&null`), an if/else or a binary operator over literals: the
    /// operands whose type the cast decides.
    priv fn _is_literal_shape(self, e: *Expr) -> bool {
        var s: *Expr? = self.dyn()->tu.strip_parens(e)
        if isa_and_present<IntegerLiteralExpr>(s)
            || isa_and_present<FloatingLiteralExpr>(s)
            || isa_and_present<CharacterLiteralExpr>(s)
            || isa_and_present<BooleanLiteralExpr>(s)
            || isa_and_present<NullLiteralExpr>(s) {
            return true
        }

        var u: *UnaryOperatorExpr? = dyn_cast_if_present<UnaryOperatorExpr>(s)
        if u != &null {
            return self._is_literal_shape(u->operand)
        }

        // `(if c => 1 else => 2) as u32` and `(1 << 3) as u64`: literals all
        // the way down take the cast's type just the same.
        var ie: *IfExpr? = dyn_cast_if_present<IfExpr>(s)
        if ie != &null {
            return self._is_literal_shape(ie->then_expr) && self._is_literal_shape(ie->else_expr)
        }

        var be: *BinaryOperatorExpr? = dyn_cast_if_present<BinaryOperatorExpr>(
            s,
        )

        if be != &null {
            return self._is_literal_shape(be->lhs) && self._is_literal_shape(be->rhs)
        }

        return false
    }

    /// A literal, through parens and prefix operators only.
    priv fn _is_plain_literal(self, e: *Expr) -> bool {
        var s: *Expr? = self.dyn()->tu.strip_parens(e)
        if isa_and_present<IntegerLiteralExpr>(s)
            || isa_and_present<FloatingLiteralExpr>(s)
            || isa_and_present<CharacterLiteralExpr>(s)
            || isa_and_present<BooleanLiteralExpr>(s)
            || isa_and_present<NullLiteralExpr>(s) {
            return true
        }

        var u: *UnaryOperatorExpr? = dyn_cast_if_present<UnaryOperatorExpr>(s)
        if u != &null {
            return self._is_plain_literal(u->operand)
        }

        return false
    }

    /// Where the written ` as` of `n` begins, counted from the cast's start:
    /// the end of the operand as written, its own parentheses included. Read
    /// off the source text between the cast's start and its target type,
    /// since the operand's range leaves out its parentheses (they make no
    /// node) and so cannot say where the operand ends. 0 when that text does
    /// not end in `as`.
    priv fn _as_offset(self, n: *TypeCastExpr) -> usize {
        if is_null_addr(n->target) {
            return 0
        }

        var head = self.dyn()->sc->ctx->get_spelling(
            SourceRange::from_bounds(n->range.start, n->target->range.start),
        )

        var e = head.size()
        while e > 0 && is_blank(head[e - 1]) {
            e -= 1
        }

        if e < 3
            || head[e - 1] != ('s' as u8)
            || head[e - 2] != ('a' as u8)
            || !is_blank(head[e - 3]) {
            return 0
        }

        e -= 2
        while e > 0 && is_blank(head[e - 1]) {
            e -= 1
        }

        return e
    }

    /// The operand is a call of a generic callee (`__builtin_bswap(v) as u64`): which
    /// instance the call is decides what the cast does, so no instance's reading of
    /// it makes it redundant.
    priv fn _operand_is_generic_call(self, e: *Expr) -> bool {
        var c: *CallExpr? = dyn_cast_if_present<CallExpr>(
            self.dyn()->tu.strip_parens(e),
        )

        return c != &null && c->instance != &null
    }

    fn _lint_redundant(self, n: *TypeCastExpr, src: *Type, target: *Type?) {
        if self.dyn()->cast_decides || self._operand_is_generic_call(n->operand) {
            return
        }

        // `0xFFFFFFFF as char` is not redundant against a char slot: the
        // implicit literal path range-checks, the cast does not. The same for
        // byte: `0x1FF as byte` truncates where `var b: byte = 0x1FF` is an error.
        if (self.dyn()->tu.is_builtin(canon_unqual(target), BuiltinKind::Char)
            || self.dyn()->tu.is_builtin(
                canon_unqual(target),
                BuiltinKind::Byte,
            ))
            && isa_and_present<IntegerLiteralExpr>(
                self.dyn()->tu.strip_parens(n->operand),
            ) {
            return
        }

        var b = self.dyn()->sc->diag->report(
            DiagID::SC031W,
            n->range.start,
            f"redundant cast: '{self.dyn()->tu.str(src)}' converts to '{self.dyn()->tu.str(target)}' implicitly",
        )

        b.first(n->range)
        // The edit is the ` as T` and nothing else (_as_offset).
        var as_at = self._as_offset(n)
        if as_at != 0 {
            b.remove(
                SourceRange::from_bounds(
                    n->range.start.advance(as_at),
                    n->range.end,
                ),
                "remove the cast",
            )
        }

        b.emit()
    }
}
