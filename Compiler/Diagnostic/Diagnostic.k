/// --- The Kairo Project ---------------------- Diagnostic/Diagnostic.k --- ///
///
///   Diagnostic instance and associated label and fix-it types.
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
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

/// Source annotation attached to a `Diagnostic`.
///
/// Labels mark source ranges with an underline style and optional message.
/// The `PrettyConsumer` renders `StrikeThrough` using Unicode combining
/// characters; all other consumers fall back to ASCII.
pub struct DiagLabel {
    /// Underline style applied to `range` in rendered output.
    pub enum Style derives u8 {
        Primary,       ///< Primary caret span.              ^^^
        Secondary,     ///< Secondary span.                  +++
        Highlight,     ///< Highlighted region.              ---
        StrikeThrough, ///< Struck-out region (ASCII + Unicode in pretty mode). ~~~
    }

    pub var text:  string      ///< Annotation message. Empty string = underline only.
    pub var range: SourceRange
    pub var style: Self::Style
}

extend DiagLabel {
    /// A copy; `text` is not copyable by assignment.
    pub fn copy(const self) -> DiagLabel {
        return DiagLabel { text: self.text.copy(), range: self.range, style: self.style }
    }
}

/// A suggested edit attached to a `Diagnostic`.
///
/// Describes a single source replacement: remove `range` and insert
/// `replacement` in its place. `message` is shown to the user explaining
/// the intent of the fix.
/// The three fix-it edit shapes, kept explicitly separate rather than inferred
/// from range/replacement emptiness (which is ambiguous). Renderers key on this.
///   Add     insert `replacement` at a point (`range` is a zero-width caret)
///   Remove  delete `range` (`replacement` is empty)
///   Replace delete `range` and insert `replacement` in its place
pub enum FixKind {
    Add,
    Remove,
    Replace,
}

pub struct FixIt {
    pub var replacement: string
    pub var message:     string                         ///< e.g. "change the return type to 'i32'"
    pub var range:       SourceRange
    pub var kind:        FixKind     = FixKind::Replace ///< the default, which is what fix() builds
}


/// A single emitted diagnostic.
///
/// Carries the `DiagCode`, a human-readable message, an optional source
/// location, zero or more source labels, zero or more fix-it hints, and
/// zero or more child diagnostics (notes attached to a parent error or
/// warning).
///
/// Children are owned by the parent and destroyed in `op` delete.
/// Vectors are pre-reserved at construction to avoid small-size reallocations
/// on the common path.
pub class Diagnostic {
    pub var message:  string
    pub var children: [*Diagnostic]  ///< Attached notes, owned by this diagnostic.
    pub var labels:   [DiagLabel]    ///< Source annotations, in source order.
    pub var fixits:   [FixIt]        ///< Suggested edits.
    pub var loc:      SourceLocation
    pub var code:     DiagCode
    pub var has_loc:  bool
    /// clang was told -Werror and still made it a warning (-Wno-error=x, a
    /// pragma, a Kairo file of a C++ TU): the engine's own does not promote it
    pub var stays_warning: bool = false

    /// # Constructors

    /// Constructs an empty, invalid diagnostic.
    fn Diagnostic(self) {
        self.code    = DiagCode()
        self.message = ""
        self.has_loc = false
        self.labels.reserve(4)
        self.fixits.reserve(2)
        self.children.reserve(2)
    }

    /// Constructs a diagnostic with a known location.
    fn Diagnostic(self, const _code: DiagCode, _loc: SourceLocation, _msg: string) {
        self.code    = _code.copy()
        self.message = _msg.copy()
        self.loc     = _loc
        self.has_loc = true
        self.labels.reserve(4)
        self.fixits.reserve(2)
        self.children.reserve(2)
    }

    /// Constructs a location-less diagnostic (e.g. linker or internal errors).
    fn Diagnostic(self, const _code: DiagCode, _msg: string) {
        self.code    = _code.copy()
        self.message = _msg.copy()
        self.has_loc = false
        self.labels.reserve(4)
        self.fixits.reserve(2)
        self.children.reserve(2)
    }

    /// # Destructor

    // Move-only: the destructor destroys `children`, so a copy would destroy
    // them twice. The source is left with no children.
    @move fn Diagnostic(self, other: Self) {
        self.message       = move(other.message)
        self.children      = move(other.children)
        self.labels        = move(other.labels)
        self.fixits        = move(other.fixits)
        self.loc           = other.loc
        self.code          = other.code
        self.has_loc       = other.has_loc
        self.stays_warning = other.stays_warning
        other.children     = []
    }

    /// Recursively destroys all owned child diagnostics.
    fn op finally (self) {
        for var i: usize = 0; i < self.children.size(); ++i {
            if !is_null_addr(self.children[i]) {
                @destroy self.children[i]
            }
        }
    }
}
