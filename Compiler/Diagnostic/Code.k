/// --- The Kairo Project ---------------------------- Diagnostic/Code.k --- ///
///
///   Resolved diagnostic code handle.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Diagnostic::Category::DiagCategory
import Diagnostic::Meta::DiagMeta
import Diagnostic::Registry::{
    DiagID,
    diag_explain,
    diag_from_string,
    diag_meta,
}
import Diagnostic::Severity::DiagSeverity

/// A resolved diagnostic code, pairing a `DiagID` with its cached `DiagMeta`.
///
/// `DiagCode` is the primary handle passed through the diagnostic pipeline.
/// Copying is cheap: `DiagMeta` is a small struct, and holding it avoids
/// repeated registry lookups after construction.
///
/// Ordering follows category -> severity -> number, matching the sort order
/// used in diagnostic output and suppression tables.
pub class DiagCode {
    priv var _meta: DiagMeta
    priv var _id:   DiagID   ///< e.g. SC(41, DiagSeverity::Error) -> DiagID::SC041E

    /// # Constructors

    /// Constructs an invalid `DiagCode`. All fields are zeroed / `Invalid`.
    fn DiagCode(self) {
        self._id   = DiagID::Invalid
        self._meta = diag_meta(DiagID::Invalid)
    }

    /// Constructs from a `DiagID`, resolving metadata via the registry.
    pub fn DiagCode(self, _id: DiagID) {
        self._id   = _id
        self._meta = diag_meta(_id)
    }

    /// Constructs from pre-resolved `DiagMeta`. The `DiagID` is recovered
    /// from `meta.hash`.
    fn DiagCode(self, const _meta: DiagMeta) {
        self._meta = _meta.copy()
        self._id   = (_meta.hash as DiagID)
    }

    /// A second handle to the same code. A reader takes `const DiagCode`
    /// instead; this is for a field or a container that keeps its own.
    pub fn copy(const self) -> DiagCode {
        var o = DiagCode()
        o._meta = self._meta.copy()
        o._id   = self._id
        return o
    }

    /// # Accessors

    fn id(self) -> DiagID {
        return self._id
    }

    pub fn category(const self) -> DiagCategory {
        return self._meta.category
    }

    pub fn severity(const self) -> DiagSeverity {
        return self._meta.severity
    }

    pub fn number(const self) -> u32 {
        return self._meta.number
    }

    fn hash(const self) -> u32 {
        return self._meta.hash
    }

    fn brief(self) -> string {
        return self._meta.brief.copy()
    }

    fn group(self) -> string {
        return self._meta.group.copy()
    }

    /// # Conversions

    /// Formats the code as a diagnostic ID string, e.g. `"SC041E"`.
    pub fn op as (const self) -> string {
        return self._meta as string
    }

    fn op as (const self) -> DiagID {
        return self._id
    }

    /// # Comparisons

    /// Equality and order are DiagMeta's: category, then severity, then
    /// number.
    fn op == (self, const other: DiagCode) -> bool {
        return self._meta == other._meta
    }

    fn op != (self, const other: DiagCode) -> bool {
        return self._meta != other._meta
    }

    fn op < (self, const other: DiagCode) -> bool {
        return self._meta < other._meta
    }

    fn op >  (self, const other: DiagCode) -> bool {
        return self._meta > other._meta
    }

    fn op <= (self, const other: DiagCode) -> bool {
        return self._meta <= other._meta
    }

    fn op >= (self, const other: DiagCode) -> bool {
        return self._meta >= other._meta
    }
}

/// The message a per-instance diagnostic goes through the backend with: `text`
/// behind its code, which the backend has no way to carry
/// (EmitIR::_instance_diag).
pub fn instance_diag_text(id: DiagID, const text: string) -> string {
    return f"[{DiagCode(id) as string}] {text}"
}

/// The code in front of `msg` when instance_diag_text wrote it, taken off
/// `msg`; else DiagID::Invalid.
pub fn take_instance_diag(@inout msg: string) -> DiagID {
    for var id in [DiagID::R010W, DiagID::R010N, DiagID::R013E] {
        var tag = instance_diag_text(id, "")
        if msg.starts_with(tag) {
            msg = msg.subslice(tag.size(), msg.size() - tag.size())
            return id
        }
    }

    return DiagID::Invalid
}

/// every explained code a number written without its severity letter
/// names (R049 -> R049E, R049N). diag_from_code keeps the letter
/// mandatory: an attribute naming a code to allow or deny must name one.
pub fn diag_from_bare_code(const text: string) -> [DiagID] {
    var found: [DiagID]
    var n               = text.size()
    if n == 0 || text.data()[n - 1] < ('0' as u8) || text.data()[n - 1] > ('9' as u8) {
        return found
    }

    var sevs: string = "FEWNRIVD"
    for var k: usize = 0; k < sevs.size(); ++k {
        var id = diag_from_code(text.copy() + sevs.subslice(k, 1))
        if id != DiagID::Invalid {
            found.push(id)
        }
    }

    return found
}

/// the DiagID for a code as a user writes it: as a diagnostic prints
/// it (C195W) or as its table spells it (C0195W).
///
/// a code is its category, number and severity (what DiagCode
/// compares), but the registry is keyed on the table's spelling,
/// and the tables do not share a width: Clang's numbers are four
/// digits, Kairo's three, and a diagnostic prints at least three.
/// Matching the text alone missed every Clang code below 1000 as
/// printed. So the number's padding is dropped and each table width
/// is tried; gen_diag.py rejects two codes that share category,
/// number and severity, so at most one of them is registered.
pub fn diag_from_code(const text: string) -> DiagID {
    var id = diag_from_string(text.copy())
    if !diag_explain(id).is_empty() {
        return id
    }

    // [category letters][digits][one severity letter]; anything else is not
    // a code, and the exact match above was its only chance.
    var r        = text.copy()
    var n        = r.size()
    var i: usize = 0
    while i < n && r.data()[i] >= ('A' as u8) && r.data()[i] <= ('Z' as u8) {
        i += 1
    }

    var j = i
    while j < n && r.data()[j] >= ('0' as u8) && r.data()[j] <= ('9' as u8) {
        j += 1
    }

    if i == 0 || j == i || j + 1 != n {
        return DiagID::Invalid
    }

    // Strip the padding, keeping one digit of an all-zero number.
    var lead = i
    while lead + 1 < j && r.data()[lead] == ('0' as u8) {
        lead += 1
    }

    var prefix: string = r.subslice(0, i)
    var digits: string = r.subslice(lead, j - lead)
    var sev:    string = r.subslice(j, 1)
    for var width: usize = 3; width <= 4; ++width {
        if digits.size() > width {
            continue
        }

        var pad: string = ""
        for var k: usize = digits.size(); k < width; ++k {
            pad = pad + "0"
        }

        var cand = diag_from_string(prefix.copy() + pad + digits + sev)
        if !diag_explain(cand).is_empty() {
            return cand
        }
    }

    return DiagID::Invalid
}
