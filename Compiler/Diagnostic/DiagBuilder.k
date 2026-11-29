/// --- The Kairo Project --------------------- Diagnostic/DiagBuilder.k --- ///
///
///   DiagBuilder: the fluent builder DiagEngine::report() returns.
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

import Diagnostic::Code::DiagCode
import Diagnostic::DiagSink::DiagEngineVBase
import Diagnostic::Diagnostic::{
    DiagLabel,
    Diagnostic,
    FixIt,
    FixKind,
}
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange

/// Fluent builder for constructing and emitting a single `Diagnostic`.
///
/// Obtained from `DiagEngine::report()`. Labels, fix-its, and child
/// diagnostics are attached via chained method calls, and `emit()` hands
/// the diagnostic to the engine, which owns it from then on. A builder
/// destroyed without `emit()` is a lost diagnostic: the destructor ICEs.
///
/// **Note:** All label and fix-it methods return `ref!(DiagBuilder)` to
/// support method chaining.
pub class DiagBuilder {
    priv var _engine:  *DiagEngineVBase
    priv var _diag:    *Diagnostic?
    priv var _emitted: bool

    /// ## Constructors

    fn DiagBuilder(self,
                   engine: *DiagEngineVBase,
                   code:   DiagCode,
                   loc:    SourceLocation,
                   msg:    string) {
        // Suppressed before it exists: no Diagnostic, and _emitted set so
        // emit() and the destructor are no-ops; every attach below sees null.
        // Every field is set before the first return: Stage 1 rejects a
        // constructor return ahead of its last field initialization (SC001E).
        self._engine  = engine
        self._diag    = &null
        self._emitted = true
        if engine->drops(code) {
            return
        }

        self._emitted = false
        if loc == SourceLocation::invalid() {
            self._diag = @create Diagnostic(code, msg.copy())
            return
        }

        self._diag = @create Diagnostic(code, loc, msg.copy())
    }

    fn DiagBuilder(self, engine: *DiagEngineVBase, code: DiagCode, msg: string) {
        self._engine  = engine
        self._diag    = &null
        self._emitted = true
        if engine->drops(code) {
            return
        }

        self._diag    = @create Diagnostic(code, msg.copy())
        self._emitted = false
    }

    @move fn DiagBuilder(self, other: Self) {
        self._engine   = other._engine
        self._diag     = other._diag
        self._emitted  = other._emitted
        other._emitted = true           // source must not emit on its dtor
        other._diag    = &null          // source no longer owns the diag
    }

    // Assignment is derived from the @move constructor (self-check, destroy,
    // move in). The destroy runs the destructor, so assigning over a builder
    // that was never emitted ICEs like dropping one: that is a lost
    // diagnostic, and the ICE is what catches it.

    // Copy is forbidden: a raw-pointer member with a freeing dtor double-frees
    // on any copy. Misuse (pass-by-value, auto b2 = b) is a compile error.

    /// ## Labels

    /// Attaches a primary label (`^^^`) to `range`.
    pub fn first(self, range: SourceRange, const text: string = "") -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if !range.is_valid() {
            return unsafe &self
        }

        var label = DiagLabel{}
        label.range = range
        label.text  = text.copy()
        label.style = DiagLabel::Style::Primary
        diag->labels.push(label)
        return unsafe &self
    }

    /// Attaches a secondary label (`+++`) to `range`.
    pub fn second(self, range: SourceRange, const text: string = "") -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if !range.is_valid() {
            return unsafe &self
        }

        var label = DiagLabel{}
        label.range = range
        label.text  = text.copy()
        label.style = DiagLabel::Style::Secondary
        diag->labels.push(label)
        return unsafe &self
    }

    /// Attaches a highlight label (`---`) to `range`.
    fn highlight(self, range: SourceRange, const text: string = "") -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if !range.is_valid() {
            return unsafe &self
        }

        var label = DiagLabel{}
        label.range = range
        label.text  = text.copy()
        label.style = DiagLabel::Style::Highlight
        diag->labels.push(label)
        return unsafe &self
    }

    /// Attaches a strikethrough label (`~~~`) to `range`.
    /// Rendered with Unicode combining strikethrough in `PrettyConsumer`;
    /// falls back to ASCII in all other consumers.
    fn strike(self, range: SourceRange, const text: string = "") -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if !range.is_valid() {
            return unsafe &self
        }

        var label = DiagLabel{}
        label.range = range
        label.text  = text.copy()
        label.style = DiagLabel::Style::StrikeThrough
        diag->labels.push(label)
        return unsafe &self
    }

    /// ## Fix-its

    /// Attaches a fix-it that replaces `range` with `replacement`.
    /// `msg` is shown to the user describing the intent of the edit.
    pub fn fix(self,
               range:             SourceRange,
               const replacement: string,
               const msg:         string) -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if !range.is_valid() {
            return unsafe &self
        }

        var f = FixIt{}
        f.range       = range
        f.replacement = replacement.copy()
        f.message     = msg.copy()
        f.kind        = FixKind::Replace
        diag->fixits.push(f)
        return unsafe &self
    }

    /// Delete `range` (no insertion).
    pub fn remove(self, range: SourceRange, const msg: string) -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if !range.is_valid() {
            return unsafe &self
        }

        var f = FixIt{}
        f.range       = range
        f.replacement = ""
        f.message     = msg.copy()
        f.kind        = FixKind::Remove
        diag->fixits.push(f)
        return unsafe &self
    }

    pub fn fix(self, const msg: string) -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        var f = FixIt{}
        f.range       = SourceRange::invalid()
        f.replacement = ""
        f.message     = msg.copy()

        diag->fixits.push(f)
        return unsafe &self
    }

    /// Attaches a fix-it that inserts `text` at `loc` (zero-length replacement).
    pub fn insert(self,
                  loc:        SourceLocation,
                  const text: string,
                  const msg:  string) -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        var r = SourceRange()
        r.start = loc
        r.end   = loc

        if !loc.is_valid() {
            return unsafe &self
        }

        var f = FixIt{}
        f.range       = r
        f.replacement = text.copy()
        f.message     = msg.copy()
        f.kind        = FixKind::Add
        diag->fixits.push(f)
        return unsafe &self
    }

    /// ## Child diagnostics

    /// The one child adder: a dropped builder attaches nothing, and an
    /// invalid `loc` makes a child with no location.
    priv fn _add_child(self,
                       const code: DiagCode,
                       loc:        SourceLocation,
                       const msg:  string) -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if loc == SourceLocation::invalid() {
            diag->children.push(@create Diagnostic(code.copy(), msg.copy()))

            return unsafe &self
        }

        diag->children.push(@create Diagnostic(code.copy(), loc, msg.copy()))

        return unsafe &self
    }

    /// Attaches a child note. Overloaded for with/without source location.
    ///
    /// Every child adder returns THIS builder, the parent's: `->first(r)`
    /// after it labels the parent, not the note. Label the note with
    /// `->child_first(r)`; `->first(r)` would label the parent, drawing the
    /// note's range on the parent's own line, or on another file's line of
    /// the same number.
    pub fn note(self,
                const code: DiagCode,
                loc:        SourceLocation,
                const msg:  string) -> unsafe *Self {
        return self._add_child(code, loc, msg.copy())
    }

    pub fn note(self, const code: DiagCode, const msg: string) -> unsafe *Self {
        return self._add_child(code, SourceLocation::invalid(), msg.copy())
    }

    /// Attaches a child warning.
    pub fn warning(self,
                   const code: DiagCode,
                   loc:        SourceLocation,
                   const msg:  string) -> unsafe *Self {
        return self._add_child(code, loc, msg.copy())
    }

    fn warning(self, const code: DiagCode, const msg: string) -> unsafe *Self {
        return self._add_child(code, SourceLocation::invalid(), msg.copy())
    }

    /// Attaches a child remark.
    fn remark(self, const code: DiagCode, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(code, loc, msg.copy())
    }

    fn remark(self, const code: DiagCode, const msg: string) -> unsafe *Self {
        return self._add_child(code, SourceLocation::invalid(), msg.copy())
    }

    /// Attaches a child verbose note.
    fn verbose(self, const code: DiagCode, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(code, loc, msg.copy())
    }

    /// Attaches a child debug note (stripped in release builds).
    fn debug_note(self,
                  const code: DiagCode,
                  loc:        SourceLocation,
                  const msg:  string) -> unsafe *Self {
        return self._add_child(code, loc, msg.copy())
    }

    fn verbose(self, const code: DiagCode, const msg: string) -> unsafe *Self {
        return self._add_child(code, SourceLocation::invalid(), msg.copy())
    }

    fn debug_note(self, const code: DiagCode, const msg: string) -> unsafe *Self {
        return self._add_child(code, SourceLocation::invalid(), msg.copy())
    }

    /// ## Child diagnostics (no independent code)
    ///
    /// A child diagnostic is not independently addressable: it is never emitted
    /// to the engine on its own, never counted, never poison-checked, and never
    /// explained. The only field the consumer reads is severity. These overloads
    /// use the reserved I900 base so callers do not have to invent a code that
    /// nothing consumes.

    /// Attaches a child note; label it with child_first (see the note above).
    pub fn note(self, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(DiagCode(DiagID::I900N), loc, msg.copy())
    }

    pub fn note(self, const msg: string) -> unsafe *Self {
        return self._add_child(
            DiagCode(DiagID::I900N),
            SourceLocation::invalid(),
            msg.copy(),
        )
    }

    /// Attaches a child warning.
    fn warning(self, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(DiagCode(DiagID::I900W), loc, msg.copy())
    }

    fn warning(self, const msg: string) -> unsafe *Self {
        return self._add_child(
            DiagCode(DiagID::I900W),
            SourceLocation::invalid(),
            msg.copy(),
        )
    }

    /// Attaches a child remark.
    fn remark(self, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(DiagCode(DiagID::I900R), loc, msg.copy())
    }

    pub fn remark(self, const msg: string) -> unsafe *Self {
        return self._add_child(
            DiagCode(DiagID::I900R),
            SourceLocation::invalid(),
            msg.copy(),
        )
    }

    /// Attaches a child verbose note.
    fn verbose(self, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(DiagCode(DiagID::I900V), loc, msg.copy())
    }

    fn verbose(self, const msg: string) -> unsafe *Self {
        return self._add_child(
            DiagCode(DiagID::I900V),
            SourceLocation::invalid(),
            msg.copy(),
        )
    }

    /// Attaches a child debug note (stripped in release builds).
    fn debug_note(self, loc: SourceLocation, const msg: string) -> unsafe *Self {
        return self._add_child(DiagCode(DiagID::I900D), loc, msg.copy())
    }

    fn debug_note(self, const msg: string) -> unsafe *Self {
        return self._add_child(
            DiagCode(DiagID::I900D),
            SourceLocation::invalid(),
            msg.copy(),
        )
    }

    /// ## Child labels
    ///
    /// These attach labels to the most recently added child diagnostic.
    /// Silently no-ops if no child has been added yet.

    /// Attaches a primary label to the last child diagnostic.
    pub fn child_first(self, range: SourceRange, const text: string = "") -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if range.is_invalid() {
            return unsafe &self
        }

        if diag->children.size() > 0 {
            var *child = diag->children[diag->children.size() - 1]
            var label  = DiagLabel{}
            label.range = range
            label.text  = text.copy()
            label.style = DiagLabel::Style::Primary
            child->labels.push(label)
        }

        return unsafe &self
    }

    /// Attaches a secondary label to the last child diagnostic.
    fn child_second(self, range: SourceRange, const text: string = "") -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if range.is_invalid() {
            return unsafe &self
        }

        if diag->children.size() > 0 {
            var *child = diag->children[diag->children.size() - 1]
            var label  = DiagLabel{}
            label.range = range
            label.text  = text.copy()
            label.style = DiagLabel::Style::Secondary
            child->labels.push(label)
        }

        return unsafe &self
    }

    /// Attaches a fix-it to the last child diagnostic.
    pub fn child_fix(self,
                     range:             SourceRange,
                     const replacement: string,
                     const msg:         string) -> unsafe *Self {
        if self._diag == &null {
            return unsafe &self
        }

        var diag: *Diagnostic = self._diag

        if range.is_invalid() {
            return unsafe &self
        }

        if diag->children.size() > 0 {
            var *child = diag->children[diag->children.size() - 1]
            var f      = FixIt{}
            f.range       = range
            f.replacement = replacement.copy()
            f.message     = msg.copy()
            child->fixits.push(f)
        }

        return unsafe &self
    }

    /// ## Emission

    /// Emits the diagnostic to `DiagEngineVBase`; later calls are no-ops.
    /// Ownership of `_diag` transfers to the engine.
    pub fn emit(self) {
        if self._emitted {
            return
        }

        self._emitted = true
        self._engine->emit(unwrap!(self._diag))
        // The engine owns it now, and may already have destroyed it (a
        // duplicate, a poisoned range, the error limit). Null makes a later
        // attach (`b.emit(); b.note(...)`) the no-op every attach already is
        // for a dropped builder, instead of a write into freed memory.
        self._diag = &null
    }

    /// ## Destructor

    /// Destructor: a builder dropped without `emit()` is a bug.
    /// If the builder was never emitted and emit fails, `_diag` is freed
    /// to avoid a leak.
    fn op finally (self) {
        if !self._emitted {
            // built but never emitted: a bug. We do NOT implicitly emit
            // implicit emit-at-scope-exit collides with suppression scopes
            // (TentativeGuard) and hides the mistake. Debug aborts; release
            // frees the orphan to avoid a leak, dropping the diagnostic.
            kairo::std::ice_fail("DiagBuilder dropped without emit()")
        }
    }
}
