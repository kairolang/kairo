/// --- The Kairo Project ----------------------- Sema/Type/LaneRules.k --- ///
///
/// The target facts of the lane vector and mask types: which architecture
/// row of the by-value table a compile is on, the alignment of each width,
/// the features a width's by-value form depends on, and the one factory
/// every Sema site builds a lane type through.
///
///   \detail
///     The file's level is read from the target's predefined macros, the
///     same ones `defined!` answers from, so `--march`, `--mcpu` and
///     `--mfeatures` all count and nothing here keeps a second copy of the
///     command line.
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
import AST::ExprFacts::{
    callee_expr_decl,
    strip_parens,
}
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    LaneVectorType,
    RecordType,
    builtin_info,
    canon_unqual,
    lane_shape_of,
    lane_spelling_raw,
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
    EnumVariantDecl,
    FieldDecl,
    FunctionDecl,
    GenericParamDecl,
    StorageClass,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    IfExpr,
    ListLiteralExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    NullableType,
    PointerType,
    TypeExpr,
    ValueOp,
}
import AST::OperatorFacts::OperatorFacts
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::ConstEval::ConstEval
import Sema::SemaContext::SemaContext
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Sema::Type::VariadicEnum::VariadicEnum
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// A row of the architecture table: what decides alignment and the
/// by-value form of a lane vector on the compile's target.
pub enum LaneArch derives u8 {
    X86_64,
    X86_64Mac,
    I686,
    AArch64,
    Arm32,
    RiscV,
    Wasm32,
    Ppc64,
    Ppc32,
    S390x,
    Mips,
    LoongArch,
    /// An architecture with no row: nothing crosses a call by value.
    Unknown,
}

/// One feature a width's by-value form depends on: its backend name, for
/// messages, and the predefined mac that says the level has it.
pub class LaneFeature {
    pub var name: string
    pub var mac:  string
}

pub fn lane_arch_of(const arch: string, const os: string) -> LaneArch {
    if arch == "x86_64" || arch == "amd64" || arch == "x86_64h" {
        if os.starts_with("macos") || os.starts_with("darwin") {
            return LaneArch::X86_64Mac
        }

        return LaneArch::X86_64
    }

    if arch == "i386" || arch == "i486" || arch == "i586" || arch == "i686" || arch == "x86" {
        return LaneArch::I686
    }

    if arch.starts_with("aarch64") || arch.starts_with("arm64") {
        return LaneArch::AArch64
    }

    if arch.starts_with("arm") || arch.starts_with("thumb") {
        return LaneArch::Arm32
    }

    if arch.starts_with("riscv") {
        return LaneArch::RiscV
    }

    if arch == "wasm32" {
        return LaneArch::Wasm32
    }

    if arch.starts_with("powerpc64") || arch.starts_with("ppc64") {
        return LaneArch::Ppc64
    }

    if arch == "powerpc" || arch == "ppc" || arch == "powerpcle" || arch == "ppc32" {
        return LaneArch::Ppc32
    }

    if arch == "s390x" || arch == "systemz" {
        return LaneArch::S390x
    }

    if arch.starts_with("mips") {
        return LaneArch::Mips
    }

    if arch == "loongarch64" {
        return LaneArch::LoongArch
    }

    return LaneArch::Unknown
}

priv fn _feat(const name: string, const mac: string) -> LaneFeature {
    var f = LaneFeature{}
    f.name = name.copy()
    f.mac  = mac.copy()
    return f
}

/// The features the by-value form of a `width_bits` lane vector depends on
/// (the key column of the architecture table). Empty: one form at every
/// level, so the level rule never fires for it.
pub fn lane_key_features(a: LaneArch, width_bits: u32) -> [LaneFeature] {
    var o: [LaneFeature]
    match a {
        case LaneArch::X86_64, LaneArch::X86_64Mac {
            if width_bits == 512 {
                o.push(_feat("avx512f", "__AVX512F__"))
            }

            if width_bits >= 256 {
                o.push(_feat("avx", "__AVX__"))
            }
        } case LaneArch::I686 {
            o.push(_feat("sse", "__SSE__"))
            o.push(_feat("sse2", "__SSE2__"))
            if width_bits >= 256 {
                o.push(_feat("avx", "__AVX__"))
            }

            if width_bits == 512 {
                o.push(_feat("avx512f", "__AVX512F__"))
            }
        } case LaneArch::Wasm32 {
            o.push(_feat("simd128", "__wasm_simd128__"))
        } case LaneArch::Ppc64 {
            if width_bits == 128 {
                o.push(_feat("altivec", "__ALTIVEC__"))
            }
        } case LaneArch::Ppc32 {
            o.push(_feat("altivec", "__ALTIVEC__"))
        } case LaneArch::S390x {
            if width_bits == 128 {
                o.push(_feat("vector", "__VX__"))
            }
        } default {
            return o
        }
    }

    return o
}

/// The features the layout and alignment of a `width_bits` lane vector
/// depend on (the layout column of the architecture table). An
/// architecture with no row assumes every feature counts: the caller
/// compares whole levels there (`LaneArch::Unknown`).
pub fn lane_layout_features(a: LaneArch, width_bits: u32) -> [LaneFeature] {
    var o: [LaneFeature]
    if a == LaneArch::X86_64Mac {
        if width_bits == 512 {
            o.push(_feat("avx512f", "__AVX512F__"))
        }

        if width_bits >= 256 {
            o.push(_feat("avx", "__AVX__"))
        }
    } else if a == LaneArch::S390x {
        o.push(_feat("vector", "__VX__"))
    }

    return o
}

/// The compile's architecture row, from the resolved target.
pub fn lane_arch(sc: *SemaContext) -> LaneArch {
    var *ci = sc->ctx->ci
    if is_null_addr(ci) || ci->target.arch_name.size() == 0 {
        return LaneArch::X86_64
    }

    return lane_arch_of(ci->target.arch_name, ci->target.os_name)
}

/// Whether the file's level has the feature whose predefined mac is
/// `mac`. With no target macros known (a hand-built invocation) the
/// level is the architecture's baseline, which has none of them.
pub fn lane_level_has(sc: *SemaContext, const mac: string) -> bool {
    if sc->builtins == &null {
        return false
    }

    return unwrap!(sc->builtins)->macro_predefined(mac)
}

/// The alignment in bits of a `width_bits` lane vector on the compile's
/// target: the target C ABI's for the GNU vector type of the same size.
/// Two rows follow the file's level, the rest are fixed per architecture.
pub fn lane_align_bits(sc: *SemaContext, width_bits: u32) -> usize {
    var w = width_bits as usize
    match lane_arch(sc) {
        case LaneArch::AArch64 {
            return if (w > 128) => (128 as usize) else => w
        } case LaneArch::Arm32 {
            return 64
        } case LaneArch::X86_64Mac {
            if w == 512 && lane_level_has(sc, "__AVX512F__") {
                return 512
            }

            if w >= 256 && lane_level_has(sc, "__AVX__") {
                return 256
            }

            return 128
        } case LaneArch::S390x {
            if lane_level_has(sc, "__VX__") {
                return 64
            }

            return w
        } default {
            return w
        }
    }
}

/// THE lane vector or mask type of (`lane`, `lanes`, `is_mask`). `lane` of a
/// mask is the signed integer of its width.
pub fn lane_type(sc: *SemaContext, lane: BuiltinKind, lanes: u32, is_mask: bool) -> *Type? {
    var bits = (builtin_info(lane)->bits as u32) * lanes
    return sc->types->lane_vector(
        lane,
        lanes,
        is_mask,
        lane_align_bits(sc, bits),
    )
}

/// `t` (any cv) as a lane vector or mask, or null.
pub fn as_lane(t: *Type?) -> *LaneVectorType? {
    if t == &null {
        return &null
    }

    var *c? = canon_unqual(t->canonical)
    if c == &null {
        c = canon_unqual(t)
    }

    if c == &null || !isa<LaneVectorType>(c) {
        return &null
    }

    return cast<LaneVectorType>(c)
}

/// The mask of `v`'s lane width and count (`Mask(V)`); a mask is its own.
pub fn lane_mask_of(sc: *SemaContext, v: *LaneVectorType) -> *Type? {
    var bits = builtin_info(v->lane)->bits as u64
    var k    = BuiltinKind::I32
    if bits == 8 {
        k = BuiltinKind::I8
    } else if bits == 16 {
        k = BuiltinKind::I16
    } else if bits == 64 {
        k = BuiltinKind::I64
    }

    return lane_type(sc, k, v->lanes, true)
}

/// The type a lane of `v` reads as: the lane type, `bool` for a mask.
pub fn lane_elem_of(sc: *SemaContext, v: *LaneVectorType) -> *Type? {
    if v->is_mask {
        return sc->builtin(BuiltinKind::Bool)
    }

    return sc->builtin(v->lane)
}

/// What `x as T` is when either side is a lane vector or mask.
pub enum LaneCast derives u8 {
    NotLane,    ///< neither side is a lane type: the scalar rules apply.
    Identity,   ///< V as V
    Lanes,      ///< lane vector to lane vector of the same count, each lane by the scalar `as`.
    MaskToInt,  ///< true lanes all ones, false lanes 0.
    IntToMask,  ///< lane != 0
    MaskToMask, ///< truth kept, width changed.
    Refused,    ///< reported.
}

/// The operator families of lane vectors and masks, each with the
/// note the operator-kind error gives when an operand's kind does not have it.
priv fn _is_arith(k: TokenKind) -> bool {
    return k == TokenKind::OpPlus
        || k == TokenKind::OpMinus
        || k == TokenKind::OpStar
        || k == TokenKind::OpSlash
        || k == TokenKind::OpPercent
}

priv fn _is_bits(k: TokenKind) -> bool {
    return k == TokenKind::OpAmp
        || k == TokenKind::OpPipe
        || k == TokenKind::OpCaret
        || k == TokenKind::KwBitand
        || k == TokenKind::KwBitor
        || k == TokenKind::KwXor
}

priv fn _is_shift(k: TokenKind) -> bool {
    return k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
}

priv fn _is_eq(k: TokenKind) -> bool {
    return k == TokenKind::OpEqualEqual || k == TokenKind::OpExclaimEqual || k == TokenKind::KwNotEq
}

priv fn _is_order(k: TokenKind) -> bool {
    return k == TokenKind::OpLess
        || k == TokenKind::OpLessEqual
        || k == TokenKind::OpGreater
        || k == TokenKind::OpGreaterEqual
}

priv fn _is_logical(k: TokenKind) -> bool {
    return k == TokenKind::OpAmpAmp
        || k == TokenKind::OpPipePipe
        || k == TokenKind::KwAnd
        || k == TokenKind::KwOr
}

/// The operator-kind error's note for operator `k` on `v`, or "" when `v` has it.
pub fn lane_op_refusal(v: *LaneVectorType, k: TokenKind) -> string {
    if _is_logical(k) || k == TokenKind::OpExclaim || k == TokenKind::KwNot {
        return "'&&', '||' and '!' need a 'bool': reduce the mask with '__builtin_simd_any' or '__builtin_simd_all'"
    }

    if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
        return "'++' and '--' work on one lane ('v[i]++')"
    }

    if k == TokenKind::OpLessEqualGreater
        || k == TokenKind::OpEqualEqualEqual
        || k == TokenKind::OpCaretCaret
        || k == TokenKind::KwIn {
        return "'<=>', '===', '^^' and 'in' are not defined for lane vectors"
    }

    var tilde = k == TokenKind::OpTilde || k == TokenKind::KwCompl
    if v->is_mask {
        if _is_bits(k) || tilde || _is_eq(k) {
            return ""
        }

        return "a mask has '&', '|', '^', '~', '==' and '!=' only"
    }

    if v->is_float_lanes() {
        if k == TokenKind::OpPercent {
            return "float lanes have no '%'"
        }

        if _is_bits(k) || tilde || _is_shift(k) {
            return "float lanes have no bitwise operators; '__builtin_bitcast' gives the bits"
        }

        return ""
    }

    if k == TokenKind::OpSlash || k == TokenKind::OpPercent {
        return "integer lanes have no '/' or '%'"
    }

    return ""
}

/// A binary operator's verdict on lane operands. `claimed` false: neither
/// operand is a lane type. `scalar_count`: a shift by a scalar count of
/// this lane type, which the caller checks as the scalar shift's count.
pub class LaneBinary {
    pub var claimed:      bool   = false
    pub var result:       *Type? = null
    pub var scalar_count: *Type? = null
}

/// Typing and conversion rules of lane vectors and masks:
/// every check is here, and the typers only call in.
pub class LaneOps {
    priv var sc: *SemaContext
    priv var tu: *TypeUtil

    fn LaneOps(self, sc: *SemaContext, tu: *TypeUtil) {
        self.sc = sc
        self.tu = tu
    }

    priv fn _op(self, tok: Token) -> string {
        return self.sc->ctx->get_spelling(tok)
    }

    /// The operator-kind error for `k` on `v` at `tok`, when it applies. True: reported.
    priv fn _refuse_op(self, n: *Expr, tok: Token, v: *LaneVectorType) -> bool {
        var why = lane_op_refusal(v, tok.kind)
        if why.size() == 0 {
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC067E,
            tok.range.start,
            f"operator '{self._op(tok)}' is not defined for '{v->spelling()}'",
        )

        b.first(tok.range)
        b.note(tok.range.start, why)
        b.emit()
        n->poison()
        return true
    }

    /// Whether `as` converts `from` into `to` as a value, with no
    /// report: the mixed-lane-types fix-it is offered only then.
    pub fn cast_kind(self, from: *Type?, to: *Type?) -> LaneCast {
        var *a? = as_lane(from)
        var *b? = as_lane(to)
        if a == &null && b == &null {
            return LaneCast::NotLane
        }

        if a == &null || b == &null {
            return LaneCast::Refused
        }

        if a == b {
            return LaneCast::Identity
        }

        if a->lanes != b->lanes {
            return LaneCast::Refused
        }

        if a->is_mask && b->is_mask {
            return LaneCast::MaskToMask
        }

        if a->is_mask {
            return if (b->is_int_lanes()) => (LaneCast::MaskToInt) else => LaneCast::Refused
        }

        if b->is_mask {
            return if (a->is_int_lanes()) => (LaneCast::IntToMask) else => LaneCast::Refused
        }

        return LaneCast::Lanes
    }

    /// `x as T` with a lane type on either side: the kind, after reporting
    /// the conversion error for a refusal.
    pub fn check_cast(self, n: *Expr, from: *Type, to: *Type) -> LaneCast {
        var k = self.cast_kind(from, to)
        if k != LaneCast::Refused {
            return k
        }

        var *a? = as_lane(from)
        var *b? = as_lane(to)
        var fs  = self.tu->str(from)
        var ts  = self.tu->str(to)
        if a != &null && b != &null && a->lanes == b->lanes {
            var bd = self.sc->diag->report(
                DiagID::SC027E,
                n->range.start,
                f"cannot convert '{fs}' to '{ts}': a mask converts to integer lanes only",
            )

            bd.first(n->range)
            var *m = if (a->is_mask) => (a) else => b
            var ilane = lane_spelling_raw(
                'i' as u8,
                m->lane_bits() as u64,
                m->lanes as u64,
            )

            bd.note(
                n->range.start,
                f"pick lanes with '__builtin_simd_select', or convert through '{ilane}'",
            )

            bd.emit()
            n->poison()
            return LaneCast::Refused
        }

        var msg = f"cannot convert '{fs}' to '{ts}'"
        var why = ""
        if a != &null && b != &null {
            msg = f"cannot convert '{fs}' to '{ts}': {a->lanes} lanes and {b->lanes} lanes"
            why = "'__builtin_bitcast' reinterprets the bits of same-size types"
        } else if b != &null && self.tu->kind_of(from) != BuiltinKind::COUNT {
            why = f"write '__builtin_simd_splat<{ts}>(x)'"
        } else if a != &null && self.tu->kind_of(to) != BuiltinKind::COUNT {
            why = "read one lane with 'v[i]'"
        } else {
            var *v = unwrap!(if (a != &null) => (a) else => b)
            var elem = if (v->is_mask) => ("bool") else => builtin_info(v->lane)->spelling.copy()
            why = f"copy the bytes: '[{elem}; {v->lanes}]' holds the lanes in order"
        }

        var bd = self.sc->diag->report(DiagID::SC027E, n->range.start, msg)
        bd.first(n->range)
        bd.note(n->range.start, why)
        bd.emit()
        n->poison()
        return LaneCast::Refused
    }

    /// The mixed-lane-types error: two lane operands of different types, with the ` as V`
    /// fix-it on the right operand when the cast exists.
    priv fn _mismatch(self, n: *Expr, tok: Token, r: *Expr, lt: *Type, rt: *Type) {
        self._mismatch_at(n, self._op(tok), tok.range, n->range, r, lt, rt)
    }

    /// The mixed-lane-types error for the operator or form `name`, reported at `at` with its
    /// label on `label`; `r` is the operand of type `rt` that must be `lt`.
    priv fn _mismatch_at(self,
                         n:          *Expr,
                         const name: string,
                         at:         SourceRange,
                         label:      SourceRange,
                         r:          *Expr,
                         lt:         *Type,
                         rt:         *Type) {
        var ls = self.tu->str(lt)
        var rs = self.tu->str(rt)
        var b = self.sc->diag->report(
            DiagID::SC066E,
            at.start,
            f"operands of '{name}' are different lane vector types: '{ls}' and '{rs}'",
        )

        b.first(label)
        var ck = self.cast_kind(rt, lt)
        if ck == LaneCast::Lanes
            || ck == LaneCast::MaskToMask
            || ck == LaneCast::MaskToInt
            || ck == LaneCast::IntToMask {
            // `as` binds tighter than a binary or prefix operator, a compound operand needs parens.
            if isa<BinaryOperatorExpr>(r) || isa<UnaryOperatorExpr>(r) || isa<IfExpr>(r) {
                b.fix(
                    r->range,
                    f"({self.sc->ctx->get_spelling(r->range)}) as {ls}",
                    f"convert the right operand to '{ls}'",
                )
            } else {
                b.insert(
                    r->range.end,
                    f" as {ls}",
                    f"convert the right operand to '{ls}'",
                )
            }
        } else {
            b.note(
                at.start,
                "convert with 'as' (same lane count) or '__builtin_bitcast' (same size)",
            )
        }

        b.emit()
        n->poison()
    }

    /// The scalar-operand error: a scalar beside a lane vector.
    priv fn _scalar_operand(self, n: *Expr, tok: Token, v: *Type, s: *Expr, st: *Type?) {
        self._scalar_error(
            n,
            self._op(tok),
            tok.range.start,
            n->range,
            v,
            s,
            st,
        )
    }

    /// The scalar-operand error for the operator or form `name`, at `at` with its label on
    /// `label`: the vector type `v` beside the operand `s` of type `st`. The fix-it wraps a
    /// number or bool in a splat; any other operand (a pointer, a nullable, an array) has
    /// no lane value to broadcast, so it gets a note instead.
    priv fn _scalar_error(self,
                          n:          *Expr,
                          const name: string,
                          at:         SourceLocation,
                          label:      SourceRange,
                          v:          *Type,
                          s:          *Expr,
                          st:         *Type?) {
        var vs = self.tu->str(v)
        var b = self.sc->diag->report(
            DiagID::SC066E,
            at,
            f"'{name}' mixes '{vs}' and '{self.tu->str(st)}': a scalar is not broadcast",
        )

        b.first(label)
        if self.tu->is_integer(st) || self.tu->is_float(st) || self.tu->is_bool(st) {
            var text = self.sc->ctx->get_spelling(s->range)
            b.fix(
                s->range,
                f"__builtin_simd_splat<{vs}>({text})",
                "broadcast the scalar to every lane",
            )
        } else {
            b.note(
                at,
                f"only a number or a bool is broadcast; '{self.tu->str(st)}' is neither",
            )
        }

        b.emit()
        n->poison()
    }

    /// The shift-count error: the count of a shift of `a` is an integer or an integer lane
    /// vector of its own count and lane width; `rt` is what was written.
    priv fn _shift_count_error(self, n: *Expr, a: *LaneVectorType, r: *Expr, rt: *Type?) {
        self.sc->diag->report(
            DiagID::SC066E,
            r->range.start,
            f"the shift count of '{a->spelling()}' is an integer or an integer lane vector of {a->lanes} lanes of {a->lane_bits()} bits; found '{self.tu->str(rt)}'",
        ).first(r->range)->emit()
        n->poison()
    }

    /// `l op r`. Typed operands, values.
    pub fn binary(self,
                  n:   *Expr,
                  tok: Token,
                  l:   *Expr,
                  r:   *Expr,
                  lt:  *Type,
                  rt:  *Type) -> LaneBinary {
        var o   = LaneBinary{}
        var k   = tok.kind
        var *a? = as_lane(lt)
        var *b? = as_lane(rt)
        if (a == &null && b == &null) || k == TokenKind::OpQuestionQuestion {
            return o
        }

        // a record beside a lane vector is no scalar: its own `op` decides, or the
        // ordinary no-operator error; never the broadcast error
        if (a == &null && self.tu->record_decl(lt) != &null)
            || (b == &null && self.tu->record_decl(rt) != &null) {
            return o
        }

        o.claimed = true
        // The operator's own kind first: `v % 3` on float lanes is the `%`
        // a float has not, whatever the other operand is.
        var *v? = if (a != &null) => (a) else => b
        if self._refuse_op(n, tok, unwrap!(v)) {
            return o
        }

        if a == &null || b == &null {
            // `v << n`: the one operator that takes a scalar beside a vector.
            if _is_shift(k) && a != &null && b == &null && self.tu->is_integer(rt) {
                o.scalar_count = self.sc->builtin(a->lane)
                o.result       = lt
                return o
            }

            // `v << f` with a float or other scalar count is the count's error, not a broadcast.
            if _is_shift(k) && a != &null {
                self._shift_count_error(n, unwrap!(a), r, rt)
                return o
            }

            if a != &null {
                self._scalar_operand(n, tok, lt, r, rt)
            } else {
                self._scalar_operand(n, tok, rt, l, lt)
            }

            return o
        }

        if _is_shift(k) {
            if !b->is_int_lanes() || b->lanes != a->lanes || b->lane_bits() != a->lane_bits() {
                self._shift_count_error(n, unwrap!(a), r, rt)
                return o
            }

            o.result = lt
            return o
        }

        if a != b {
            self._mismatch(n, tok, r, lt, rt)
            return o
        }

        if _is_eq(k) || _is_order(k) {
            o.result = lane_mask_of(self.sc, unwrap!(a))
            return o
        }

        o.result = lt
        return o
    }

    /// `op x` on a lane type: `-`, `+`, `~`. `claimed` set when `ot`
    /// is a lane type.
    pub fn unary(self, n: *Expr, tok: Token, ot: *Type, claimed: *bool) -> *Type? {
        var *v? = as_lane(ot)
        if v == &null {
            return &null
        }

        *claimed = true
        var k = tok.kind
        if self._refuse_op(n, tok, unwrap!(v)) {
            return &null
        }

        var arith = k == TokenKind::OpMinus || k == TokenKind::OpPlus
        if (arith && v->is_mask) || (!arith && k != TokenKind::OpTilde && k != TokenKind::KwCompl) {
            var bd = self.sc->diag->report(
                DiagID::SC067E,
                tok.range.start,
                f"operator '{self._op(tok)}' is not defined for '{v->spelling()}'",
            )

            bd.first(tok.range)
            bd.note(
                tok.range.start,
                "a mask has '&', '|', '^', '~', '==' and '!=' only",
            )

            bd.emit()
            n->poison()
            return &null
        }

        return ot
    }

    /// The lane-address error: `use` needs the address of lane access `sub`, which a lane
    /// does not have; `method` is the one that would take it as the `self` it
    /// writes. True: reported.
    pub fn lane_address(self,
                        use:    *Expr,
                        sub:    *SubscriptExpr,
                        method: *FunctionDecl? = null) -> bool {
        var *v? = if (!is_null_addr(sub->base)) => (as_lane(sub->base->type_)) else => &null
        if v == &null {
            return false
        }

        var why          = f"a lane of '{v->spelling()}' has no address"
        var help         = "take '&v', or copy the lane into a variable"
        var name: string = ""
        if method != &null {
            name = self.tu->decl_name(method)
            why  = f"{why}, and '{name}' takes 'self' by reference"
            var writes = OperatorFacts::writes_operand(method)
            help = if (writes) => (f"copy the lane into a variable, use '{name}' on it, and store it back")
                   else => f"copy the lane into a variable, or declare '{name}' with 'const self'"
        }

        var b = self.sc->diag->report(DiagID::SC420E, use->range.start, why)
        b.first(use->range)
        b.note(use->range.start, help)
        if method != &null {
            b.note(method->range.start, f"'{name}' is declared here")
        }

        b.emit()
        use->poison()
        return true
    }

    /// The mask-condition error: a mask where a `bool` is read. True: `t` is a mask and it
    /// was reported.
    pub fn mask_condition(self, cond: *Expr, t: *Type?) -> bool {
        var *v? = as_lane(t)
        if v == &null || !v->is_mask {
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC084E,
            cond->range.start,
            f"a lane comparison gives '{v->spelling()}', not 'bool'",
        )

        b.first(cond->range)
        var text = self.sc->ctx->get_spelling(cond->range)
        b.fix(
            cond->range,
            f"__builtin_simd_all({text})",
            "true when every lane is",
        )

        b.note(
            cond->range.start,
            "'__builtin_simd_any' is true when some lane is",
        )

        b.emit()
        cond->poison()
        return true
    }

    /// The literal-count error: a list literal of `count` elements as `v`. True: reported.
    pub fn literal_count(self, lit: *Expr, v: *LaneVectorType, count: usize) -> bool {
        if count == (v->lanes as usize) {
            return false
        }

        self.sc->diag->report(
            DiagID::SC421E,
            lit->range.start,
            f"'{v->spelling()}' has {v->lanes} lanes; the literal has {count} elements",
        ).first(lit->range)->emit()
        lit->poison()
        return true
    }
}

/// Every `__builtin_simd_` form, in the order of
/// R020E's note. `Lane` and `Mask` are the two queries that name a type.
pub enum LaneFormKind derives u8 {
    Splat,
    Select,
    Any,
    All,
    Bitmask,
    Min,
    Max,
    Abs,
    Sqrt,
    Fma,
    ReduceAdd,
    ReduceMul,
    ReduceMin,
    ReduceMax,
    ReduceAnd,
    ReduceOr,
    ReduceXor,
    Shuffle,
    Lookup,
    IsVector,
    IsMask,
    LaneCount,
    Lane,
    Mask,
    Unknown,
}

/// `k`'s name after `__builtin_simd_`.
pub fn lane_form_word(k: LaneFormKind) -> string {
    match k {
        case LaneFormKind::Splat {
            return "splat"
        } case LaneFormKind::Select {
            return "select"
        } case LaneFormKind::Any {
            return "any"
        } case LaneFormKind::All {
            return "all"
        } case LaneFormKind::Bitmask {
            return "bitmask"
        } case LaneFormKind::Min {
            return "min"
        } case LaneFormKind::Max {
            return "max"
        } case LaneFormKind::Abs {
            return "abs"
        } case LaneFormKind::Sqrt {
            return "sqrt"
        } case LaneFormKind::Fma {
            return "fma"
        } case LaneFormKind::ReduceAdd {
            return "reduce_add"
        } case LaneFormKind::ReduceMul {
            return "reduce_mul"
        } case LaneFormKind::ReduceMin {
            return "reduce_min"
        } case LaneFormKind::ReduceMax {
            return "reduce_max"
        } case LaneFormKind::ReduceAnd {
            return "reduce_and"
        } case LaneFormKind::ReduceOr {
            return "reduce_or"
        } case LaneFormKind::ReduceXor {
            return "reduce_xor"
        } case LaneFormKind::Shuffle {
            return "shuffle"
        } case LaneFormKind::Lookup {
            return "lookup"
        } case LaneFormKind::IsVector {
            return "is_vector"
        } case LaneFormKind::IsMask {
            return "is_mask"
        } case LaneFormKind::LaneCount {
            return "lane_count"
        } case LaneFormKind::Lane {
            return "lane"
        } case LaneFormKind::Mask {
            return "mask"
        } default {
            return ""
        }
    }
}

/// The form `name` spells, Unknown for any other name.
pub fn lane_form_kind(const name: string) -> LaneFormKind {
    if !name.starts_with("__builtin_simd_") {
        return LaneFormKind::Unknown
    }

    var w = name[15..].copy()
    for var i: u8 = 0; i < (LaneFormKind::Unknown as u8); ++i {
        var k = (i as LaneFormKind)
        if lane_form_word(k) == w {
            return k
        }
    }

    return LaneFormKind::Unknown
}

/// The form a call's callee names when it is an unbound `__builtin_simd_`
/// name; Unknown otherwise.
pub fn lane_query_kind(c: *CallExpr) -> LaneFormKind {
    var *id? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(c->callee))
    if id == &null || id->resolved_decl != &null {
        return LaneFormKind::Unknown
    }

    return lane_form_kind(id->ctx->get_spelling(id->name))
}

pub fn lane_form_is_reduce(k: LaneFormKind) -> bool {
    return (k as u8) >= (LaneFormKind::ReduceAdd as u8)
        && (k as u8) <= (LaneFormKind::ReduceXor as u8)
}

/// The three queries that are values.
pub fn lane_form_is_query(k: LaneFormKind) -> bool {
    return k == LaneFormKind::IsVector || k == LaneFormKind::IsMask || k == LaneFormKind::LaneCount
}

/// The forms whose operands are V and whose result is V or its lane.
priv fn _form_is_elementwise(k: LaneFormKind) -> bool {
    return (k as u8) >= (LaneFormKind::Min as u8) && (k as u8) <= (LaneFormKind::ReduceXor as u8)
}

priv fn _form_arity(k: LaneFormKind) -> usize {
    if k == LaneFormKind::Select || k == LaneFormKind::Fma || k == LaneFormKind::Shuffle {
        return 3
    }

    if k == LaneFormKind::Min || k == LaneFormKind::Max || k == LaneFormKind::Lookup {
        return 2
    }

    if lane_form_is_query(k) || k == LaneFormKind::Lane || k == LaneFormKind::Mask {
        return 0
    }

    return 1
}

/// How the form is written in full, after its name.
priv fn _form_syntax(k: LaneFormKind) -> string {
    if k == LaneFormKind::Splat {
        return "<V>(x)"
    }

    if k == LaneFormKind::Select {
        return "<V>(m, a, b)"
    }

    if k == LaneFormKind::Any || k == LaneFormKind::All || k == LaneFormKind::Bitmask {
        return "<M>(m)"
    }

    if k == LaneFormKind::Fma {
        return "<V>(a, b, c)"
    }

    if k == LaneFormKind::Min || k == LaneFormKind::Max {
        return "<V>(a, b)"
    }

    if k == LaneFormKind::Shuffle {
        return "<R>(a, b, [i, ...])"
    }

    if k == LaneFormKind::Lookup {
        return "<V>(t, idx)"
    }

    if lane_form_is_query(k) {
        return "<T>()"
    }

    return "<V>(v)"
}

/// The forms whose type argument no argument can supply: it is written.
priv fn _form_needs_written(k: LaneFormKind) -> bool {
    return k == LaneFormKind::Splat || k == LaneFormKind::Shuffle || lane_form_is_query(k)
}

/// The lane-kind error's clause for form `k` on the lane vector `v` ("it takes float
/// lanes"), "" when `k` takes `v`'s lanes. A mask is the caller's case.
priv fn _form_lanes_clause(k: LaneFormKind, v: *LaneVectorType) -> string {
    if k == LaneFormKind::Abs && !v->is_float_lanes() && !v->is_signed_lanes() {
        return "it takes signed integer or float lanes"
    }

    if (k == LaneFormKind::Sqrt || k == LaneFormKind::Fma) && !v->is_float_lanes() {
        return "it takes float lanes"
    }

    if (k == LaneFormKind::ReduceAnd || k == LaneFormKind::ReduceOr || k == LaneFormKind::ReduceXor)
        && !v->is_int_lanes() {
        return "it takes integer lanes"
    }

    return ""
}

/// Whether form `k` refuses a mask operand.
priv fn _form_refuses_mask(k: LaneFormKind) -> bool {
    return _form_is_elementwise(k) || k == LaneFormKind::Lookup
}

/// What one element of a shuffle's index list reads, the worst of
/// its parts: a constant the compiler folds, a generic value parameter
/// (decided at each instance), an `eval fn` call or an `eval` constant
/// computed by one, or a run-time value.
pub enum LaneIndexSource derives u8 {
    Constant,
    ValueParam,
    EvalCall,
    RunTime,
}

priv fn _worse(a: LaneIndexSource, b: LaneIndexSource) -> LaneIndexSource {
    return if ((a as u8) >= (b as u8)) => (a) else => b
}

/// The source of the shuffle index `e`; `depth` bounds the walk through
/// `eval` initializers.
pub fn lane_index_source(e0: *Expr?, depth: u32) -> LaneIndexSource {
    var *e? = strip_parens(e0)
    if e == &null || depth > 8 {
        return LaneIndexSource::RunTime
    }

    if isa<IntegerLiteralExpr>(e) {
        return LaneIndexSource::Constant
    }

    if isa<CallExpr>(e) {
        return LaneIndexSource::EvalCall
    }

    if isa<UnaryOperatorExpr>(e) {
        return lane_index_source(cast<UnaryOperatorExpr>(e)->operand, depth)
    }

    if isa<BinaryOperatorExpr>(e) {
        var *b = cast<BinaryOperatorExpr>(e)
        return _worse(
            lane_index_source(b->lhs, depth),
            lane_index_source(b->rhs, depth),
        )
    }

    if isa<TypeCastExpr>(e) {
        return lane_index_source(cast<TypeCastExpr>(e)->operand, depth)
    }

    var *d? = callee_expr_decl(unwrap!(e))
    if d == &null {
        return LaneIndexSource::RunTime
    }

    var *g? = dyn_cast<GenericParamDecl>(d)
    if g != &null {
        return if (g->is_const_param) => (LaneIndexSource::ValueParam)
               else => LaneIndexSource::RunTime
    }

    var *vd? = dyn_cast<VariableDecl>(d)
    if vd != &null && (vd->is_eval() || vd->is_const()) && vd->init != &null {
        return lane_index_source(vd->init, depth + 1)
    }

    var *fd? = dyn_cast<FieldDecl>(d)
    if fd != &null && fd->is_eval() && fd->init != &null {
        return lane_index_source(fd->init, depth + 1)
    }

    if isa<EnumVariantDecl>(d) {
        return LaneIndexSource::Constant
    }

    return LaneIndexSource::RunTime
}

/// The shuffle index `e` as a canonical value node over generic value
/// parameters (Compiler/Spec/Eval.md#value-nodes): what each instance
/// substitutes to a number, so its range is checked there. Null
/// for an index of another shape, which the backend checks instead.
pub fn lane_index_node(sc: *SemaContext, e0: *Expr?, depth: u32) -> *Type? {
    var *e? = strip_parens(e0)
    if e == &null || depth > 8 {
        return &null
    }

    var ce = ConstEval(sc)
    var c  = ce.eval_int(e)
    if c.ok && !c.overflow {
        return sc->types->value_arg(c.neg, c.mag)
    }

    if isa<UnaryOperatorExpr>(e) {
        var *u  = cast<UnaryOperatorExpr>(e)
        var *x? = lane_index_node(sc, u->operand, depth + 1)
        if x == &null
            || (u->op_token.kind != TokenKind::OpMinus && u->op_token.kind != TokenKind::OpPlus) {
            return &null
        }

        var ops: [*Type]
        ops.push(unwrap!(x))
        return ce.value_node(
            ValueOp::Unary,
            u->op_token.kind,
            &null,
            unsafe &ops,
            &null,
        )
    }

    if isa<BinaryOperatorExpr>(e) {
        var *b  = cast<BinaryOperatorExpr>(e)
        var *l? = lane_index_node(sc, b->lhs, depth + 1)
        var *r? = lane_index_node(sc, b->rhs, depth + 1)
        if l == &null || r == &null || b->resolved_op != &null {
            return &null
        }

        var ops: [*Type]
        ops.push(unwrap!(l))
        ops.push(unwrap!(r))
        return ce.value_node(
            ValueOp::Binary,
            b->op_token.kind,
            &null,
            unsafe &ops,
            &null,
        )
    }

    var *g? = dyn_cast_if_present<GenericParamDecl>(callee_expr_decl(unwrap!(e)))
    if g != &null && g->is_const_param && g->owner != &null {
        return sc->types->generic_param(g->owner, g->index, false)
    }

    return &null
}

/// One `__builtin_simd_<form><V>(args)` call as CallTyping types it.
/// `v` is the written type argument, or the one an argument fixed.
/// `dependent`: the type argument is or contains a type parameter, so the
/// lane-kind rules wait for the instance.
pub class LaneForm {
    pub var kind:      LaneFormKind = LaneFormKind::Unknown
    pub var name:      string
    pub var v:         *Type?       = null
    pub var ok:        bool         = false
    pub var dependent: bool         = false
}

/// SC425E at `at`: the form or lane query `name` written without the type
/// argument it needs, `syntax` being how it is written (`<T>`).
pub fn report_form_written(sc:           *SemaContext,
                           at:           SourceRange,
                           const name:   string,
                           const syntax: string) {
    sc->diag->report(
        DiagID::SC425E,
        at.start,
        f"'{name}' is written '{name}{syntax}'",
    ).first(at)->emit()
}

/// What form `k` (spelled `name`) says of the concrete type argument `t`:
/// the type-argument error's message and note when `t` is not a type the form takes,
/// the lane-kind error's when it is a lane type of a kind the form does not take;
/// both empty when `k` takes `t`. One rule for a written type argument, an
/// argument's type and an instance's argument (ExtentInstanceCheck).
pub class LaneFormFault {
    pub var msg:  string
    pub var note: string
    /// The rule's code: SC066E for mixed lane types and a scalar beside a vector, SC425E for a
    /// value written where the type goes, SC422E otherwise.
    pub var code: DiagCode = DiagCode(DiagID::SC422E)
}

/// The type-argument error for `t`, which is not a lane type (a mask for
/// `mask_form`) where `name` needs one.
pub fn lane_type_needed(tu:         *TypeUtil,
                        const name: string,
                        mask_form:  bool,
                        t:          *Type?) -> LaneFormFault {
    var out = LaneFormFault{}
    var ts  = tu->str(t)
    if mask_form {
        out.msg = f"'{name}' needs a mask type; '{ts}' is not one"
    } else {
        out.msg  = f"'{name}' needs a lane vector or mask type; '{ts}' is neither"
        out.note = "guard the generic with 'requires __builtin_simd_is_vector<V>()'"
    }

    return out
}

/// `fault` at `at`: its code, message and note.
pub fn report_lane_fault(sc: *SemaContext, at: SourceRange, const fault: LaneFormFault) {
    var b = sc->diag->report(fault.code.copy(), at.start, fault.msg.copy())
    b.first(at)
    if fault.note.size() > 0 {
        b.note(at.start, fault.note.copy())
    }

    b.emit()
}

pub fn lane_form_fault(tu:         *TypeUtil,
                       k:          LaneFormKind,
                       const name: string,
                       t:          *Type?) -> LaneFormFault {
    var out = LaneFormFault{}
    if k == LaneFormKind::IsVector || k == LaneFormKind::IsMask {
        return out
    }

    // A value written where the type goes (`splat<4>(x)`): the spelling rule, not the lane-kind one.
    var *te? = dyn_cast_if_present<TypeExpr>(t)
    if te != &null && te->is_value {
        out.msg  = f"'{name}' takes a type argument; '{tu->str(t)}' is a value"
        out.note = f"'{name}' is written '{name}{_form_syntax(k)}'"
        out.code = DiagCode(DiagID::SC425E)
        return out
    }

    var *v?       = as_lane(t)
    var mask_form = k == LaneFormKind::Any || k == LaneFormKind::All || k == LaneFormKind::Bitmask
    if v == &null || (mask_form && !v->is_mask) {
        return lane_type_needed(tu, name, mask_form, t)
    }

    if v->is_mask {
        if _form_refuses_mask(k) {
            out.msg = f"'{name}' is not defined for a mask"
            out.note = if (lane_form_is_reduce(
                           k,
                       )) => ("reduce a mask with '__builtin_simd_any' or '__builtin_simd_all'")
                       else => "convert the mask with 'as' first"
        }

        return out
    }

    var why = _form_lanes_clause(k, unwrap!(v))
    if why.size() > 0 {
        out.msg = f"'{name}' is not defined for '{v->spelling()}': {why}"
    }

    return out
}

/// Whether `t` is or contains a type parameter.
pub fn lane_dependent(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = if (t->canonical != &null) => (t->canonical) else => t
    return unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent()
}

extend LaneOps {
    /// The form `n` calls through `name` (its callee, `__builtin_simd_*` or
    /// a lane type's name), checked before its arguments are typed: the
    /// name (R020E), a type query used as a value, a lane type
    /// called as a constructor, the argument count and the type
    /// argument. `ok` false: reported, `n` poisoned.
    pub fn form_of(self,
                   n:          *Expr,
                   callee:     *Expr,
                   const name: string,
                   targs:      *[*Type],
                   argc:       usize) -> LaneForm {
        var f = LaneForm{}
        f.name = name.copy()
        if lane_shape_of(name).reserved {
            var b = self.sc->diag->report(
                DiagID::SC423E,
                n->range.start,
                f"'{name}' has no constructor",
            )

            b.first(n->range)
            b.note(
                n->range.start,
                f"write a list literal, or '__builtin_simd_splat<{name}>(x)'",
            )

            b.emit()
            n->poison()
            return f
        }

        f.kind = lane_form_kind(name)
        if f.kind == LaneFormKind::Unknown {
            var b = self.sc->diag->report(
                DiagID::R020E,
                callee->range.start,
                f"unknown intrinsic '{name}'",
            )

            b.first(callee->range)
            b.note(
                callee->range.start,
                "the forms are splat, select, any, all, bitmask, min, max, abs, sqrt, fma, reduce_add, reduce_mul, reduce_min, reduce_max, reduce_and, reduce_or, reduce_xor, shuffle, lookup, is_vector, is_mask, lane_count, lane and mask",
            )

            b.emit()
            n->poison()
            return f
        }

        if f.kind == LaneFormKind::Lane || f.kind == LaneFormKind::Mask {
            self.report_lane_name_as_value(callee, name)
            n->poison()
            return f
        }

        var want = _form_arity(f.kind)
        if argc != want {
            var takes = if (want == 0) => ("takes no arguments")
                        else => (f"takes {want} " + (if (want == 1) => ("argument")
                                                     else => "arguments"))
            self.sc->diag->report(
                DiagID::SC424E,
                n->range.start,
                f"'{name}' {takes}; found {argc}",
            ).first(n->range)->emit()
            n->poison()
            return f
        }

        if targs->size() > 1 {
            self.sc->diag->report(
                DiagID::SC424E,
                n->range.start,
                f"'{name}' takes one type argument; found {targs->size()}",
            ).first(callee->range)->emit()
            n->poison()
            return f
        }

        if targs->size() == 0 {
            if _form_needs_written(f.kind) {
                self._report_written(n, f.kind, name)
                return f
            }

            f.ok = true
            return f
        }

        var *t? = (*targs)[0]
        f.v = t
        if lane_dependent(t) {
            f.dependent = true
            f.ok        = true
            return f
        }

        var fault = lane_form_fault(self.tu, f.kind, name, t)
        if fault.msg.size() > 0 {
            report_lane_fault(self.sc, callee->range, fault)
            n->poison()
            return f
        }

        f.ok = true
        return f
    }

    /// The form-spelling error for a form written without the type argument it needs.
    priv fn _report_written(self, n: *Expr, k: LaneFormKind, const name: string) {
        report_form_written(self.sc, n->range, name, _form_syntax(k))
        n->poison()
    }

    /// SC426E where the reserved lane name `name` is read as a value:
    /// a lane type, a type query (`__builtin_simd_lane` / `__builtin_simd_mask`)
    /// or a form that is only called.
    pub fn report_lane_name_as_value(self, at: *Expr, const name: string) {
        var k = lane_form_kind(name)
        var what = if (lane_shape_of(name).reserved) => (f"'{name}' is a type, not a value")
                   else => (if (k == LaneFormKind::Lane
                                || k == LaneFormKind::Mask) => (f"'{name}' names a type and cannot be used as a value")
                            else => f"'{name}' is a builtin form and is only called")
        self.sc->diag->report(DiagID::SC426E, at->range.start, what).first(
            at->range,
        )->emit()
    }

    /// The lane-kind error at `at` when form `f` does not take `v`'s lane kind. True:
    /// reported, `n` poisoned.
    priv fn _refuse_lanes(self,
                          n:  *Expr,
                          at: SourceRange,
                          f:  *LaneForm,
                          v:  *LaneVectorType) -> bool {
        var fault = lane_form_fault(self.tu, f->kind, f->name, v)
        if fault.msg.size() == 0 {
            return false
        }

        report_lane_fault(self.sc, at, fault)
        n->poison()
        return true
    }

    /// The type argument `i` of `f` is typed against: what the written type
    /// argument makes it, or null when an argument has to fix it.
    pub fn form_expected(self, f: *LaneForm, i: usize) -> *Type? {
        var *v? = as_lane(f->v)
        if v == &null {
            return &null
        }

        if f->kind == LaneFormKind::Splat {
            return lane_elem_of(self.sc, unwrap!(v))
        }

        if f->kind == LaneFormKind::Select && i == 0 {
            return lane_mask_of(self.sc, unwrap!(v))
        }

        if f->kind == LaneFormKind::Shuffle || (f->kind == LaneFormKind::Lookup && i == 1) {
            return &null
        }

        return f->v
    }

    /// The mixed-type or scalar-operand error for argument `a` of type `at` that must be exactly `want`.
    priv fn _form_operand(self,
                          n:          *Expr,
                          const name: string,
                          a:          *Expr,
                          at:         *Type?,
                          want:       *Type) -> bool {
        if at == &null {
            return false
        }

        if as_lane(at) == as_lane(want) {
            return true
        }

        if as_lane(at) == &null {
            self._scalar_error(n, name, a->range.start, a->range, want, a, at)
        } else {
            self._mismatch_at(n, name, a->range, a->range, a, want, unwrap!(at))
        }

        return false
    }

    /// The result of `f` over its typed arguments, after the operand rules
    /// (the mixed-type, scalar, select mask, lane-kind, shuffle and lookup operand errors; the type argument taken from the
    /// first argument that has it). Null: reported, `n` poisoned.
    pub fn form_result(self, n: *Expr, f: *LaneForm, args: [*Expr], types: [*Type?]) -> *Type? {
        if f->kind == LaneFormKind::Splat {
            return f->v
        }

        if f->kind == LaneFormKind::IsVector || f->kind == LaneFormKind::IsMask {
            return self.sc->builtin(BuiltinKind::Bool)
        }

        if f->kind == LaneFormKind::LaneCount {
            return self.sc->builtin(BuiltinKind::USize)
        }

        if f->kind == LaneFormKind::Shuffle {
            return self._shuffle_result(n, f, args, types)
        }

        if f->kind == LaneFormKind::Lookup {
            return self._lookup_result(n, f, args, types)
        }

        if _form_is_elementwise(f->kind) {
            var *v? = f->v
            for var i: usize = 0; v == &null && i < types.size(); ++i {
                if as_lane(types[i]) != &null {
                    v = types[i]
                }
            }

            if v == &null {
                self._report_written(n, f->kind, f->name)
                return &null
            }

            for var i: usize = 0; i < args.size(); ++i {
                if !self._form_operand(n, f->name, args[i], types[i], unwrap!(v)) {
                    return &null
                }
            }

            var *vl = unwrap!(as_lane(v))
            if f->v == &null && self._refuse_lanes(n, args[0]->range, f, vl) {
                return &null
            }

            if lane_form_is_reduce(f->kind) {
                return lane_elem_of(self.sc, vl)
            }

            return v
        }

        if f->kind == LaneFormKind::Select {
            // V is the arms' type: written, else the first arm's.
            var *v? = f->v
            if v == &null {
                v = if (as_lane(types[1]) != &null) => (types[1]) else => types[2]
            }

            var *vl? = as_lane(v)
            if vl == &null {
                var b = self.sc->diag->report(
                    DiagID::SC427E,
                    n->range.start,
                    f"'{f->name}' takes a mask and two lane vectors or masks; found '{self.tu->str(types[1])}'",
                )

                b.first(args[1]->range)
                b.emit()
                n->poison()
                return &null
            }

            var *mask? = lane_mask_of(self.sc, unwrap!(vl))
            if as_lane(types[0]) != as_lane(mask) && types[0] != &null {
                var b = self.sc->diag->report(
                    DiagID::SC427E,
                    args[0]->range.start,
                    f"'{self.tu->str(types[0])}' is not the mask of '{self.tu->str(v)}'",
                )

                b.first(args[0]->range)
                b.note(
                    args[0]->range.start,
                    f"the mask of '{self.tu->str(v)}' is '{self.tu->str(mask)}'",
                )

                b.emit()
                n->poison()
                return &null
            }

            if !self._form_operand(n, f->name, args[1], types[1], unwrap!(v))
                || !self._form_operand(n, f->name, args[2], types[2], unwrap!(v)) {
                return &null
            }

            return v
        }

        // any, all, bitmask: one mask.
        var *m?   = if (f->v != &null) => (f->v) else => types[0]
        var fault = lane_form_fault(self.tu, f->kind, f->name, m)
        if fault.msg.size() > 0 {
            self.sc->diag->report(
                fault.code.copy(),
                args[0]->range.start,
                fault.msg.copy(),
            ).first(args[0]->range)->emit()
            n->poison()
            return &null
        }

        if !self._form_operand(n, f->name, args[0], types[0], unwrap!(m)) {
            return &null
        }

        if f->kind == LaneFormKind::Bitmask {
            return self.sc->builtin(BuiltinKind::U64)
        }

        return self.sc->builtin(BuiltinKind::Bool)
    }

    /// What form_result says of the dependent form `n` at an instance, whose
    /// type argument (null when none is written) and argument types are
    /// `f->v` and `types` there: the first error's message and note,
    /// both empty when it passes. Run into a sink of its own and `n` left
    /// unpoisoned: the generic's body is every instance's.
    pub fn instance_fault(self, n: *CallExpr, f: *LaneForm, types: [*Type?]) -> LaneFormFault {
        var args: [*Expr]
        for var i: usize = 0; i < n->args.size(); ++i {
            args.push(n->args[i])
        }

        var was   = n->poisoned
        var *sink = @create BufferedDiagSink()
        var *real = self.sc->diag
        self.sc->diag = sink
        self.form_result(n, f, args, types)
        self.sc->diag = real
        n->poisoned   = was

        var out     = LaneFormFault{}
        var *first? = sink->at(0)
        if first != &null {
            out.msg  = unwrap!(first)->message.copy()
            out.code = unwrap!(first)->code.copy()
            if unwrap!(first)->children.size() > 0 {
                out.note = unwrap!(first)->children[0]->message.copy()
            } else if unwrap!(first)->fixits.size() > 0 {
                // An instance has no source to edit: the fix-it's advice is its note.
                out.note = unwrap!(first)->fixits[0].message.copy()
            }
        }

        sink->discard()
        @destroy sink
        return out
    }

    /// Whether `f`'s lane rules wait for the instance: its type argument,
    /// or with none written the argument that would fix it, is dependent.
    pub fn form_waits(self, f: *LaneForm, const types: [*Type?]) -> bool {
        if f->dependent {
            return true
        }

        if f->v != &null {
            return false
        }

        for var i: usize = 0; i < types.size(); ++i {
            if as_lane(types[i]) != &null {
                return false
            }

            if lane_dependent(types[i]) {
                return true
            }
        }

        return false
    }

    /// A form whose lane rules wait for the instance, typed by its result
    /// column alone. Null: no argument gives the form a type.
    pub fn form_dependent_result(self, f: *LaneForm, const types: [*Type?]) -> *Type? {
        if f->kind == LaneFormKind::IsVector
            || f->kind == LaneFormKind::IsMask
            || f->kind == LaneFormKind::Any
            || f->kind == LaneFormKind::All {
            return self.sc->builtin(BuiltinKind::Bool)
        }

        if f->kind == LaneFormKind::LaneCount {
            return self.sc->builtin(BuiltinKind::USize)
        }

        if f->kind == LaneFormKind::Bitmask {
            return self.sc->builtin(BuiltinKind::U64)
        }

        if f->kind == LaneFormKind::Shuffle {
            return f->v
        }

        var *v?   = f->v
        var first = if (f->kind == LaneFormKind::Select) => (1 as usize) else => 0
        for var i: usize = first; v == &null && i < types.size(); ++i {
            if lane_dependent(types[i]) || as_lane(types[i]) != &null {
                v = types[i]
            }
        }

        // A reduction gives the lane type: `__builtin_simd_lane<V>`.
        if v != &null && lane_form_is_reduce(f->kind) {
            var *c? = if (unwrap!(v)->canonical != &null) => (unwrap!(v)->canonical) else => v
            return self.sc->types->lane_query(self.tu->as_value(c), false)
        }

        return v
    }

    /// `__builtin_simd_lookup<V>(t, idx)`: `t` is V, not a mask
    /// and `idx` is an integer lane vector of V's W and N.
    priv fn _lookup_result(self, n: *Expr, f: *LaneForm, args: [*Expr], types: [*Type?]) -> *Type? {
        var *v?  = if (f->v != &null) => (f->v) else => types[0]
        var *vl? = as_lane(v)
        if vl == &null {
            self._report_written(n, f->kind, f->name)
            return &null
        }

        if !self._form_operand(n, f->name, args[0], types[0], unwrap!(v)) {
            return &null
        }

        if f->v == &null && self._refuse_lanes(n, args[0]->range, f, unwrap!(vl)) {
            return &null
        }

        var *il? = as_lane(types[1])
        if il == &null
            || !il->is_int_lanes()
            || il->lane_bits() != vl->lane_bits()
            || il->lanes != vl->lanes {
            self.sc->diag->report(
                DiagID::SC427E,
                args[1]->range.start,
                f"the index of '{f->name}' on '{vl->spelling()}' is an integer lane vector of {vl->lanes} lanes of {vl->lane_bits()} bits; found '{self.tu->str(types[1])}'",
            ).first(args[1]->range)->emit()
            n->poison()
            return &null
        }

        return v
    }

    /// `__builtin_simd_shuffle<R>(a, b, [i...])`: `a` and `b` one
    /// type V; R of V's lane type, a mask of V's W for masks
    /// and a list literal of R's K lanes of constants
    /// the compiler computes in `0 .. 2N - 1`.
    priv fn _shuffle_result(self,
                            n:     *Expr,
                            f:     *LaneForm,
                            args:  [*Expr],
                            types: [*Type?]) -> *Type? {
        var *r  = unwrap!(f->v)
        var *v? = if (as_lane(types[0]) != &null) => (types[0]) else => types[1]
        if as_lane(v) == &null {
            if v != &null && lane_dependent(v) {
                return r
            }

            self.sc->diag->report(
                DiagID::SC427E,
                args[0]->range.start,
                f"'{f->name}' takes two lane vectors or masks; found '{self.tu->str(types[0])}'",
            ).first(args[0]->range)->emit()
            n->poison()
            return &null
        }

        if !self._form_operand(n, f->name, args[0], types[0], unwrap!(v))
            || !self._form_operand(n, f->name, args[1], types[1], unwrap!(v)) {
            return &null
        }

        var *vl  = unwrap!(as_lane(v))
        var *rl? = as_lane(r)
        if rl != &null && !f->dependent {
            var at = n->range
            if vl->is_mask && (!rl->is_mask || rl->lane_bits() != vl->lane_bits()) {
                var want = lane_spelling_raw(
                    'm' as u8,
                    vl->lane_bits() as u64,
                    rl->lanes as u64,
                )

                var msg = if (lane_shape_of(
                              want,
                          ).ok) => (f"a shuffle of masks gives a mask: write '{want}'")
                          else => (f"a shuffle of masks gives a mask of {vl->lane_bits()}-bit lanes; '{rl->spelling()}' is not one")
                self.sc->diag->report(DiagID::SC427E, at.start, msg).first(at)->emit()
                n->poison()
                return &null
            }

            if !vl->is_mask && (rl->is_mask || rl->lane != vl->lane) {
                var have = self.tu->str(lane_elem_of(self.sc, unwrap!(rl)))
                var lane = self.tu->str(lane_elem_of(self.sc, vl))
                self.sc->diag->report(
                    DiagID::SC427E,
                    at.start,
                    f"the result of '{f->name}' has the operands' lane type '{lane}'; '{rl->spelling()}' has '{have}'",
                ).first(at)->emit()
                n->poison()
                return &null
            }
        }

        var *lit? = dyn_cast_if_present<ListLiteralExpr>(strip_parens(args[2]))
        if lit == &null {
            self.sc->diag->report(
                DiagID::SC428E,
                args[2]->range.start,
                f"the indices of '{f->name}' are written as a list literal",
            ).first(args[2]->range)->emit()
            n->poison()
            return &null
        }

        if rl != &null && lit->elements.size() != (rl->lanes as usize) {
            self.sc->diag->report(
                DiagID::SC421E,
                args[2]->range.start,
                f"'{rl->spelling()}' has {rl->lanes} lanes; the index list has {lit->elements.size()} elements",
            ).first(args[2]->range)->emit()
            n->poison()
            return &null
        }

        var bad = false
        for var i: usize = 0; i < lit->elements.size(); ++i {
            if !self.shuffle_index(lit->elements[i], (vl->lanes as u64) * 2) {
                bad = true
            }
        }

        if bad {
            n->poison()
            return &null
        }

        return r
    }

    /// The not-constant and out-of-range errors for the shuffle index `e` against `2N` (`limit`).
    /// A generic value parameter's index is the instance's to check. True:
    /// accepted.
    pub fn shuffle_index(self, e: *Expr, limit: u64) -> bool {
        var ce = ConstEval(self.sc)
        var c  = ce.eval_int(e)
        if c.ok && !c.overflow {
            if !c.neg && c.mag < limit {
                return true
            }

            self.sc->diag->report(
                DiagID::SC429E,
                e->range.start,
                f"shuffle index {ce.str(c)} is out of range: the operands have {limit / 2} lanes each, so an index is 0 to {limit - 1}",
            ).first(e->range)->emit()
            return false
        }

        var src = lane_index_source(e, 0)
        if src == LaneIndexSource::ValueParam {
            return true
        }

        if src == LaneIndexSource::EvalCall {
            self.sc->diag->report(
                DiagID::SC430E,
                e->range.start,
                "a shuffle index is an integer constant the compiler computes itself; this one calls an 'eval fn'",
            ).first(e->range)->emit()
            return false
        }

        var text = self.sc->ctx->get_spelling(e->range)
        if isa_and_present<FloatingLiteralExpr>(strip_parens(e)) || self.tu->is_float(e->type_) {
            self.sc->diag->report(
                DiagID::SC430E,
                e->range.start,
                f"a shuffle index is an integer constant; '{text}' is a float",
            ).first(e->range)->emit()
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC430E,
            e->range.start,
            f"a shuffle index is an integer constant; '{text}' is a run-time value",
        )

        b.first(e->range)
        b.note(e->range.start, "'__builtin_simd_lookup' takes run-time indices")
        b.emit()
        return false
    }
}

/// Every lane vector or mask `t` holds by value at any depth, each once,
/// into `out`: itself, a `V?`, an array element, a field of a record, a
/// tuple or an ADT variant, a base class, read through the instance's
/// arguments (`Box<__builtin_f32x8>` of `struct <T> Box { var v: T? }`).
/// All of them, not the first: one record can hold a 128- and a 256-bit
/// vector, and only the wider one's form depends on a feature. Nothing
/// behind a pointer.
///
/// With `mentions` (the records walked so far), every lane type `t`
/// mentions anywhere instead: also behind a pointer, in a function value's
/// signature and as a generic argument, each record once.
pub fn held_lanes(sc:       *SemaContext,
                  t:        *Type?,
                  out:      *[*LaneVectorType],
                  depth:    u32,
                  mentions: *[*Type]? = null) {
    if t == &null || depth > 16 {
        return
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if c == &null || c->is_dependent() {
        return
    }

    if mentions != &null {
        if isa<PointerType>(c) {
            held_lanes(
                sc,
                cast<PointerType>(c)->pointee,
                out,
                depth + 1,
                mentions,
            )

            return
        }

        if isa<FunctionPointerType>(c) {
            var *ft = cast<FunctionPointerType>(c)
            held_lanes(sc, ft->return_type, out, depth + 1, mentions)
            for var i: usize = 0; i < ft->params.size(); ++i {
                held_lanes(sc, ft->params[i], out, depth + 1, mentions)
            }

            return
        }

        if isa<RecordType>(c) {
            for var i: usize = 0; i < unwrap!(mentions)->size(); ++i {
                if (*unwrap!(mentions))[i] == c {
                    return
                }
            }

            unwrap!(mentions)->push(unwrap!(c))
            var *rt = cast<RecordType>(c)
            for var i: usize = 0; i < rt->args.size(); ++i {
                held_lanes(sc, rt->args[i], out, depth + 1, mentions)
            }
        }
    }

    if isa<LaneVectorType>(c) {
        var *lv = cast<LaneVectorType>(c)
        for var i: usize = 0; i < out->size(); ++i {
            if (*out)[i] == lv {
                return
            }
        }

        out->push(lv)
        return
    }

    var parts: [*Type]
    held_parts(sc, c, &parts)
    for *p in parts {
        held_lanes(sc, *p, out, depth + 1, mentions)
    }
}

/// The types `t` holds by value one step in, in stored order: a `T?`'s
/// value, an array's element, a record's fields and bases and an enum's
/// payloads, an instance's at its arguments. A pointer holds nothing.
pub fn held_parts(sc: *SemaContext, t: *Type?, out: *[*Type]) {
    if t == &null {
        return
    }

    var *c? = canon_unqual(
        if (t->canonical != &null) => (t->canonical) else => t,
    )

    if isa_and_present<NullableType>(c) {
        _push_part(cast<NullableType>(unwrap!(c))->inner, out)
        return
    }

    if isa_and_present<FixedArrayType>(c) {
        _push_part(cast<FixedArrayType>(unwrap!(c))->element, out)
        return
    }

    if !isa_and_present<RecordType>(c) {
        return
    }

    // An instance's fields are its pattern's, typed over the pattern's
    // parameters: member_through reads each through `c`'s arguments.
    var *rec   = unwrap!(c)
    var *body? = sc->record_body(rec)
    var sub    = Substitution(sc)
    if isa_and_present<ClassDecl>(body) {
        var *cd = cast<ClassDecl>(unwrap!(body))
        _field_parts(&sub, rec, &cd->fields, out)
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            _push_part(
                Substitution(sc).base_through(rec, cd->derives_list.get(i)),
                out,
            )
        }
    } else if isa_and_present<StructDecl>(body) {
        _field_parts(&sub, rec, &cast<StructDecl>(unwrap!(body))->fields, out)
    } else if isa_and_present<UnionDecl>(body) {
        _field_parts(&sub, rec, &cast<UnionDecl>(unwrap!(body))->fields, out)
    } else if isa_and_present<EnumDecl>(body) {
        var *en = cast<EnumDecl>(unwrap!(body))
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if !v->is_pack_expansion {
                _field_parts(&sub, rec, &v->payload, out)
                continue
            }

            // `V { e: E }...`: one variant per element of the pack.
            var ve          = VariadicEnum(sc)
            var es: [*Type]
            if !ve.elems(rec, &es) {
                continue
            }

            for var k: usize = 0; k < es.size(); ++k {
                for var j: usize = 0; j < v->payload.size(); ++j {
                    _push_part(ve.field_at(rec, v->payload[j], k), out)
                }
            }
        }
    }
}

priv fn _push_part(t: *Type?, out: *[*Type]) {
    if t != &null {
        out->push(unwrap!(t))
    }
}

priv fn _field_parts(sub: *Substitution, rec: *Type, flds: *FrozenList<*FieldDecl>, out: *[*Type]) {
    for var i: usize = 0; i < flds->size(); ++i {
        var *f = (*flds)[i]
        if f->storage == StorageClass::Static || f->type_ == &null {
            continue
        }

        _push_part(
            sub->member_through(rec, unwrap!(f->type_)->canonical),
            out,
        )
    }
}
