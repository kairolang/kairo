/// --- The Kairo Project ------------ Sema/Foreign/MacroConst/Outcome.k --- ///
///
/// What evaluating a macro constant ends in: a typed value, or the reason
/// the macro is not importable.
///
///   \detail
///     A reason is fine-grained so a test can pin which check refused, and
///     each one belongs to exactly one of the five classes a diagnostic
///     names (MacroFailKind): the macro is function-like, its body is not an
///     expression, it uses a construct outside the evaluator, it overflows,
///     or it is a cycle.
///
///     A failed result still carries the type the failing operation would
///     have had (`value.ty`). An operand that is never evaluated (the
///     untaken side of `&&`, `||` or `?:`) still decides a result type, so
///     a failure there that depends on the value, an overflow, is dropped
///     for a zero of that type.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Sema::Foreign::MacroConst::CTypes::{
    CIntType,
    CValue,
}

pub enum MacroFailKind derives u8 {
    None = 0,
    FunctionLike,
    NotExpression,
    Unsupported,
    Overflow,
    Cycle,
}

pub enum MacroFailReason derives u8 {
    None = 0,
    FunctionLike, ///< flattening reached a function-like macro
    NotAMacro, ///< the name asked for is no macro at all
    Empty, ///< nothing is left to evaluate
    Syntax, ///< grammar tokens that do not form an expression
    TypeAsValue, ///< a type name where a value belongs (a body of `int`)
    UnsupportedToken, ///< a token outside the grammar: `sizeof`, `,`, `[`
    UnknownName, ///< an identifier that is no macro, constant or type
    FloatLiteral, ///< a floating literal
    StringLiteral, ///< a string literal
    BadLiteral, ///< a literal C accepts but the evaluator does not: `L'x'`, `1i128`, a multi-character constant
    CastNonInteger,    ///< a cast to a pointer, floating or aggregate type
    ExpansionTooLarge, ///< flattening produced more tokens than any constant needs
    LiteralTooLarge,   ///< an integer literal no candidate type holds
    SignedOverflow,    ///< a signed `+ - * /` or unary `-` outside its type
    DivideByZero,
    ShiftCount,   ///< a shift count that is negative or not below the width
    Cycle,        ///< a macro whose expansion names itself and nothing else defines
    BooleanValue, ///< the whole value is a `bool` (`true`, a `(_Bool)` cast): not an integer
}

pub fn kind_of(r: MacroFailReason) -> MacroFailKind {
    match r {
        case MacroFailReason::None {
            return MacroFailKind::None
        } case MacroFailReason::FunctionLike {
            return MacroFailKind::FunctionLike
        } case MacroFailReason::NotAMacro, MacroFailReason::Empty, MacroFailReason::Syntax, MacroFailReason::TypeAsValue {
            return MacroFailKind::NotExpression
        } case MacroFailReason::LiteralTooLarge, MacroFailReason::SignedOverflow, MacroFailReason::DivideByZero, MacroFailReason::ShiftCount {
            return MacroFailKind::Overflow
        } case MacroFailReason::Cycle {
            return MacroFailKind::Cycle
        } default {
            return MacroFailKind::Unsupported
        }
    }
}

/// The failures that depend on an operand's value, which an operand that
/// is never evaluated cannot have.
pub fn depends_on_value(r: MacroFailReason) -> bool {
    return r == MacroFailReason::SignedOverflow
        || r == MacroFailReason::DivideByZero
        || r == MacroFailReason::ShiftCount
}

pub struct MacroFail {
    pub var reason: MacroFailReason = MacroFailReason::None
    pub var detail: string ///< the token, macro or operator that failed, for the diagnostic
}

pub struct CEvalResult {
    pub var ok:    bool      = false
    pub var value: CValue
    pub var fail:  MacroFail
}

extend MacroFail {
    pub static fn of(r: MacroFailReason, const detail: string) -> MacroFail {
        var f = MacroFail{}
        f.reason = r
        f.detail = detail.copy()
        return f
    }

    pub fn kind(const self) -> MacroFailKind {
        return kind_of(self.reason)
    }
}

extend CEvalResult {
    pub static fn good(v: CValue) -> CEvalResult {
        var r = CEvalResult{}
        r.ok    = true
        r.value = v
        return r
    }

    pub static fn bad(reason: MacroFailReason, const detail: string) -> CEvalResult {
        var r = CEvalResult{}
        r.fail = MacroFail::of(reason, detail)
        return r
    }

    pub static fn bad_fail(f: MacroFail) -> CEvalResult {
        return CEvalResult::bad(f.reason, f.detail)
    }

    /// A failure of an operation whose result would have been a `ty`.
    pub static fn bad_typed(reason:       MacroFailReason,
                            const detail: string,
                            ty:           CIntType) -> CEvalResult {
        var r = CEvalResult::bad(reason, detail)
        r.value = CValue::zero(ty)
        return r
    }
}
