/// --- The Kairo Project ------------------------ Sema/Type/LaneForm.k --- ///
///
/// The `__builtin_simd_` forms and one call of such a form.
///
///   \detail
///     Apart from the rules (LaneRules), which import the checks that import
///     the typing: a call's typing holds a LaneForm by value and needs its
///     definition whatever the order the files of that cycle are read in.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Base::Type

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
