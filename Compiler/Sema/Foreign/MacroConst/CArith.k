/// --- The Kairo Project ------------- Sema/Foreign/MacroConst/CArith.k --- ///
///
/// The C operators on integer constants: promotion, the usual arithmetic
/// conversions, and each operator's value or the reason it has none.
///
///   \detail
///     Unsigned arithmetic wraps at its width. Signed `+ - *`, unary `-` and
///     `/` are computed exactly and refused when the result is outside the
///     type: `INT_MIN / -1` and `-INT_MIN` are overflow, and so is
///     `INT_MIN % -1`, whose quotient is (C11 6.5.5p6). Division or
///     remainder by zero is refused.
///
///     A shift has the type of its promoted left operand and needs a count
///     in [0, width). `<<` follows C++20 rather than C: the result is the
///     value modulo 2^width, so `1 << 31` is INT_MIN and `-1 << 3` is -8;
///     `>>` of a negative value is arithmetic.
///
///     Comparisons yield `int`, as in C (C++ would type them `bool`).
///     `&&`, `||` and `?:` are the evaluator's: they decide which operand
///     is evaluated.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Declarations::IntConst
import Sema::Check::ConstEval::ConstEval
import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CTarget,
    CValue,
}
import Sema::Foreign::MacroConst::Outcome::{
    CEvalResult,
    MacroFailReason,
}

pub enum COp derives u8 {
    Plus = 0, ///< unary `+`
    Neg,      ///< unary `-`
    Compl,    ///< `~`
    Not,      ///< `!`
    Mul,
    Div,
    Rem,
    Add,
    Sub,
    Shl,
    Shr,
    Lt,
    Le,
    Gt,
    Ge,
    Eq,
    Ne,
    BitAnd,
    BitXor,
    BitOr,
}

pub fn int_bool(b: bool, t: CTarget) -> CValue {
    return CValue::of_low(t.int_type(), if (b) => (1 as u64) else => (0))
}

/// `v` as a value of `ty`, or SignedOverflow when it is outside it.
priv fn checked(v: IntConst, ty: CIntType, const what: string) -> CEvalResult {
    if !ConstEval().fits_bits(v, ty.bits as usize, true) {
        return CEvalResult::bad_typed(MacroFailReason::SignedOverflow, what, ty)
    }

    return CEvalResult::good(CValue::exact(ty, v))
}

pub fn unary(k: COp, a: CValue, t: CTarget) -> CEvalResult {
    if k == COp::Not {
        return CEvalResult::good(int_bool(a.is_zero(), t))
    }

    var ty = t.promote(a.ty)
    var av = a.to(ty)
    if k == COp::Plus {
        return CEvalResult::good(av)
    }

    if k == COp::Compl {
        return CEvalResult::good(CValue::of_low(ty, ~av.low()))
    }

    if !ty.is_signed {
        return CEvalResult::good(CValue::of_low(ty, (0 as u64) - av.low()))
    }

    var ce = ConstEval()
    return checked(ce.negate(av.v), ty, "-")
}

/// `a << b` / `a >> b`: the promoted left operand's type, a count below
/// its width.
priv fn shift(k: COp, a: CValue, b: CValue, t: CTarget) -> CEvalResult {
    var ty = t.promote(a.ty)
    var av = a.to(ty)
    var bv = b.to(t.promote(b.ty))
    var nm = if (k == COp::Shl) => ("<<") else => (">>")
    if bv.v.neg || bv.v.mag >= (ty.bits as u64) {
        return CEvalResult::bad_typed(
            MacroFailReason::ShiftCount,
            f"{nm} {bv.str()}",
            ty,
        )
    }

    if k == COp::Shl {
        return CEvalResult::good(CValue::of_low(ty, av.low() << bv.v.mag))
    }

    if ty.is_signed {
        var ce = ConstEval()
        return CEvalResult::good(CValue::exact(ty, ce.shr(av.v, bv.v)))
    }

    return CEvalResult::good(CValue::of_low(ty, av.low() >> bv.v.mag))
}

/// -1, 0, 1 as `a` is below, equal to, above `b`, both of one type.
priv fn compare(a: CValue, b: CValue) -> i32 {
    if a.ty.is_signed {
        var x = a.low() as i64
        var y = b.low() as i64
        return if (x < y) => (-1) else => (if (x > y) => (1) else => (0))
    }

    var x = a.low()
    var y = b.low()
    return if (x < y) => (-1) else => (if (x > y) => (1) else => (0))
}

/// `a / b` or `a % b` in `ty`, `b` not zero: truncation toward zero, the
/// remainder taking the dividend's sign.
priv fn divide(k: COp, a: CValue, b: CValue, ty: CIntType) -> CEvalResult {
    var nm = if (k == COp::Div) => ("/") else => ("%")
    if !ty.is_signed {
        var q = if (k == COp::Div) => (a.low() / b.low()) else => (a.low() % b.low())
        return CEvalResult::good(CValue::of_low(ty, q))
    }

    var ce = ConstEval()
    var q  = checked(ce.make(a.v.neg != b.v.neg, a.v.mag / b.v.mag), ty, nm)
    if k == COp::Div || !q.ok {
        return q
    }

    return CEvalResult::good(
        CValue::exact(ty, ce.make(a.v.neg, a.v.mag % b.v.mag)),
    )
}

pub fn binary(k: COp, a: CValue, b: CValue, t: CTarget) -> CEvalResult {
    if k == COp::Shl || k == COp::Shr {
        return shift(k, a, b, t)
    }

    var ty = t.common(t.promote(a.ty), t.promote(b.ty))
    var av = a.to(ty)
    var bv = b.to(ty)
    match k {
        case COp::Lt {
            return CEvalResult::good(int_bool(compare(av, bv) < 0, t))
        } case COp::Le {
            return CEvalResult::good(int_bool(compare(av, bv) <= 0, t))
        } case COp::Gt {
            return CEvalResult::good(int_bool(compare(av, bv) > 0, t))
        } case COp::Ge {
            return CEvalResult::good(int_bool(compare(av, bv) >= 0, t))
        } case COp::Eq {
            return CEvalResult::good(int_bool(compare(av, bv) == 0, t))
        } case COp::Ne {
            return CEvalResult::good(int_bool(compare(av, bv) != 0, t))
        } case COp::BitAnd {
            return CEvalResult::good(CValue::of_low(ty, av.low() & bv.low()))
        } case COp::BitXor {
            return CEvalResult::good(CValue::of_low(ty, av.low() ^ bv.low()))
        } case COp::BitOr {
            return CEvalResult::good(CValue::of_low(ty, av.low() | bv.low()))
        } default { }
    }

    if k == COp::Div || k == COp::Rem {
        if bv.is_zero() {
            return CEvalResult::bad_typed(
                MacroFailReason::DivideByZero,
                if (k == COp::Div) => ("/") else => ("%"),
                ty,
            )
        }

        return divide(k, av, bv, ty)
    }

    if !ty.is_signed {
        var r: u64 = 0
        if k == COp::Add {
            r = av.low() + bv.low()
        } else if k == COp::Sub {
            r = av.low() - bv.low()
        } else {
            r = av.low() * bv.low()
        }

        return CEvalResult::good(CValue::of_low(ty, r))
    }

    var ce = ConstEval()
    if k == COp::Add {
        return checked(ce.add(av.v, bv.v), ty, "+")
    }

    if k == COp::Sub {
        return checked(ce.sub(av.v, bv.v), ty, "-")
    }

    return checked(ce.mul(av.v, bv.v), ty, "*")
}
