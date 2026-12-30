/// --- The Kairo Project ----------------------- Sema/Check/FloatFold.k --- ///
///
/// Float constants Sema folds: the value of a generic value argument.
///
///   \detail
///     A folded float is its format and its text: the exact hex float APFloat
///     prints (`0x1.8p+0`), `-` in front of a negative one, `inf`, `nan`. One
///     value of one format has one text, so equal texts are the same bits, and
///     read_float_text reads a text back without rounding. A literal's own text
///     (FloatData::number_text) is rounded once, to the type it ends up with.
///
///     Arithmetic is IEEE 754, to nearest even, as an eval context's is.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh" // sref
ffi "c++" import "llvm/ADT/APFloat.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Node::CanonicalNodes::BuiltinKind
import Native::Shims::read_float_text
import Token::TokenKind::TokenKind
import std::c_char

/// The zero of float `k` in its APFloat format. `ok` is false, and the zero
/// f64's, for a kind APFloat has no format for (f256, f512, a non-float).
pub fn float_zero(k: BuiltinKind, ok: *bool) -> llvm::APFloat {
    *ok = true
    match k {
        case BuiltinKind::F16 {
            return llvm::APFloat(llvm::APFloat::IEEEhalf())
        } case BuiltinKind::BF16 {
            return llvm::APFloat(llvm::APFloat::BFloat())
        } case BuiltinKind::F32 {
            return llvm::APFloat(llvm::APFloat::IEEEsingle())
        } case BuiltinKind::F64 {
            return llvm::APFloat(llvm::APFloat::IEEEdouble())
        } case BuiltinKind::F80 {
            return llvm::APFloat(llvm::APFloat::x87DoubleExtended())
        } case BuiltinKind::F128 {
            return llvm::APFloat(llvm::APFloat::IEEEquad())
        } case BuiltinKind::F8E4M3 {
            return llvm::APFloat(llvm::APFloat::Float8E4M3FN())
        } case BuiltinKind::F8E5M2 {
            return llvm::APFloat(llvm::APFloat::Float8E5M2())
        } default {
            *ok = false
            return llvm::APFloat(llvm::APFloat::IEEEdouble())
        }
    }
}

/// `v` in the form the file header gives.
priv fn float_text(v: *llvm::APFloat) -> string {
    if v->isNaN() {
        return "nan"
    }

    if v->isInfinity() {
        return if (v->isNegative()) => ("-inf") else => "inf"
    }

    // f128's 28 hex digits, its sign, point and exponent fit twice over
    var buf: [c_char; 96]
    var n = unsafe v->convertToHexString(
        unsafe (&buf[0] as unsafe *c_char),
        0,
        false,
        llvm::RoundingMode::NearestTiesToEven,
    )

    var s = ""
    for var i: usize = 0; i < (n as usize); ++i {
        s.push(buf[i] as u8)
    }

    return s
}

/// Number text `text` as float `k`, rounded once. "" when APFloat does not
/// read it, `k` has no format, or a finite text rounds to an infinity.
pub fn float_at(k: BuiltinKind, const text: string) -> string {
    var ok = false
    var v  = float_zero(k, &ok)
    if !ok {
        return ""
    }

    var st = read_float_text(&v, kairo::sref(text))
    if st < 0 || ((st as u32) & (llvm::APFloat::opOverflow as u32)) != 0 {
        return ""
    }

    return float_text(&v)
}

/// `a tok b` at float `k`, or `-a` for a `-` with `b` "". "" when `tok` is
/// no arithmetic operator of a float, and with `exact` when `a`, `b` or the
/// result has to be rounded to `k`.
pub fn fold_float(k:       BuiltinKind,
                  tok:     TokenKind,
                  const a: string,
                  const b: string,
                  exact:   bool = false) -> string {
    var ok = false
    var x  = float_zero(k, &ok)
    var y  = float_zero(k, &ok)
    if !ok {
        return ""
    }

    var st = read_float_text(&x, kairo::sref(a))
    if st < 0 || exact && st != 0 {
        return ""
    }

    if b.size() == 0 {
        if tok != TokenKind::OpMinus {
            return ""
        }

        x.changeSign()
        return float_text(&x)
    }

    st = read_float_text(&y, kairo::sref(b))
    if st < 0 || exact && st != 0 {
        return ""
    }

    var done = llvm::APFloat::opOK
    if tok == TokenKind::OpPlus {
        done = x.add(y, llvm::RoundingMode::NearestTiesToEven)
    } else if tok == TokenKind::OpMinus {
        done = x.subtract(y, llvm::RoundingMode::NearestTiesToEven)
    } else if tok == TokenKind::OpStar {
        done = x.multiply(y, llvm::RoundingMode::NearestTiesToEven)
    } else if tok == TokenKind::OpSlash {
        done = x.divide(y, llvm::RoundingMode::NearestTiesToEven)
    } else {
        return ""
    }

    return if (exact && done != llvm::APFloat::opOK) => ("") else => float_text(&x)
}

/// `text` of float `k` as a diagnostic shows it: the shortest decimal that
/// reads back as the same value (`1.5`), `text` itself when `k` is no float
/// (a literal that has no type yet, already as written).
pub fn float_shown(k: BuiltinKind, const text: string) -> string {
    var ok = false
    var v  = float_zero(k, &ok)
    if !ok || read_float_text(&v, kairo::sref(text)) < 0 || !v.isFinite() {
        return text.copy()
    }

    var buf: llvm::SmallVector<c_char, 64>
    v.toString(&buf)
    var s = ""
    for var i: usize = 0; i < buf.size(); ++i {
        s.push(buf[i] as u8)
    }

    // `3.0`, not `3`, which is an integer
    if !("." in s) && !("E" in s) {
        s.push_string(".0")
    }

    return s
}

/// How `a` and `b` of float `k` compare: -1, 0, 1, or 2 with a NaN.
pub fn order_floats(k: BuiltinKind, const a: string, const b: string) -> i32 {
    var ok = false
    var x  = float_zero(k, &ok)
    var y  = float_zero(k, &ok)
    if !ok || read_float_text(&x, kairo::sref(a)) < 0 || read_float_text(&y, kairo::sref(b)) < 0 {
        return 2
    }

    var r = x.compare(y)
    if r == llvm::APFloat::cmpLessThan {
        return -1
    }

    if r == llvm::APFloat::cmpEqual {
        return 0
    }

    return if (r == llvm::APFloat::cmpGreaterThan) => (1) else => 2
}
