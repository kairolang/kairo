/// --- The Kairo Project --------------------- Sema/Check/LaneLevel.k --- ///
///
/// A lane vector passed by value across a CPU-level boundary.
///
///   \detail
///     A lane vector whose width has a by-value form that depends on a
///     feature (`__builtin_f32x8` and `avx` on x86-64) crosses a call by value
///     only where both sides use one form. The file's level is the one both
///     sides of a call inside this build share, so what is checked here is
///     the side that is not built with it:
///
///       a function another file or C can call, not `inline` and not
///       generic (fn_crosses_tu, `@export`): the file's level has every
///       feature;
///       a call of an imported function that is a real call: the same, from
///       the calling file (imported text);
///       a function value type written with one by value: the same;
///       `--kernel-mode` on x86-64, or an architecture with no row: no
///       by-value occurrence at all.
///
///     A by-value occurrence is a parameter or the result, of a lane type or
///     of a type holding one by value (held_lanes); a pointer and an `@inout`
///     parameter are not. What `@target` adds (direct calls inside
///     a file, the conversion of a function built with it) is
///     TargetCheck's, which reads the occurrences from here.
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

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_generic_params,
    decl_is_imported,
    peel_ref,
}
import AST::ExprFacts::{
    bitcast_callee,
    callee_decl,
    callee_expr_decl,
    strip_parens,
}
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    LaneVectorType,
    canon_unqual,
    lane_spelling_raw,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    InitField,
    LANE_PATH_FMA,
    LANE_PATH_MINMAX,
    LANE_PATH_PSHUFB,
    LANE_PATH_SCALAR,
    LANE_PATH_SQRT,
    LANE_PATH_SWIZZLE,
    LANE_PATH_TBL,
    UnsafeExpr,
}
import AST::Node::Types::FunctionPointerType
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::{
    decl_in_library,
    fn_crosses_tu,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Interop::Clang::Subtarget::{
    TargetFamily,
    feature_words,
    ieee_lane_unit,
    subtarget_fuses,
    target_family,
}
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::SemaContext::SemaContext
import Sema::Type::LaneForm::LaneFormKind
import Sema::Type::LaneRules::{
    LaneArch,
    as_lane,
    held_lanes,
    lane_arch,
    lane_key_features,
    lane_level_has,
    lane_query_kind,
}
import Sema::Type::TargetFeatures::{
    fn_set,
    level_set,
    target_words,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// One by-value occurrence of a lane type in a signature: a parameter or
/// the result whose type `ty` is a lane type or holds the `held` ones.
pub class LaneOcc {
    pub var ty:   *Type?            = null
    pub var held: [*LaneVectorType]
    pub var at:   SourceRange       = SourceRange::invalid()
    pub var verb: string
}

/// `t` as a by-value occurrence at `at`: the lane types it holds by
/// value, none when it is no occurrence.
pub fn lane_by_value(sc: *SemaContext, t: *Type?, at: SourceRange, const verb: string) -> LaneOcc {
    var o = LaneOcc { ty: t, at: at, verb: verb.copy() }
    if t != &null && t->canonical != &null && !unwrap!(t->canonical)->is_dependent() {
        held_lanes(sc, t, &o.held, 0)
    }

    return o
}

/// Every by-value lane type of the function value type `ft`'s signature,
/// as one occurrence at `at`.
pub fn fn_type_lanes(sc: *SemaContext, ft: *FunctionPointerType, at: SourceRange) -> LaneOcc {
    var o = lane_by_value(sc, ft->return_type, at, "")
    for var i: usize = 0; i < ft->params.size(); ++i {
        if i < ft->modes.size() && ft->modes[i] == ParamMode::Inout {
            continue
        }

        var p = lane_by_value(sc, ft->params[i], at, "")
        for var j: usize = 0; j < p.held.size(); ++j {
            if !(p.held[j] in o.held) {
                o.held.push(p.held[j])
            }
        }
    }

    return o
}

/// The key features of `o`'s lane types that exactly one of the feature sets
/// `a` and `b` has, each once: where two sides' by-value forms differ.
pub fn lane_key_diff(sc:      *SemaContext,
                     const o: LaneOcc,
                     const a: [string],
                     const b: [string]) -> [string] {
    var out: [string]
    var arch          = lane_arch(sc)
    for var i: usize = 0; i < o.held.size(); ++i {
        var ks = lane_key_features(arch, o.held[i]->width_bits())
        for var j: usize = 0; j < ks.size(); ++j {
            var nm = ks[j].name.copy()
            if (nm in a) != (nm in b) && !(nm in out) {
                out.push(nm)
            }
        }
    }

    return out
}

/// Each by-value occurrence in `f`'s signature, in order.
pub fn lane_occurrences(sc: *SemaContext, f: *FunctionDecl) -> [LaneOcc] {
    var out: [LaneOcc]
    for var i: usize = 0; i < f->params.size(); ++i {
        var *p = f->params[i]
        if p->is_self || p->mode == ParamMode::Inout {
            continue
        }

        var o = lane_by_value(sc, p->type_, p->range, "takes")
        if o.held.size() > 0 {
            out.push(o)
        }
    }

    if f->return_type != &null {
        var o = lane_by_value(sc, f->return_type, unwrap!(f->return_type)->range, "returns")
        if o.held.size() > 0 {
            out.push(o)
        }
    }

    return out
}

pub class LaneLevelCheck derives RecursiveASTVisitor<LaneLevelCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The file's level `B` (TargetFeatures::level_set), asked once.
    priv var _level:      [string]
    priv var _level_done: bool     = false
    /// The functions around the walk, innermost last; null for a closure,
    /// which is built at the file's level.
    priv var _fns: [*FunctionDecl?]
    /// FS of `_fs_of` (TargetFeatures::fn_set), asked once per function.
    priv var _fs:       [string]
    priv var _fs_of:    *FunctionDecl? = null
    priv var _fs_valid: bool           = false

    fn LaneLevelCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// The features `v`'s by-value form needs that the file's level lacks.
    /// The level is the backend's feature set for the compile line and the
    /// file's `@set_file_target` line; with no backend to ask, the
    /// compile line's feature macros.
    priv fn _lacks(self, v: *LaneVectorType) -> [string] {
        if !self._level_done {
            self._level      = level_set(self.sc)
            self._level_done = true
        }

        var *lv           = &self._level
        var out: [string]
        var fs = lane_key_features(lane_arch(self.sc), v->width_bits())
        for var i: usize = 0; i < fs.size(); ++i {
            var has = if (lv->is_empty()) => (lane_level_has(self.sc, fs[i].mac))
                      else => fs[i].name in *lv
            if !has {
                out.push(fs[i].name.copy())
            }
        }

        return out
    }

    /// The features the by-value forms of `o`'s lane types need that the
    /// file's level lacks, each once, as `'avx512f' and 'avx'`; "" when it
    /// has them all.
    priv fn _missing(self, o: *LaneOcc) -> string {
        var seen: [string]
        var out            = ""
        for var i: usize = 0; i < o->held.size(); ++i {
            var ls = self._lacks(o->held[i])
            for var j: usize = 0; j < ls.size(); ++j {
                if ls[j] in seen {
                    continue
                }

                seen.push(ls[j].copy())
                if out.size() > 0 {
                    out += " and "
                }

                out += "'" + ls[j] + "'"
            }
        }

        return out
    }

    /// `o`'s type as a message names it: the lane type itself, or the type
    /// holding it.
    priv fn _occ_name(self, o: *LaneOcc) -> string {
        return self._tu.str(o->ty)
    }

    /// For a type that holds a lane type, the note naming the held one whose
    /// form needs the most of what the level lacks; nothing for a lane type.
    priv fn _note_held(self, b: *DiagBuilder, o: *LaneOcc) {
        if o->held.size() == 0 || as_lane(o->ty) != &null {
            return
        }

        var *w = o->held[0]
        var wn = self._lacks(w).size()
        for var i: usize = 1; i < o->held.size(); ++i {
            var n = self._lacks(o->held[i]).size()
            if n > wn {
                w  = o->held[i]
                wn = n
            }
        }

        b->note(
            o->at.start,
            f"'{self._occ_name(o)}' holds '{w->spelling()}' by value",
        )
    }

    /// Why no lane vector crosses a call by value at all on this compile
    /// ('s last row), or "".
    priv fn _no_vector_registers(self) -> string {
        var a   = lane_arch(self.sc)
        var *ci = self.sc->ctx->ci
        if (a == LaneArch::X86_64 || a == LaneArch::X86_64Mac)
            && !is_null_addr(ci)
            && ci->no_vector_code() {
            return f"a lane vector cannot be passed by value when the target has no vector registers enabled ('{ci->soft_float_option()}')"
        }

        if a == LaneArch::Unknown {
            var nm = if (!is_null_addr(ci)) => (ci->target.arch_name.copy()) else => "this target"
            return f"passing a lane vector by value is not available for '{nm}' yet"
        }

        return ""
    }

    /// The no-vector-registers error at `at` when the compile has no vector registers for a
    /// by-value lane vector. True: reported.
    priv fn _report_no_registers(self, at: SourceRange) -> bool {
        var why = self._no_vector_registers()
        if why.size() == 0 {
            return false
        }

        var b = self.sc->diag->report(DiagID::SC437E, at.start, why)
        b.first(at)
        b.note(at.start, "pass a pointer")
        b.emit()
        return true
    }

    priv fn _by_value(self, t: *Type?, at: SourceRange, const verb: string) -> LaneOcc {
        return lane_by_value(self.sc, t, at, verb)
    }

    priv fn _signature(self, f: *FunctionDecl) -> [LaneOcc] {
        return lane_occurrences(self.sc, f)
    }

    fn visit_function_decl(self, f: *FunctionDecl) -> bool {
        if decl_is_imported(f) || f->is_poisoned() {
            return true
        }

        var exported = AttrFacts::export_name(f) != ""
        var crosses = (fn_crosses_tu(f) || exported)
            && !f->is_inline()
            && decl_generic_params(f).size() == 0
        var regs = self._no_vector_registers().size() > 0
        var occ  = self._signature(f)
        for var i: usize = 0; i < occ.size(); ++i {
            var *o = &occ[i]
            if regs {
                self._report_no_registers(o->at)
                continue
            }

            if !crosses {
                continue
            }

            var miss = self._missing(o)
            if miss.size() == 0 {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC436E,
                o->at.start,
                f"'{self._tu.decl_name(f)}' is visible outside this file and {o->verb} '{self._occ_name(o)}' by value, which needs {miss} at this file's CPU level",
            )

            b.first(o->at)
            self._note_held(&b, o)
            if exported {
                b.note(
                    o->at.start,
                    f"pass a pointer, or build this file at a level with {miss}",
                )
            } else {
                b.note(
                    o->at.start,
                    "mark it 'inline' or 'priv', or pass a pointer",
                )
            }

            b.emit()
        }

        return true
    }

    /// A call of an imported function that is a real call. An
    /// imported `inline` one (the vendor intrinsics) is compiled into this
    /// file at its level and crosses nothing.
    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        self._fns.push(n)
        var *r = RecursiveASTVisitor<LaneLevelCheck>::traverse_function_decl(
            self,
            n,
        )

        self._fns.pop()
        return r
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        var none: *FunctionDecl? = null
        self._fns.push(none)
        var *r = RecursiveASTVisitor<LaneLevelCheck>::traverse_closure_expr(
            self,
            n,
        )

        self._fns.pop()
        return r
    }

    /// FS of the function the walk is in (a closure's: the file's level).
    priv fn _fn_features(self) -> *[string] {
        var f: *FunctionDecl? = null
        if self._fns.size() > 0 {
            f = self._fns[self._fns.size() - 1]
        }

        if !self._fs_valid || self._fs_of != f {
            self._fs       = fn_set(self.sc, f)
            self._fs_of    = f
            self._fs_valid = true
        }

        return &self._fs
    }

    /// CallExpr::lane_path and lane_path_f64 of the form `n`. The path
    /// depends on the lane type, so an operand whose type is a type
    /// parameter gets the answer for each float width (and for the 16-byte
    /// lookup), and the instance picks one.
    priv fn _lane_paths(self, n: *CallExpr, k: LaneFormKind) {
        var *t? = if (n->args.size() > 0) => (n->args[0]->type_) else => n->type_
        var *v? = as_lane(t)
        if v != &null {
            var fits = if (k == LaneFormKind::Lookup) => (v->lane_bits() == 8 && v->lanes == 16)
                       else => v->is_float_lanes()
            n->lane_path = self._lane_path(k, fits, v->lane == BuiltinKind::F64)
            n->lane_path_f64 = n->lane_path
            return
        }

        if t != &null && unwrap!(t)->is_dependent() {
            // the native lookups fall back to the lane loop at another shape
            n->lane_path     = self._lane_path(k, true, false)
            n->lane_path_f64 = self._lane_path(k, true, true)
        }
    }

    /// The path of form `k` on lanes `fits` it (float lanes; for `lookup`,
    /// 8-bit lanes, 16 of them), `f64` lanes when `wide`: for each form
    /// that has one, whether the features of the function it is written
    /// in give the instruction on an IEEE unit, or per lane on the scalar
    /// unit where only the vector unit is not IEEE. Anything else is the
    /// software path.
    priv fn _lane_path(self, k: LaneFormKind, fits: bool, wide: bool) -> u8 {
        var fma  = k == LaneFormKind::Fma
        var sqrt = k == LaneFormKind::Sqrt
        var minmax = k == LaneFormKind::Min
            || k == LaneFormKind::Max
            || k == LaneFormKind::ReduceMin
            || k == LaneFormKind::ReduceMax
        var lookup = k == LaneFormKind::Lookup
        if k == LaneFormKind::ReduceAdd || k == LaneFormKind::ReduceMul {
            return if (fits && self._scalar_lanes(wide)) => (LANE_PATH_SCALAR) else => 0
        }

        if (!fma && !sqrt && !minmax && !lookup) || !fits {
            return 0
        }

        var w = target_words(self.sc)
        if !w.ok {
            return 0
        }

        var *fs = self._fn_features()
        if "soft-float" in *fs {
            return 0
        }

        var fam = target_family(w.triple)
        if lookup {
            if fam == TargetFamily::X86 && "ssse3" in *fs {
                return LANE_PATH_PSHUFB
            }

            if fam == TargetFamily::AArch64 && "neon" in *fs {
                return LANE_PATH_TBL
            }

            if fam == TargetFamily::Wasm && "simd128" in *fs {
                return LANE_PATH_SWIZZLE
            }

            return 0
        }

        if !ieee_lane_unit(fam, fs, wide) {
            // The scalar unit, one lane at a time, only where the backend
            // keeps it scalar: it folds per-lane PowerPC and MIPS float
            // code back onto Altivec and MSA, which flush subnormals, but
            // never onto 32-bit ARM Advanced SIMD. Min and max keep the
            // integer formula, which no unit can get wrong.
            var arm = fam == TargetFamily::Arm
            if sqrt && (arm || (fam == TargetFamily::Ppc && "fsqrt" in *fs)) {
                return LANE_PATH_SQRT | LANE_PATH_SCALAR
            }

            if fma && arm && subtarget_fuses(w.triple, w.cpu, feature_words(*fs), wide, false) {
                return LANE_PATH_FMA | LANE_PATH_SCALAR
            }

            return 0
        }

        var fd   = (if (wide) => ("d") else => "f") in *fs
        var a64  = fam == TargetFamily::AArch64 && "fp-armv8" in *fs
        var risc = (fam == TargetFamily::RiscV64 || fam == TargetFamily::RiscV32) && fd
        if fma {
            var fuses = subtarget_fuses(
                w.triple,
                w.cpu,
                feature_words(*fs),
                wide,
                true,
            )

            return if (fuses) => (LANE_PATH_FMA) else => 0
        }

        if sqrt {
            var has = fam == TargetFamily::X86
                || a64
                || risc
                || fam == TargetFamily::Wasm
                || fam == TargetFamily::S390x
                || (fam == TargetFamily::LoongArch && fd)
                || (fam == TargetFamily::Ppc && "vsx" in *fs)
            return if (has) => (LANE_PATH_SQRT) else => 0
        }

        // The backend expands `minimum` / `maximum` inline here; elsewhere
        // it may call `fminimumf`, which no C library this ships has.
        var inline_mm = fam == TargetFamily::X86 || a64 || risc || fam == TargetFamily::Wasm
        return if (inline_mm) => (LANE_PATH_MINMAX) else => 0
    }

    /// Float lane arithmetic of `f64` lanes when `wide`, else `f32`, runs per
    /// lane on the scalar unit: the vector unit of the function the walk is
    /// in flushes subnormals, and the backend keeps per-lane code on the
    /// scalar unit. Only 32-bit ARM with
    /// `neon` (its `f32` lanes): PowerPC and MIPS fold per-lane float code
    /// back onto Altivec and MSA.
    priv fn _scalar_lanes(self, wide: bool) -> bool {
        var w = target_words(self.sc)
        if !w.ok {
            return false
        }

        var *fs = self._fn_features()
        var fam = target_family(w.triple)
        return fam == TargetFamily::Arm && !("soft-float" in *fs) && !ieee_lane_unit(fam, fs, wide)
    }

    /// Operator `k` on an operand of type `t` is a float lane `+ - * /` or
    /// comparison that runs per lane on the scalar unit (_scalar_lanes).
    priv fn _scalar_op(self, t: *Type?, k: TokenKind) -> bool {
        var arith = k == TokenKind::OpPlus
            || k == TokenKind::OpMinus
            || k == TokenKind::OpStar
            || k == TokenKind::OpSlash
        if (!arith && !OperatorFacts::is_comparison(k)) || t == &null {
            return false
        }

        // through a reference, as EmitIR finds the lane operand
        var *v? = as_lane(peel_ref(canon_unqual(unwrap!(t)->canonical)))
        return v != &null && v->is_float_lanes() && self._scalar_lanes(v->lane == BuiltinKind::F64)
    }

    fn traverse_value_forms(self, f: *InitField) {
        self.sc->diag->push_suppress()
        self.walk_value_forms(f)
        self.sc->diag->pop_suppress()
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if !n->is_poisoned() && !is_null_addr(n->lhs) {
            n->lane_scalar = self._scalar_op(n->lhs->type_, n->op_token.kind)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        var k = n->op_token.kind
        if !n->is_poisoned() && !is_null_addr(n->lhs) && k != TokenKind::OpEqual {
            n->lane_scalar = self._scalar_op(
                n->lhs->type_,
                OperatorFacts::compound_base(k),
            )
        }

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        var lk = lane_query_kind(n)
        if lk != LaneFormKind::Unknown {
            self._lane_paths(n, lk)
            return true
        }

        var *bc? = bitcast_callee(n)
        if bc != &null && decl_in_library(bc) {
            if !self._bitcast_mask(n) {
                self._bitcast_operands(n)
            }

            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))

        if f == &null || !decl_is_imported(f) || f->is_inline() {
            return true
        }

        var occ = self._signature(unwrap!(f))
        if occ.size() == 0 {
            return true
        }

        if self._report_no_registers(n->range) {
            return true
        }

        var nm = self._tu.decl_name(f)
        for var i: usize = 0; i < occ.size(); ++i {
            var *o   = &occ[i]
            var miss = self._missing(o)
            if miss.size() == 0 {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC436E,
                n->range.start,
                f"'{nm}' is an imported function that {o->verb} '{self._occ_name(o)}' by value, which needs {miss} at this file's CPU level",
            )

            b.first(n->range)
            self._note_held(&b, o)
            b.note(
                n->range.start,
                f"pass a pointer, or build this file at a level with {miss}",
            )

            b.emit()
            return true
        }

        return true
    }

    /// The bitcast-of-mask error: `__builtin_bitcast` with a mask on either side. A mask's
    /// bits are its stored lanes (0 and -1); `as` is how it converts. True when reported.
    priv fn _bitcast_mask(self, n: *CallExpr) -> bool {
        var *m? = as_lane(n->type_)
        if (m == &null || !m->is_mask) && n->args.size() == 1 {
            m = as_lane(n->args[0]->type_)
        }

        if m == &null || !m->is_mask {
            return false
        }

        var iv = lane_spelling_raw(
            'i' as u8,
            m->lane_bits() as u64,
            m->lanes as u64,
        )

        self.sc->diag->report(
            DiagID::SC439E,
            n->range.start,
            f"'__builtin_bitcast' does not take a mask; write 'm as {iv}'",
        ).first(n->range)->emit()
        return true
    }

    /// `__builtin_bitcast` between two types that are not both trivially
    /// copyable, or are not one size. A dependent type or a layout Sema does
    /// not predict has no answer here and is the backend's; a known mismatch
    /// is ours to report.
    priv fn _bitcast_operands(self, n: *CallExpr) {
        var *to?   = n->type_
        var *from? = n->args[0]->type_
        if to == &null || from == &null || to->canonical == &null || from->canonical == &null {
            return
        }

        if unwrap!(to->canonical)->is_dependent()
            || unwrap!(to->canonical)->is_instantiation_dependent()
            || unwrap!(from->canonical)->is_dependent()
            || unwrap!(from->canonical)->is_instantiation_dependent() {
            return
        }

        var *arg = n->args[0]
        for var side: usize = 0; side < 2; ++side {
            var *t = if (side == 0) => (unwrap!(from)) else => unwrap!(to)
            var f  = lifecycle_of(self.sc)->facts_of_type(t)
            if f.trivially_copyable != LifecycleTri::No {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC440E,
                n->range.start,
                f"'__builtin_bitcast' needs trivially copyable types, and '{self._tu.str(t)}' is not",
            )

            b.first(n->range)
            if side == 0 {
                b.note(
                    arg->range.start,
                    "this is the value being reinterpreted",
                )
            }

            b.emit()
            return
        }

        var q       = EnumLayoutQuery(self.sc)
        var fs: u64 = 0
        var ts: u64 = 0
        var al: u64 = 0
        if !q.size_of(from, &fs, &al) || !q.size_of(to, &ts, &al) || fs == ts {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC440E,
            n->range.start,
            f"'__builtin_bitcast' needs two types of one size: '{self._tu.str(to)}' is {ts} bytes, '{self._tu.str(from)}' is {fs} bytes",
        )

        b.first(n->range)
        b.note(arg->range.start, f"this value is {fs} bytes")
        b.emit()
    }

    /// A written function value type with a by-value lane vector.
    /// A type no source wrote (a binding's inferred type) has no place to
    /// report at: the value it came from is checked where it is written.
    fn visit_type(self, t: *Type) -> bool {
        if t->kind != TypeKind::FunctionPointerType
            || t->canonical == &null
            || t->range.is_invalid() {
            return true
        }

        var *ft? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(t->canonical),
        )

        if ft == &null {
            return true
        }

        self._fn_value_type(unwrap!(ft), t->range)
        return true
    }

    /// A binding whose function value type is inferred (`var g = hid`): no type
    /// is written, so the initializer is where the value's type is checked. A
    /// closure initializer is checked as a closure.
    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        var *init? = n->init
        if init == &null
            || isa_and_present<ClosureExpr>(init)
            || (n->type_ != &null && !unwrap!(n->type_)->range.is_invalid()) {
            return true
        }

        var *it? = unwrap!(init)->type_
        if it == &null || it->canonical == &null {
            return true
        }

        var *ft? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(it->canonical),
        )

        if ft == &null {
            return true
        }

        // `var g = unsafe k`, k built with the features the value lacks: the
        // conversion error (TargetCheck) is this rule's report for it, once
        var *x?  = strip_parens(init)
        var *ux? = dyn_cast_if_present<UnsafeExpr>(x)
        while ux != &null {
            x  = strip_parens(ux->operand)
            ux = dyn_cast_if_present<UnsafeExpr>(x)
        }

        var who: *FunctionDecl? = null
        if x != &null {
            who = dyn_cast_if_present<FunctionDecl>(callee_expr_decl(unwrap!(x)))
        }

        if who != &null
            && !lane_key_diff(
                self.sc,
                fn_type_lanes(self.sc, unwrap!(ft), unwrap!(init)->range),
                fn_set(self.sc, who),
                level_set(self.sc),
            ).is_empty() {
            return true
        }

        self._fn_value_type(unwrap!(ft), unwrap!(init)->range)
        return true
    }

    /// A closure is a function value of its own type.
    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        if n->type_ == &null || unwrap!(n->type_)->canonical == &null {
            return true
        }

        var *ft? = dyn_cast_if_present<FunctionPointerType>(
            canon_unqual(unwrap!(n->type_)->canonical),
        )

        if ft != &null {
            self._fn_value_type(unwrap!(ft), n->range)
        }

        return true
    }

    /// The function value type form for the function value type `ft` at
    /// `at`: code calling through a function value passes at the file's
    /// level.
    priv fn _fn_value_type(self, ft: *FunctionPointerType, at: SourceRange) {
        var o = fn_type_lanes(self.sc, ft, at)
        if o.held.size() == 0 {
            return
        }

        if self._report_no_registers(at) {
            return
        }

        var miss = self._missing(&o)
        if miss.size() == 0 {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC435E,
            at.start,
            f"a function value of type '{self._tu.str(ft)}' needs {miss} at this file's CPU level",
        )

        b.first(at)
        b.note(at.start, "take the vector by pointer")
        b.emit()
    }
}
