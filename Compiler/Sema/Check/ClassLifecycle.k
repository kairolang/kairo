/// --- The Kairo Project ------------------ Sema/Check/ClassLifecycle.k --- ///
///
/// Per record: copyable, movable, trivially so, destructible, and
/// the one OOP rule those facts decide, the virtual-destructor rule.
///
///   \detail
///     For an IMPORTED record the facts are clang's (FFILinkage::
///     ForeignLayout: trivially_copyable, trivial_dtor) plus the imported
///     constructors (`= delete` on a copy/move ctor arrives as
///     TransferKind + FnBodyKind::Delete). For a Kairo record they come from
///     the declared constructors, `op delete`, `= delete`, and the
///     @copy/@move transfer ctors, by the C++ rules the record will be
///     lowered under:
///
///       copyable   no deleted copy ctor, and no user move ctor without a
///                  user copy ctor (declaring a move deletes the implicit
///                  copy); every base and by-value field copyable, unless
///                  the copy ctor is user-provided.
///       movable    no deleted move ctor, and (a user move ctor, or
///                  copyable: an rvalue falls back to the copy); every
///                  base and by-value field movable, unless the move or
///                  copy ctor is user-provided.
///
///     User-provided is neither `= default` nor `= delete`: the body decides
///     what the transfer does, so the components do not. A defaulted
///     transfer, or the one C++ generates when none is declared, is
///     memberwise and does ask them.
///       trivial_dtor  no destructor that is user-provided, deleted or
///                  virtual on this type, its bases, or its by-value fields.
///       trivially_copyable  that, and no transfer ctor that is user-provided
///                  or deleted on any of them either, and no virtual method
///                  or virtual base: a copy that must set up a vptr is not a
///                  memcpy.
///                  `= default` is not user-provided, so a defaulted member
///                  is trivial exactly when its parts are, as C++ has it for
///                  one defaulted on its first declaration.
///                  A NON_TRANSFER record is never trivially copyable,
///                  whatever its parts or clang say: nothing copies or moves
///                  it, and the lowering picks defaulted transfers off this
///                  bit, so a Yes would hand it a transfer it does not have.
///       plain_transfer  no constructor or `op =` template of this type, its
///                  bases or its by-value fields may take a value of the type
///                  itself. C++ prefers one that takes any `T&` to the
///                  trivial copy of an object that is not const, and one that
///                  takes any `T&&` to it for a temporary, and no node names
///                  the call. clang's lookup answers for an imported record
///                  (ForeignLayout::plain_transfer); a Kairo record's own
///                  generic constructor is a No. A copy runs no code when
///                  this and trivially_copyable are both Yes.
///       destructible  no `op delete = delete` on this type, its bases, or
///                  its by-value fields; for an imported record, clang's
///                  destructor is public too, and its copy and move
///                  constructors are copyable / movable only when public
///                  (a derived class may still call a protected one).
///       relocatable  a value may be moved by copying its bytes and
///                  abandoning the source, which is what C++ calls trivial
///                  for the purposes of calls. A record marked
///                  `@relocatable` is, by declaration; one that is not is
///                  when it has no destructor or transfer constructor that
///                  is user-provided or deleted, no vptr, and every base and
///                  by-value field is relocatable. An imported record has
///                  clang's answer (ForeignLayout::trivial_for_calls). An
///                  ADT, and a `T?` that is not a pointer, are lowered with
///                  special members of their own, so they are relocatable
///                  only when trivially copyable and trivially destroyed.
///                  `@relocatable` is `trivial_abi`, which clang drops from
///                  a record that has a base or field without this fact, is
///                  polymorphic, or has every transfer deleted; that is an
///                  error here (_check_relocatable), asked again of each
///                  instance of a generic record (instance_failures).
///       destructive  a move of a value takes everything it owns, so the
///                  moved-from object need not be destroyed: skipping its
///                  destructor leaks nothing. Yes only for a Kairo class
///                  that is MOVE (a COPY class has no C++ move constructor,
///                  so its move is a copy and the source stays a whole
///                  object), has a non-trivial destructor (otherwise there
///                  is nothing to skip), is not polymorphic, can be
///                  destroyed, and whose every base and by-value field is
///                  trivially destroyed or destructive itself. So a class
///                  holding a C++ type with a destructor is not, nor one
///                  whose defaulted move copies a COPY field, whatever its
///                  transfer constructor's body does. An imported record, a
///                  struct, a union, an enum, a tuple, a `T?`, an array and
///                  a `fn` value are No: C++ destroys their moved-from
///                  objects. Skipping the destructor of a moved-from object
///                  of any other type would leak what the move left behind.
///
///     An ENUM is the same question with no members to declare. A plain enum
///     is an integer: COPY, trivially everything, destructible. An ADT is a
///     tag beside a union of its payloads, so it follows the struct rule over
///     every payload field of every variant: copyable, movable, destructible
///     and trivially so only when each payload type is, and its category is
///     the weakest any payload allows (COPY > MOVE > NON_TRANSFER).
///
///   \par Unknown
///     Every fact a component decides is a LifecycleTri, Unknown when it
///     depends on a generic parameter: a field, payload or base whose type is
///     dependent. Folding is Kleene AND: one definite No decides, an
///     Unknown only spoils a Yes, so `{ s: string, v: T }` is definitely
///     not trivially copyable. A pointer is a pointer whatever it points at,
///     so `*T` stays trivial. Every rule that diagnoses from a fact, here and
///     in MoveCheck, skips an Unknown one rather than guessing either way.
///
///   \par Instances (Compiler/Spec/Ownership.md#instances-of-generic-records)
///     Unknown is the PATTERN's answer only. A concrete instance of a Kairo
///     generic (`Opt<i32>`, `Opt<Mv>`) has facts of its own: the same rules
///     over the pattern's declared members (or the selected partial's)
///     with the instance's arguments substituted into every field, payload
///     and base type (Substitution), so `Opt<i32>` is COPY
///     and `Opt<Mv>` MOVE, and every reader that is handed the instance
///     (MoveCheck, moves_on_pass, assignment, the non-generic-ADT gate,
///     lifecycle requirements) reads them. A fact only, never a re-typed
///     body (Compiler/Spec/Generics.md#decisions). The memo below is the side table: keyed by the
///     instance decl, which is one per registry entry. An imported
///     template's instance keeps clang's facts (ensure_filled), except that
///     one HOLDING a value that cannot be copied (a `value_type`, field or
///     base) cannot be copied either (_imported_elements, GH#87); one that
///     only points at its argument (`shared_ptr<Mv>`) keeps clang's COPY.
///     Clang sees a Kairo argument through a stand-in that declares the
///     record's own transfers (TypeExport::_mirror_transfers), so a copy
///     C++ conditionally deletes (`optional<Mv>`, `tuple<Mv, i32>`,
///     `variant`, `pair`) is deleted in clang's facts already.
///
///     The rules a generic class's declaration skipped on an Unknown:
///     rule 5, rule 6 and the virtual-destructor rule are asked again of
///     each LIVE instance (instance_failures): ConformanceChecking reports
///     what fails at the instance's use with its instantiation chain
///     (Compiler/Spec/Generics.md#instance-diagnostics), once per instance, as it does an unmet bound.
///
///     A record that writes a @copy or @move constructor has the category it
///     DECLARED, read off the copyable / movable rules above: @copy is COPY,
///     @move is MOVE, and a deleted one (either alone, or both) is
///     NON_TRANSFER, since a deleted copy suppresses the implicit move and a
///     deleted move deletes the implicit copy. It reads Unknown only when a
///     dependent component leaves a defaulted transfer open, and never when
///     the transfer is user-provided or it declared NON_TRANSFER: nothing a
///     field holds brings a deleted transfer back. A record that writes
///     neither has no category of its own to declare: C++ generates its
///     transfers from its bases and fields, so its category is the weakest
///     they allow, read off the folded facts exactly as an ADT's is
///     (_folded_category). So does an IMPORTED record that declares both
///     transfers `= default` (std::pair): C++ defines such a copy over a
///     move-only member as deleted and keeps the move. A class holding a move-only field is MOVE, and
///     one holding a std::mutex is NON_TRANSFER.
///
///     Facts are computed on demand and memoized per TU, keyed on the
///     representative, so a foreign or cross-TU record is asked once. A
///     record mid-computation that is reached again (a by-value cycle) reads
///     as trivial: TypeCycleCheck owns that diagnostic.
///
///   \par The virtual-destructor rule
///     A class with a non-trivial destructor whose base has no virtual
///     destructor is a leak waiting for a `delete` through the base pointer:
///     C++ runs only the base's destructor. Error at the derived class,
///     naming both. A destructor is virtual when declared `virtual`/
///     `override`, when clang says so on an imported one, or when any base
///     has one (C++ makes it virtual implicitly then).
///
///   \par Transfer-constructor shapes
///     C++ makes every constructor whose first parameter is the class itself
///     (every later one defaulted) a copy or move constructor, whatever it
///     was meant as. Kairo admits exactly two spellings of one:
///
///       @copy fn X(self, const other: Self)   C++ X(const X& other)
///       @copy fn X(self, other: Self)         C++ X(X& other)
///       @move fn X(self, other: Self)         C++ X(X&& other)
///
///     with `other` otherwise bare: no mode, no default, nothing after it,
///     and no `const` under `@move`. Anything else of that shape is an error
///     at the declaration. The accepted ones are STAMPED: `other` gets the
///     mode the marker means (`@copy` -> Inout, `@move` -> Move), so Speller
///     and MoveCheck read an ordinary parameter mode and never the marker.
///     The stamp lands after ExprTyper on purpose: X ranks a copy's argument
///     against the by-value view, which is what C++ overload resolution does
///     for `const X&` too, whereas an Inout parameter in X is a `T&` that
///     wants the call-site `&` and refuses a temporary.
///
///   \par Assignment
///     `op =` is never written (rule 2): it is derived from the transfer
///     constructor, and the derivation is decided here and written on the
///     record (assign_from, assign_form; Declarations.k AssignForm) for
///     InterfaceEmitter. A defaulted transfer, or none at all, assigns
///     member by member, so a part that cannot be assigned leaves none. A
///     deleted transfer leaves none. A transfer with a body destroys the old
///     value and builds the new one in place through that constructor,
///     which neither a polymorphic record takes (it may be a base
///     subobject, and the rebuild would leave the derived object with this
///     record's vptr) nor one that cannot be destroyed. `assignable` is
///     that verdict and `polymorphic` the vptr fact it reads; assigning a
///     record left with none is an error here (SC071E) rather than in
///     clang. A generic record whose parts leave a body's verdict open gets
///     it constrained per instance (AssignForm::Constrained).
///
///   \par Ownership
///     One instance per TU run, owned by Sema and published on
///     SemaContext::lifecycle. Readers reach it through lifecycle_of(sc), so
///     the memo is one table: a second instance would compute every fact
///     twice and could answer differently mid-run.
///
///   Phase: CHECK, after ExprTyper. MoveCheck and SemaDump read facts_of().
///   EvalIfLateFolding reads facts_of_type_concrete earlier, in the T stage
///   right after RedeclMerge: every canonical it reads exists by then.
///
///   \par Asked too early
///     A null type, or a record type with no decl, has no facts: it reads
///     Unknown, never the trivially-everything a builtin gets. A reader that
///     acts on the answer for a CONCRETE type (no generic parameter, not
///     inside a generic owner) asks facts_of_type_concrete, which ICEs naming
///     the reader when such a type's facts are still open: from T on they
///     are all definite, so an open one means the question came too early,
///     and a silent Yes would pick a different lowering, or a different
///     `eval if` branch, than C++ will. The exception is a part clang never
///     filled (an imported instance over an argument no set could spell):
///     no stage would close its facts, so the reader gets them open
///     (LifecycleFacts::unfilled_import).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/Support/Allocator.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_in_generic_owner,
    decl_is_ctor,
    decl_is_ctor_of,
    decl_is_imported,
    decl_is_instance,
    decl_layout,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    AllocFn,
    LangAttrs,
    LowerTargets,
    WellKnownType,
}
import AST::Mixin::FFILinkage::ForeignLayout
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AbiKind,
    AdtRole,
    AssignForm,
    ClassDecl,
    DestructiveFact,
    EnumDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    ImplicitTransfer,
    InterfaceDecl,
    ParamDecl,
    StorageClass,
    StructDecl,
    TransferKind,
    TypeAliasDecl,
    UnionDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    CallExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    OpaqueFFIType,
    PointerType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::type_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::AtomicType::atomic_size
import Sema::Check::MoveSourceScan::MoveSourceScan
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    holds_atomic,
}
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

pub enum LifecycleCategory derives u8 {
    Copy = 0,    ///< @copy, explicit or implicit; DEFAULT reads as this.
    Move,        ///< @move.
    NonTransfer, ///< a deleted transfer ctor (one or both): stack-only.
    Unknown,     ///< hangs on a generic parameter (see LifecycleTri).
}

/// One lifecycle fact. Unknown is not a third answer but the absence of one:
/// the pattern cannot say, an instance can (file header).
pub enum LifecycleTri derives u8 {
    No = 0,
    Yes,
    Unknown, ///< a dependent field, payload or base decides it.
}

/// A LifecycleTri as ClassDecl::destructive carries it.
pub fn destructive_fact(t: LifecycleTri) -> DestructiveFact {
    if t == LifecycleTri::Yes {
        return DestructiveFact::Yes
    }

    if t == LifecycleTri::Unknown {
        return DestructiveFact::Unknown
    }

    return DestructiveFact::No
}

pub fn lifecycle_tri(b: bool) -> LifecycleTri {
    return if (b) => (LifecycleTri::Yes) else => LifecycleTri::No
}

/// Every part has it. A definite No wins over an Unknown: `{ s: string,
/// v: T }` is not trivially copyable whatever T is.
pub fn lifecycle_and(a: LifecycleTri, b: LifecycleTri) -> LifecycleTri {
    if a == LifecycleTri::No || b == LifecycleTri::No {
        return LifecycleTri::No
    }

    if a == LifecycleTri::Unknown || b == LifecycleTri::Unknown {
        return LifecycleTri::Unknown
    }

    return LifecycleTri::Yes
}

/// Some part has it. A definite Yes wins over an Unknown.
pub fn lifecycle_or(a: LifecycleTri, b: LifecycleTri) -> LifecycleTri {
    if a == LifecycleTri::Yes || b == LifecycleTri::Yes {
        return LifecycleTri::Yes
    }

    if a == LifecycleTri::Unknown || b == LifecycleTri::Unknown {
        return LifecycleTri::Unknown
    }

    return LifecycleTri::No
}

pub fn lifecycle_not(a: LifecycleTri) -> LifecycleTri {
    if a == LifecycleTri::Yes {
        return LifecycleTri::No
    }

    if a == LifecycleTri::No {
        return LifecycleTri::Yes
    }

    return LifecycleTri::Unknown
}

/// Every fact below that a field, payload or base can decide is a
/// LifecycleTri. The bools are the record's own declarations, never unknown.
/// One writer for all of it: the fact computation in ClassLifecycle
/// (_compute, _compute_enum, facts_of_type, folded through _absorb). A `T?`
/// takes over only some facts of its value, one by one (facts_of_type,
/// NullableType): a new fact is decided there too.
pub class LifecycleFacts {
    pub var in_progress:        bool         = false
    pub var copyable:           LifecycleTri = LifecycleTri::Yes
    pub var movable:            LifecycleTri = LifecycleTri::Yes
    pub var trivially_copyable: LifecycleTri = LifecycleTri::Yes
    /// No copy, move or assignment of it runs a constructor or `op =`
    /// template in the place of the trivial member (file header).
    pub var plain_transfer:   LifecycleTri = LifecycleTri::Yes
    pub var trivial_dtor:     LifecycleTri = LifecycleTri::Yes
    pub var has_user_dtor:    bool         = false
    pub var virtual_dtor:     LifecycleTri = LifecycleTri::No
    pub var why_not_movable:  string       = ""
    pub var why_not_copyable: string       = ""
    /// Its bytes may be moved and the source abandoned (file header). The
    /// reason is a clause about the type: "it has a destructor".
    pub var relocatable:         LifecycleTri = LifecycleTri::Yes
    pub var why_not_relocatable: string       = ""
    /// The declaration behind the reason: the transfer constructor, the
    /// destructor, the virtual method, the field, or the class of the base.
    /// Null when no one declaration is (an imported record, a virtual base,
    /// a type that is no record).
    pub var not_relocatable_at: *Decl? = null
    /// A moved-from object of the type need not be destroyed (file header).
    /// No unless a record's own computation proves it: every other type's
    /// moved-from object is destroyed.
    pub var destructive: LifecycleTri = LifecycleTri::No
    /// Doc: Lifecycle Categories. DEFAULT (no transfer ctor written) is
    /// reported as the weakest its bases and fields allow, which is Copy
    /// whenever they all copy; the implicit-copy warning tells DEFAULT
    /// apart by reading `user_transfer` instead.
    pub var category:      LifecycleCategory = LifecycleCategory::Copy
    pub var user_transfer: bool              = false ///< wrote a @copy or @move ctor at all.
    /// Destruction work of this record's OWN: a user destructor, or a
    /// by-value field whose destructor is non-trivial. Bases deliberately do
    /// not contribute: a `delete` through a base pointer still runs the
    /// base's destructor, so the base's work is never the part that leaks.
    /// The virtual-destructor rule reads this, not `trivial_dtor`.
    pub var own_dtor_work: LifecycleTri = LifecycleTri::No
    /// Copying or moving a value runs a transfer constructor with a body: its
    /// own, or the one of a base, a by-value field or an element. Yes for an
    /// imported record clang does not call trivially copyable.
    pub var transfer_code: LifecycleTri = LifecycleTri::No
    /// Destroying a value runs an `op finally` with a body: its own, or the
    /// one of a base, a by-value field, a payload or an element. A string and
    /// a library container free their buffer, so they answer as their
    /// elements do; an imported type whose destructor is not trivial is a
    /// Yes. A `fn` value is a No: its type does not tell what it holds.
    pub var dtor_code: LifecycleTri = LifecycleTri::No
    /// No when the destructor is `= delete` here, on a base, or on a
    /// by-value field (an ADT: on any payload field), or, for an imported
    /// record, when clang's destructor is not public. A `T?`, an array, a
    /// tuple and a container hold their values and answer as those do.
    pub var destructible:         LifecycleTri = LifecycleTri::Yes
    pub var why_not_destructible: string       = ""
    /// The part of `destructible` the bases and by-value fields decide: a
    /// constructor destroys the parts it built when a later one fails, so
    /// a record with a No here cannot be constructed, whatever its own
    /// destructor is.
    pub var parts_destructible:         LifecycleTri = LifecycleTri::Yes
    pub var why_parts_not_destructible: string       = ""
    /// A vptr: a virtual method of its own (a pure one included), a virtual
    /// base, or a polymorphic base. Unknown under a dependent base.
    pub var polymorphic: LifecycleTri = LifecycleTri::No
    /// The derived `op =` exists (file header, Assignment). Folded over the
    /// parts by _absorb_assign, never by _absorb: an ADT rebuilds its
    /// payloads rather than assigning them.
    pub var assignable:         LifecycleTri = LifecycleTri::Yes
    pub var why_not_assignable: string       = ""
    /// No `op =` only because a transfer body would rebuild a polymorphic
    /// record in place. The one case where building a new value is the fix:
    /// a deleted transfer or an unassignable member has nothing to rebuild.
    pub var poly_rebuild: bool = false
    /// The `@deprecated` `@copy` constructor a copy of this type runs: its
    /// own, or, when the copy is memberwise, the one a base, a by-value
    /// field or an element brings (`deprecated_copy_via` names that part,
    /// and is empty for its own). Null when a copy runs none.
    pub var deprecated_copy:     *FunctionDecl? = null
    pub var deprecated_copy_via: string         = ""
    /// It or a part is an imported template's instance clang never filled
    /// (MemberLookup::ensure_filled failed: an argument had no spelling in
    /// any set, e.g. a Kairo record whose own file has errors). Its facts
    /// come from the pattern and stay open for good, so an open fact here
    /// is that failure's fallout, not a question asked before T.
    pub var unfilled_import: bool = false
    /// The size of the largest atomic a value stores, in itself or in a part
    /// at any depth, 0 for none: the alignment every value of the type needs.
    /// Of a record alone; an atomic itself is asked with atomic_size.
    pub var atomic_bytes: u64 = 0
    fn LifecycleFacts(self) { }

    /// A copy of every field; the strings are not copyable by assignment.
    pub fn copy(const self) -> LifecycleFacts {
        var o = LifecycleFacts()
        o.in_progress                = self.in_progress
        o.copyable                   = self.copyable
        o.movable                    = self.movable
        o.trivially_copyable         = self.trivially_copyable
        o.transfer_code              = self.transfer_code
        o.plain_transfer             = self.plain_transfer
        o.trivial_dtor               = self.trivial_dtor
        o.has_user_dtor              = self.has_user_dtor
        o.virtual_dtor               = self.virtual_dtor
        o.why_not_movable            = self.why_not_movable.copy()
        o.why_not_copyable           = self.why_not_copyable.copy()
        o.relocatable                = self.relocatable
        o.why_not_relocatable        = self.why_not_relocatable.copy()
        o.not_relocatable_at         = self.not_relocatable_at
        o.destructive                = self.destructive
        o.category                   = self.category
        o.user_transfer              = self.user_transfer
        o.own_dtor_work              = self.own_dtor_work
        o.dtor_code                  = self.dtor_code
        o.destructible               = self.destructible
        o.why_not_destructible       = self.why_not_destructible.copy()
        o.parts_destructible         = self.parts_destructible
        o.why_parts_not_destructible = self.why_parts_not_destructible.copy()
        o.polymorphic                = self.polymorphic
        o.assignable                 = self.assignable
        o.why_not_assignable         = self.why_not_assignable.copy()
        o.poly_rebuild               = self.poly_rebuild
        o.deprecated_copy            = self.deprecated_copy
        o.deprecated_copy_via        = self.deprecated_copy_via.copy()
        o.unfilled_import            = self.unfilled_import
        o.atomic_bytes               = self.atomic_bytes
        return o
    }
}

/// One of the five facts an ADT's special members are picked from
/// (trivial_dtor, trivially_copyable, destructible, copyable, movable) is
/// still Unknown. FeatureGateCheck rejects a non-generic ADT for which this
/// holds and EnumLayoutLowering ICEs on one, so both read this one
/// predicate: the gate then covers the ICE exactly. The category needs no
/// test of its own: with copyable and movable known it is decided.
pub fn lifecycle_open(f: *LifecycleFacts) -> bool {
    return f->trivial_dtor == LifecycleTri::Unknown
        || f->trivially_copyable == LifecycleTri::Unknown
        || f->destructible == LifecycleTri::Unknown
        || f->copyable == LifecycleTri::Unknown
        || f->movable == LifecycleTri::Unknown
}

/// One lifecycle rule an instance fails (ClassLifecycle::instance_failures),
/// as data: ConformanceChecking reports it, at the instance's use and with
/// its chain, which this file cannot (it is imported by that one).
pub class LifecycleFailure {
    pub var id:  DiagID = DiagID::SC001E
    pub var msg: string = ""
    /// Where a failure of the declaration itself is reported; an instance's
    /// is reported at its use.
    pub var at: SourceRange = SourceRange::invalid()
    /// Parallel: each note's code (I900N for a plain one), place, text.
    pub var note_ids: [DiagID]
    pub var note_at:  [SourceRange]
    pub var note_msg: [string]
    fn LifecycleFailure(self) { }

    fn add_note(self, id: DiagID, at: SourceRange, const msg: string) {
        self.note_ids.push(id)
        self.note_at.push(at)
        self.note_msg.push(msg.copy())
    }

    /// Writes every note on `b`, each labelled at its own place.
    fn put_notes(self, b: *DiagBuilder) {
        for var k: usize = 0; k < self.note_ids.size(); ++k {
            b->note(
                DiagCode(self.note_ids[k]),
                self.note_at[k].start,
                self.note_msg[k],
            )->child_first(self.note_at[k])
        }
    }
}

pub class ClassLifecycle derives RecursiveASTVisitor<ClassLifecycle> {
    pub var  sc:  *SemaContext = unset_ptr<SemaContext>()
    priv var _tu: TypeUtil
    /// The arguments of the instance whose facts _compute is computing, or
    /// null for a pattern or a non-generic record: what _through reads a
    /// field, payload or base type with. Saved and restored around every
    /// computation (facts_of), since computing one instance recurses into
    /// its components' own.
    priv var _sub: *Substitution? = null
    /// Facts live in _facts_arena, the map holds their address: facts_of
    /// hands out a *LifecycleFacts that _compute keeps writing while it
    /// recurses into bases and fields: each recursion inserts here, and a
    /// DenseMap rehash moves its values. Keyed by decl address, never a
    /// reserved key; never iterated.
    priv var _facts:       llvm::DenseMap<u64, *LifecycleFacts>
    priv var _facts_arena: llvm::SpecificBumpPtrAllocator<LifecycleFacts>
    pub var  n_checked:    usize                                          = 0
    pub var  n_errored:    usize                                          = 0
    /// Bases with no virtual destructor that a class with destructor work
    /// derives from, and the `destroy` calls met, both of this TU: a
    /// `destroy` of the base type is checked once the whole TU is walked,
    /// since a derived class may follow the call.
    priv var _plain_bases:   [*Decl?]
    priv var _destroy_calls: [*CallExpr]
    /// The function whose body the walk is in (ctor_own_field_write).
    priv var _fn: *FunctionDecl? = null

    /// Unwired. Exists for the by-value member Sema::lifecycle, which is
    /// assigned the wired form once the SemaContext it borrows sits at its
    /// final address.
    fn ClassLifecycle(self) { }

    fn ClassLifecycle(self, sc: *SemaContext) {
        self.bind(sc)
    }

    /// Wire an already-constructed instance to `sc`. The way an owner
    /// that holds this by value sets it up: _facts_arena cannot be
    /// assigned, so `x = ClassLifecycle(sc)` does not compile.
    fn bind(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    /// PRE: TypesResolved (canonicals exist; base types resolved).
    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
        self._check_destroy_calls()
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var *saved? = self._fn
        self._fn = n
        var *r = RecursiveASTVisitor<ClassLifecycle>::traverse_function_decl(
            self,
            n,
        )

        self._fn = saved
        return r
    }

    /// # destroy through a base

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if is_null_addr(n) || n->args.size() != 1 {
            return true
        }

        var *ni? = dyn_cast<NamedIdentExpr>(n->callee)
        if ni != &null && self._is_destroy(ni->resolved_decl) {
            self._destroy_calls.push(n)
        }

        return true
    }

    priv fn _is_destroy(self, d: *Decl?) -> bool {
        if d == &null || is_null_addr(self.sc->well_known) {
            return false
        }

        var *ld? = self.sc->well_known->get(WellKnownType::Destroy)
        if ld != &null && NameLookup::representative(d) == NameLookup::representative(ld) {
            return true
        }

        // `@destroy(in: A) p`: the same destruction through a named
        // allocator.
        var *lw? = self.sc->well_known->alloc_fn(AllocFn::DestroyWith)
        return lw != &null && NameLookup::representative(d) == NameLookup::representative(lw)
    }

    /// `@destroy p` with `p: *Base`, where Base has no virtual destructor
    /// and a class with destructor work derives from it: the derived part
    /// of whatever `p` points at is never destroyed. SC056E at the
    /// declaration covers a polymorphic base; this covers the others, which
    /// are only unsafe at a `destroy` of the base type.
    priv fn _check_destroy_calls(self) {
        for var i: usize = 0; i < self._destroy_calls.size(); ++i {
            var *c = self._destroy_calls[i]
            if is_null_addr(c->args[0]) {
                continue
            }

            var *bd? = self._tu.record_decl(self._tu.pointee(c->args[0]->type_))

            if bd == &null {
                continue
            }

            var *rep? = NameLookup::representative(bd)
            var hit   = false
            for var j: usize = 0; j < self._plain_bases.size(); ++j {
                if self._plain_bases[j] == rep {
                    hit = true
                }
            }

            if !hit {
                continue
            }

            var bn = self._tu.decl_name(bd)
            var b = self.sc->diag->report(
                DiagID::SC056E,
                c->range.start,
                f"'{bn}' has no virtual destructor and a class with a destructor derives from it; destroying a '*{bn}' would run only '{bn}''s destructor and leak the rest",
            )

            b.first(c->range)
            b.note(
                bd->range.start,
                f"declare 'virtual fn op finally(self)' in '{bn}', or destroy through a pointer to the most derived type",
            )->child_first(bd->range)
            b.emit()
            self.n_errored += 1
        }
    }

    /// # facts

    /// The facts for the entity `d` belongs to. Any record kind, any TU. An
    /// unfilled instance of an imported template is filled first (clang's
    /// facts); a concrete Kairo instance has its own, its pattern's members
    /// over its arguments (file header, Instances). Anything else unfilled
    /// reads its pattern.
    pub fn facts_of(self, d_in: *Decl?) -> *LifecycleFacts {
        var *d? = NameLookup::representative(d_in)
        MemberLookup::ensure_filled(self.sc, d)
        var inst:  *InstanceEntry? = null
        var *body?                 = d
        if MemberLookup::unfilled(d) {
            inst = self._concrete_instance(d)
            var *pat? = self.sc->body_of(d) // the selected partial spec's, if one was.
            if pat != &null {
                body = NameLookup::representative(pat)
                if inst == &null {
                    d = body
                }
            }
        }

        var key = ((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64)
        var it  = self._facts.find(key)
        if it != self._facts.end() {
            return it->second
        }

        var unsafe *f = self._facts_arena.Allocate(1)
        __builtin_construct_at<LifecycleFacts>(unsafe (f as unsafe *u8))
        // Published BEFORE _compute: its in_progress mark is how a cyclic
        // recursion back to `d` is caught.
        self._facts[key] = unsafe (f as *LifecycleFacts)
        var *saved? = self._sub
        self._sub = &null
        if inst != &null {
            var sub = Substitution(self.sc)
            sub.bind_from_record(
                self.sc->types->record(inst->decl, unsafe &inst->args),
            )

            self._sub = &sub
            self._compute(body, unsafe (f as *LifecycleFacts))
        } else {
            self._compute(d, unsafe (f as *LifecycleFacts))
            if MemberLookup::filled_by_clang(d) {
                self._imported_elements(d, unsafe (f as *LifecycleFacts))
            }
        }

        self._sub = saved
        // The emitter's copy of the answers (ClassDecl::destructive and
        // own_copy): Codegen reads no Sema state, and its trait and slots
        // must agree with every provider here.
        var own_copy = f->trivially_copyable == LifecycleTri::No
            || f->trivial_dtor == LifecycleTri::No
        if isa_and_present<ClassDecl>(d) {
            var *cd = cast<ClassDecl>(unwrap!(d))
            cd->destructive = destructive_fact(f->destructive)
            cd->own_copy    = own_copy
        } else if isa_and_present<StructDecl>(d) {
            cast<StructDecl>(unwrap!(d))->own_copy = own_copy
        }

        return unsafe (f as *LifecycleFacts)
    }

    /// An imported template's instance over an element that cannot be
    /// copied (GH#87). Clang's facts say `std::vector<Mv>` copies: its copy
    /// constructor is declared and not deleted, and only instantiating its
    /// body would find Mv's deleted one: a hard error in clang, never a
    /// fact Sema can read (phase A's stand-in for Mv copies; TypeExport).
    /// So the instance read COPY, every transfer of it stayed a copy, and
    /// the copy failed in clang. An instance (one clang does not call
    /// trivially copyable) that HOLDS a value it cannot copy is taken as not
    /// copyable either: the category falls to MOVE, and a transfer moves it.
    ///
    /// Holding is read off what the instance declares, never off a list of
    /// template names: a `value_type` member type that cannot be copied
    /// (the standard's container requirement: a container's copy copies
    /// each `value_type` element: vector, deque, list, map's
    /// `pair<const K, V>`, optional), or a field or base that cannot be.
    /// A template that only points at its argument declares neither
    /// (`shared_ptr<Mv>` / `weak_ptr<Mv>` hold an `element_type *` and a
    /// control block), so it keeps clang's COPY, as a trivially copyable
    /// one (a span, a reference_wrapper) does: copying it copies no Mv.
    priv fn _imported_elements(self, d: *Decl?, f: *LifecycleFacts) {
        if is_null_addr(self.sc->instances) || f->copyable != LifecycleTri::Yes {
            return
        }

        if f->trivially_copyable == LifecycleTri::Yes {
            return
        }

        var *e? = self.sc->instances->entry_of(d)
        if e == &null {
            return
        }

        var elem = false
        for var i: usize = 0; i < e->args.size(); ++i {
            var *a = e->args[i]
            if is_null_addr(a) || a->is_dependent() || a->is_instantiation_dependent() {
                continue
            }

            if self.facts_of_type(a).copyable == LifecycleTri::No {
                elem = true
                break
            }
        }

        if !elem {
            return
        }

        var held = self._held_uncopyable(d)
        if held.size() == 0 {
            return
        }

        f->copyable         = LifecycleTri::No
        f->why_not_copyable = held.copy()
        f->category         = self._folded_category(f)
        self._settle_non_transfer(f)
    }

    /// The part that keeps imported record `d`'s deleted copy from being
    /// generated, or "": a by-value field of a Kairo type (worded as the
    /// member fold words it), a type argument of the instance that cannot be copied
    /// (`tuple<Mv, i32>` holds it in a base the import does not keep), else
    /// what _held_uncopyable finds (an element type, a base).
    priv fn _imported_copy_reason(self, d: *Decl?) -> string {
        var fs = self._fields(d)
        for var i: usize = 0; i < fs.size(); ++i {
            var *fd = fs[i]
            if is_null_addr(fd)
                || fd->is_static()
                || fd->type_ == &null
                || unwrap!(fd->type_)->canonical == &null {
                continue
            }

            if unwrap!(unwrap!(fd->type_)->canonical)->is_dependent() {
                continue
            }

            // A library-internal member (`tuple::__base_`) names nothing
            // the user wrote: those are left to the steps below.
            var *fr? = self._tu.record_decl(canon_unqual(unwrap!(fd->type_)->canonical))

            if fr != &null && decl_is_imported(fr) {
                continue
            }

            if self.facts_of_type(unwrap!(fd->type_)->canonical).copyable == LifecycleTri::No {
                return f"its field '{self.sc->ctx->get_spelling(fd->name)}' is not copyable"
            }
        }

        var *e? = if (!is_null_addr(self.sc->instances)) => (self.sc->instances->entry_of(
                      d,
                  ))
                  else => &null
        if e != &null {
            for var i: usize = 0; i < e->args.size(); ++i {
                var *a = e->args[i]
                if is_null_addr(a) || a->is_dependent() || a->is_instantiation_dependent() {
                    continue
                }

                if self.facts_of_type(a).copyable == LifecycleTri::No {
                    return f"its type argument '{self._tu.str(canon_unqual(a))}' is not copyable"
                }
            }
        }

        return self._held_uncopyable(d)
    }

    /// Why imported instance `d` holds a value it cannot copy (see
    /// _imported_elements), or "" when it declares none.
    priv fn _held_uncopyable(self, d: *Decl?) -> string {
        var *dc? = NameLookup::context_of(d)
        if dc != &null {
            var vt = "value_type"
            var im = self.sc->imm_table()->find_ident(vt)
            var r  = self.sc->lookup.in_context(dc, DeclName::ident(im), vt)
            if r.found() && unwrap!(r.cell)->size() == 1 && isa_and_present<TypeAliasDecl>(unwrap!(r.cell)->get(0)) {
                var *a? = cast<TypeAliasDecl>(unwrap!(r.cell->get(0)))->aliased
                if a != &null
                    && !a->is_dependent()
                    && self.facts_of_type(a).copyable == LifecycleTri::No {
                    return f"its element type '{self._tu.str(canon_unqual(a))}' is not copyable"
                }
            }
        }

        var fs = self._fields(d)
        for var i: usize = 0; i < fs.size(); ++i {
            var *fd = fs[i]
            if is_null_addr(fd) || fd->is_static() || fd->type_ == &null || unwrap!(fd->type_)->is_dependent() {
                continue
            }

            if self.facts_of_type(fd->type_).copyable == LifecycleTri::No {
                return f"its field of type '{self._tu.str(canon_unqual(fd->type_))}' is not copyable"
            }
        }

        if isa_and_present<ClassDecl>(d) {
            var *c = cast<ClassDecl>(unwrap!(d))
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *be = c->derives_list.get(i)
                if is_null_addr(be) || is_null_addr(be->base) || be->base->canonical == &null {
                    continue
                }

                var *bt? = be->base->canonical
                if unwrap!(bt)->is_dependent() {
                    continue
                }

                if self.facts_of_type(bt).copyable == LifecycleTri::No {
                    return f"its base '{self._tu.str(canon_unqual(bt))}' is not copyable"
                }
            }
        }

        return ""
    }

    /// Drop every memoized fact. EvalIfLateFolding calls it after a round
    /// that changed a record's member set: a fact computed before it (of a
    /// record holding the folded one by value) describes members the record
    /// does not have. The arena keeps the old values; nothing holds one
    /// across a round, the late fold reads facts by value.
    fn forget_facts(self) {
        self._facts.clear()
    }

    /// `d`'s registry entry when it is an instance of a KAIRO generic at
    /// concrete arguments: the one kind of record whose facts are its own
    /// but computed from another's members. Null for an imported template's
    /// (clang's facts) and for anything still dependent.
    priv fn _concrete_instance(self, d: *Decl?) -> *InstanceEntry? {
        if d == &null || !decl_is_instance(d) || is_null_addr(self.sc->instances) {
            return &null
        }

        var *e? = self.sc->instances->entry_of(d)
        if e == &null || e->primary == &null || decl_is_imported(e->primary) {
            return &null
        }

        for var i: usize = 0; i < e->args.size(); ++i {
            var *a = e->args[i]
            if is_null_addr(a) || a->is_dependent() || a->is_instantiation_dependent() {
                return &null
            }
        }

        return e
    }

    /// `t` as the instance being computed sees it (`T` of `Opt<Mv>` is Mv),
    /// or `t` itself: outside an instance, or where a substitution does not
    /// go through, in which case the component stays Unknown, as the
    /// pattern's is.
    priv fn _through(self, t: *Type?) -> *Type? {
        if t == &null || self._sub == &null {
            return t
        }

        if !t->is_dependent() && !t->is_instantiation_dependent() {
            return t
        }

        var *s? = self._sub->substitute(t)
        return if (s != &null) => (s) else => t
    }

    /// Facts for a canonical TYPE: a record's are its decl's; an array, a
    /// tuple and a `T?` that is no pointer have those of what they hold;
    /// everything else is trivially everything, except the library
    /// containers, which are movable, copyable and non-trivially destroyed,
    /// and a by-value type that depends on a generic parameter, which is
    /// Unknown throughout.
    pub fn facts_of_type(self, t_in: *Type?) -> LifecycleFacts {
        var out = LifecycleFacts()
        // No type is no answer (file header, Asked too early): Yes here would
        // make a question asked before T a silent "trivially everything".
        if t_in == &null {
            return self._unknown_facts()
        }

        var *t? = canon_unqual(t_in)

        // The OWNING library containers, restated against the lang records
        // they canonicalize to since the container migration. Lib/builtin
        // declares their layout but no destructor (bodies live in std), so
        // the RecordType arm below reads them off its decl as trivially
        // destructible, and a class holding a `[i32]` would silently lose its
        // non-trivial destructor, taking the virtual-destructor diagnostic
        // with it.
        //
        // Slice is deliberately absent: it is a non-owning ptr+len view, and
        // it IS trivial in both senses.
        //
        // The two-word library's four declare their transfer constructor
        // and destructor, so their facts are read off the declaration like
        // any record's: they are MOVE types there.
        if !self._tu.sc->well_known->two_word()
            && (self._tu.is_vector_like(t)
                || self._tu.is_map_like(t)
                || self._tu.is_set_like(t)
                || self._tu.is_string(t)) {
            out.trivially_copyable = LifecycleTri::No
            out.transfer_code      = LifecycleTri::Yes
            out.trivial_dtor       = LifecycleTri::No
            // The one fact read off the declaration: the container says
            // itself whether its bytes may be moved.
            var *cd? = self._tu.record_decl(t)
            if cd == &null || !AttrFacts::is_relocatable(self._pattern(cd)) {
                self._not_relocatable(
                    &out,
                    "it has a destructor and is not marked '@relocatable'",
                )
            }

            self._held_deprecated_copy(unwrap!(t), &out)
            self._held_destructible(unwrap!(t), &out)
            return out
        }

        // A tuple is its arity's record, but its facts are its ELEMENTS'
        // folded: the record is a lang item whose fields are typed by its
        // parameters, and its element types are the tuple's own, packs
        // included, so the fold needs no instance entry to read them from.
        if self._tu.is_tuple(t) {
            var elems = self._tu.tuple_elems(t)
            for var i: usize = 0; i < elems.size(); ++i {
                var ef = self.facts_of_type(elems[i])
                self._absorb(&out, &ef, f"element {i}", &null)
                self._absorb_assign(&out, &ef, f"element {i}")
            }

            // The record declares no transfer, so its category is the
            // weakest its elements allow, as a user record's fold is:
            // `(Mv, i32)` is MOVE and `var u = t` moves it.
            out.category = self._folded_category(&out)
            self._settle_non_transfer(&out)
            return out
        }

        match unwrap!(t)->kind {
            case TypeKind::RecordType {
                var *d? = cast<RecordType>(unwrap!(t))->decl
                if d == &null { // nothing to ask (Asked too early).
                    return self._unknown_facts()
                }

                // An imported template over a generic parameter
                // (`cxx::std::vector<T>`): clang's facts are the template's,
                // not an instance's, and the instance's argument decides
                // whether it copies (_imported_elements), so each instance
                // is asked.
                if unwrap!(t)->is_dependent() && decl_is_imported(d) {
                    return self._unknown_facts()
                }

                var rf = self.facts_of(d)->copy()
                rf.unfilled_import = rf.unfilled_import || self._unfilled_import(d)
                self._held_destructible(unwrap!(t), &rf)
                return rf
            } case TypeKind::FixedArrayType {
                return self.facts_of_type(cast<FixedArrayType>(unwrap!(t))->element)
            } case TypeKind::VectorType {
                out.trivially_copyable = LifecycleTri::No
                out.trivial_dtor       = LifecycleTri::No
                out.dtor_code          = LifecycleTri::Yes
                self._not_relocatable(
                    &out,
                    "it has a destructor and is not marked '@relocatable'",
                )

                return out
            } case TypeKind::MapType {
                out.trivially_copyable = LifecycleTri::No
                out.trivial_dtor       = LifecycleTri::No
                out.dtor_code          = LifecycleTri::Yes
                self._not_relocatable(
                    &out,
                    "it has a destructor and is not marked '@relocatable'",
                )

                return out
            } case TypeKind::SetType {
                out.trivially_copyable = LifecycleTri::No
                out.trivial_dtor       = LifecycleTri::No
                out.dtor_code          = LifecycleTri::Yes
                self._not_relocatable(
                    &out,
                    "it has a destructor and is not marked '@relocatable'",
                )

                return out
            } case TypeKind::OpaqueFFIType {
                // the under-aligned vector record is the vector's bytes
                if LowerTargets::is_under_aligned_vec(cast<OpaqueFFIType>(unwrap!(t))->text()) {
                    return out
                }

                out.trivially_copyable = LifecycleTri::No
                out.trivial_dtor       = LifecycleTri::No
                out.dtor_code          = LifecycleTri::Yes
                self._not_relocatable(
                    &out,
                    "it has a destructor and is not marked '@relocatable'",
                )

                return out
            }

            // An address, whatever it addresses: `*T` is as trivial as `*i32`,
            // and asking T would make every generic node type unknown.
            case TypeKind::PointerType {
                return out
            }

            // A `fn` value may own a capturing closure, which it copies and
            // frees with itself (Speller: `::__kairo_fn`), so it is not the
            // bits of an address: a record holding one is not trivial. A
            // raw `unsafe fn` is the address alone.
            case TypeKind::FunctionPointerType {
                if cast<FunctionPointerType>(unwrap!(t))->is_unprototyped
                    || cast<FunctionPointerType>(unwrap!(t))->is_raw {
                    return out
                }

                out.trivially_copyable = LifecycleTri::No
                out.trivial_dtor       = LifecycleTri::No
                self._not_relocatable(
                    &out,
                    "a 'fn' value owns the closure it holds",
                )

                return out
            } case TypeKind::CXXLValueRefType {
                return out
            } case TypeKind::CXXRValueRefType {
                return out
            } case TypeKind::NullableType {
                var *inner = cast<NullableType>(unwrap!(t))->inner
                if !is_null_addr(inner) && isa_and_present<PointerType>(canon_unqual(inner)) {
                    return out
                }

                if unwrap!(t)->is_dependent() || unwrap!(t)->is_instantiation_dependent() {
                    return self._unknown_facts()
                }

                // A `T?` that is no pointer is a record with constructors
                // and a destructor of its own, defaulted only over a trivial
                // T: a relocatable T does not make it relocatable.
                var vf = self.facts_of_type(inner)
                out.relocatable = lifecycle_and(
                    vf.trivially_copyable,
                    vf.trivial_dtor,
                )

                if out.relocatable == LifecycleTri::No {
                    out.why_not_relocatable = "a nullable value is relocatable only when the value is trivially copyable and trivially destroyed"
                }

                // It holds the value: it copies, moves and is destroyed as
                // the value is. `op =` rebuilds it through that transfer, as
                // an ADT's does, but `unwrap!(x) = v` assigns the value alone.
                out.in_progress          = vf.in_progress
                out.copyable             = vf.copyable
                out.why_not_copyable     = vf.why_not_copyable.copy()
                out.movable              = vf.movable
                out.why_not_movable      = vf.why_not_movable.copy()
                out.category             = self._folded_category(&vf)
                out.trivially_copyable   = vf.trivially_copyable
                out.transfer_code        = vf.transfer_code
                out.plain_transfer       = vf.plain_transfer
                out.trivial_dtor         = vf.trivial_dtor
                out.dtor_code            = vf.dtor_code
                out.destructible         = vf.destructible
                out.why_not_destructible = vf.why_not_destructible.copy()
                out.atomic_bytes         = vf.atomic_bytes
                out.assignable           = lifecycle_or(vf.copyable, vf.movable)
                out.unfilled_import      = vf.unfilled_import
                if out.assignable == LifecycleTri::No {
                    out.why_not_assignable = "it can be neither copied nor moved"
                }

                self._held_deprecated_copy(unwrap!(t), &out)
                return out
            } default {
                // A generic parameter, or a type built from one by value.
                if unwrap!(t)->is_dependent() || unwrap!(t)->is_instantiation_dependent() {
                    return self._unknown_facts()
                }

                return out // builtins.
            }
        }
    }

    /// A library container (`[T]`, `{T}`, `{K: V}`) destroys the elements it
    /// holds: one whose element cannot be destroyed cannot be either, and the
    /// code its destruction runs is theirs. Only a definite No of
    /// `destructible` folds in; the container's other facts do not ask the
    /// element, and an open element leaves them as they are. An element whose
    /// own facts are still being computed (`class N { kids: [N] }`) leaves
    /// `dtor_code` open. A string holds bytes.
    priv fn _held_destructible(self, t: *Type, out: *LifecycleFacts) {
        if self._tu.is_string(t) {
            out->dtor_code = LifecycleTri::No
            return
        }

        if !self._tu.is_vector_like(t) && !self._tu.is_map_like(t) && !self._tu.is_set_like(t) {
            return
        }

        var held: [*Type?]
        var k:    *Type?   = null
        var v:    *Type?   = null
        if self._tu.map_key_value(t, &k, &v) {
            held.push(k)
            held.push(v)
        } else {
            held.push(self._tu.container_elem(t))
        }

        out->dtor_code = LifecycleTri::No
        for var i: usize = 0; i < held.size(); ++i {
            // No type is an open fact (facts_of_type), which decides nothing here.
            var ef = self.facts_of_type(held[i])
            out->dtor_code = lifecycle_or(
                out->dtor_code,
                if (ef.in_progress) => (LifecycleTri::Unknown) else => (ef.dtor_code),
            )

            if ef.destructible == LifecycleTri::No && out->destructible != LifecycleTri::No {
                out->destructible = LifecycleTri::No
                out->why_not_destructible = f"its element type '{self._tu.str(held[i])}' cannot be destroyed"
            }
        }
    }

    /// The facts of a by-value type that depends on a generic parameter: all
    /// of them are the instance's to decide.
    priv fn _unknown_facts(self) -> LifecycleFacts {
        var out = LifecycleFacts()
        out.copyable           = LifecycleTri::Unknown
        out.movable            = LifecycleTri::Unknown
        out.trivially_copyable = LifecycleTri::Unknown
        out.plain_transfer     = LifecycleTri::Unknown
        out.trivial_dtor       = LifecycleTri::Unknown
        out.destructible       = LifecycleTri::Unknown
        out.parts_destructible = LifecycleTri::Unknown
        out.own_dtor_work      = LifecycleTri::Unknown
        out.dtor_code          = LifecycleTri::Unknown
        out.virtual_dtor       = LifecycleTri::Unknown
        out.polymorphic        = LifecycleTri::Unknown
        out.assignable         = LifecycleTri::Unknown
        out.relocatable        = LifecycleTri::Unknown
        out.destructive        = LifecycleTri::Unknown
        out.category           = LifecycleCategory::Unknown
        return out
    }

    /// `d` is an imported template's instance whose fill failed. Asked of
    /// the decl, never stored in facts_of's memo: an unfilled shell is
    /// memoized under its pattern's key, which other shells share.
    priv fn _unfilled_import(self, d: *Decl?) -> bool {
        var *r? = NameLookup::representative(d)
        return MemberLookup::filled_by_clang(r) && MemberLookup::unfilled(r)
    }

    priv fn _not_relocatable(self, f: *LifecycleFacts, const why: string) {
        f->relocatable         = LifecycleTri::No
        f->why_not_relocatable = why.copy()
    }

    /// The declaration `d`'s attributes are written on: an instance's are
    /// its pattern's.
    priv fn _pattern(self, d: *Decl) -> *Decl? {
        var *pat? = self.sc->body_of(d)
        return if (pat != &null) => (NameLookup::representative(pat)) else => d
    }

    /// Destroying a `t` runs a destructor.
    pub fn drops(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        return c != &null && self.facts_of_type(c).trivial_dtor == LifecycleTri::No
    }

    /// facts_of_type for a reader that acts on the answer (file header,
    /// Asked too early). For a CONCRETE `t` every fact is definite from T
    /// on, so an open one is an ICE naming `caller` rather than a guess.
    /// A dependent type, a record inside a generic owner (a non-generic
    /// ADT nested in a generic class), and a type holding an imported
    /// instance clang never filled (LifecycleFacts::unfilled_import) are
    /// open legitimately and come back as they are.
    pub fn facts_of_type_concrete(self, t: *Type?, const caller: string) -> LifecycleFacts {
        var f = self.facts_of_type(t)
        if !lifecycle_open(&f) || f.unfilled_import {
            return f
        }

        if t != &null {
            var *c? = canon_unqual(t)
            if c != &null && (c->is_dependent() || c->is_instantiation_dependent()) {
                return f
            }

            // A `T?` answers as its `T`.
            var *d? = self._tu.record_decl(self._tu.strip_nullables(c))
            if d != &null && decl_in_generic_owner(d) {
                return f
            }
        }

        if true {
            kairo::std::ice_fail(
                f"{caller}: the lifecycle facts of a concrete type are still open; they were asked before T resolved its parts",
            )
        }

        return f
    }

    /// Fold a component's facts into its owner's. A reason is recorded only
    /// for a definite No, and only the first: an Unknown has no reason yet.
    /// `at` declares the component, when a declaration does.
    priv fn _absorb(self, f: *LifecycleFacts, c: *LifecycleFacts, const what: string, at: *Decl?) {
        f->trivially_copyable = lifecycle_and(
            f->trivially_copyable,
            c->trivially_copyable,
        )

        f->transfer_code  = lifecycle_or(f->transfer_code, c->transfer_code)
        f->plain_transfer = lifecycle_and(f->plain_transfer, c->plain_transfer)
        f->trivial_dtor   = lifecycle_and(f->trivial_dtor, c->trivial_dtor)
        f->dtor_code      = lifecycle_or(f->dtor_code, c->dtor_code)
        var ds = lifecycle_and(f->destructible, c->destructible)
        if ds == LifecycleTri::No && f->destructible != LifecycleTri::No {
            f->why_not_destructible = f"{what} cannot be destroyed"
        }

        f->destructible = ds
        var ps = lifecycle_and(f->parts_destructible, c->destructible)
        if ps == LifecycleTri::No && f->parts_destructible != LifecycleTri::No {
            f->why_parts_not_destructible = f"{what} cannot be destroyed"
        }

        f->parts_destructible = ps
        var cp = lifecycle_and(f->copyable, c->copyable)
        if cp == LifecycleTri::No && f->copyable != LifecycleTri::No {
            f->why_not_copyable = f"{what} is not copyable"
        }

        f->copyable = cp
        var mv = lifecycle_and(f->movable, c->movable)
        if mv == LifecycleTri::No && f->movable != LifecycleTri::No {
            f->why_not_movable = f"{what} is not movable"
        }

        f->movable = mv
        var rl = lifecycle_and(f->relocatable, c->relocatable)
        if rl == LifecycleTri::No && f->relocatable != LifecycleTri::No {
            f->why_not_relocatable = f"{what} is not relocatable"
            f->not_relocatable_at  = at
        }

        f->relocatable     = rl
        f->unfilled_import = f->unfilled_import || c->unfilled_import
        self._store_atomic(f, c->atomic_bytes)
        if f->deprecated_copy == &null && c->deprecated_copy != &null {
            f->deprecated_copy     = c->deprecated_copy
            f->deprecated_copy_via = what.copy()
        }
    }

    /// `f`'s type stores an atomic of `bytes` in a part.
    priv fn _store_atomic(self, f: *LifecycleFacts, bytes: u64) {
        if bytes > f->atomic_bytes {
            f->atomic_bytes = bytes
        }
    }

    /// `f`'s record has an atomic field (`why` names it): no copy, no
    /// assignment, and no move by copying its bytes.
    priv fn _atomic_field(self, f: *LifecycleFacts, const why: string) {
        f->trivially_copyable = LifecycleTri::No
        if f->copyable != LifecycleTri::No {
            f->copyable         = LifecycleTri::No
            f->why_not_copyable = why.copy()
        }

        if f->assignable != LifecycleTri::No {
            f->assignable         = LifecycleTri::No
            f->why_not_assignable = why.copy()
        }

        if f->relocatable != LifecycleTri::No {
            self._not_relocatable(f, why)
        }
    }

    /// The parts a library container or a nullable copies with itself: its
    /// own `@copy` when that is deprecated, else the first type argument
    /// (or the nullable's value) whose copy is.
    priv fn _held_deprecated_copy(self, t: *Type, out: *LifecycleFacts) {
        if t->kind == TypeKind::NullableType {
            var *inner = cast<NullableType>(t)->inner
            if is_null_addr(inner) || inner->is_dependent() || inner->is_instantiation_dependent() {
                return
            }

            var nf = self.facts_of_type(inner)
            if nf.deprecated_copy != &null {
                out->deprecated_copy     = nf.deprecated_copy
                out->deprecated_copy_via = "its value"
            }

            return
        }

        var *d? = self._tu.record_decl(t)
        if d == &null {
            return
        }

        var *pd? = self._tu.pattern_of(d)
        var ms   = self._methods(if (pd != &null) => (pd) else => d)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if !is_null_addr(m)
                && m->transfer == TransferKind::Copy
                && AttrFacts::find(m, LangAttrs::deprecated()) != &null {
                out->deprecated_copy = m
                return
            }
        }

        if is_null_addr(self.sc->instances) {
            return
        }

        var *e? = self.sc->instances->entry_of(d)
        if e == &null {
            return
        }

        for var i: usize = 0; i < e->args.size(); ++i {
            var *a = e->args[i]
            if is_null_addr(a) || a->is_dependent() || a->is_instantiation_dependent() {
                continue
            }

            var af = self.facts_of_type(a)
            if af.deprecated_copy != &null {
                out->deprecated_copy     = af.deprecated_copy
                out->deprecated_copy_via = f"its element type '{self._tu.str(canon_unqual(a))}'"
                return
            }
        }
    }

    priv fn _compute(self, d: *Decl?, f: *LifecycleFacts) {
        if isa_and_present<EnumDecl>(d) {
            self._compute_enum(cast<EnumDecl>(unwrap!(d)), f)
            return
        }

        f->in_progress = true

        var user_copy        = false
        var user_move        = false
        var copy_deleted     = false
        var copy_written     = false // deleted by `= delete` in a header, not by C++ (FFILinkage::ffi_deleted).
        var move_deleted     = false
        var copy_provided    = false
        var move_provided    = false
        var user_dtor        = false
        var dtor_deleted     = false
        var dtor_provided    = false
        var dtor_virtual     = false
        var polymorphic      = false
        var generic_transfer = false // a generic constructor.
        // The declarations a relocatable record does not have, for
        // LifecycleFacts::not_relocatable_at.
        var at_deleted:     *FunctionDecl? = null
        var at_transfer:    *FunctionDecl? = null
        var at_dtor:        *FunctionDecl? = null
        var at_virtual:     *FunctionDecl? = null
        var own_deprecated: *FunctionDecl? = null
        // Every base and by-value field is trivially destroyed or
        // destructive (file header, destructive).
        var parts_destructive = LifecycleTri::Yes

        var methods = self._methods(d)
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) {
                continue
            }

            // A pure `= virtual` one too: InterfaceEmitter declares it
            // `virtual`, so the class has a vptr all the same.
            if m->abi == AbiKind::Virtual
                || m->abi == AbiKind::Override
                || m->ffi_virtual
                || m->body_kind == FnBodyKind::Virtual {
                polymorphic = true
                at_virtual  = m
            }

            generic_transfer = generic_transfer
                || m->generic_params.size() > 0 && decl_is_ctor_of(m, d)

            // Provided: neither `= default` nor `= delete`. A body-less
            // declaration counts (an out-of-line definition, or an
            // imported ctor clang did not default), since the user wrote it.
            var provided = m->body_kind != FnBodyKind::Default && m->body_kind != FnBodyKind::Delete
            if m->transfer != TransferKind::NotTransfer {
                if m->body_kind == FnBodyKind::Delete {
                    at_deleted = m
                } else if provided {
                    at_transfer = m
                }
            }

            if m->transfer == TransferKind::Copy {
                user_copy = true
                if AttrFacts::find(m, LangAttrs::deprecated()) != &null {
                    own_deprecated = m
                }

                if m->body_kind == FnBodyKind::Delete {
                    copy_deleted = true
                    copy_written = copy_written || m->ffi_deleted
                }

                if provided {
                    copy_provided = true
                }
            }

            if m->transfer == TransferKind::Move {
                user_move = true
                if m->body_kind == FnBodyKind::Delete {
                    move_deleted = true
                }

                if provided {
                    move_provided = true
                }
            }

            if self._is_dtor(m) {
                user_dtor = true
                at_dtor   = m
                if m->body_kind == FnBodyKind::Delete {
                    dtor_deleted = true
                }

                if provided {
                    dtor_provided = true
                }

                if m->abi == AbiKind::Virtual || m->abi == AbiKind::Override || m->ffi_virtual {
                    dtor_virtual = true
                }
            }
        }

        // C++ rules, since that is what the record lowers under.
        var copyable = !copy_deleted && (user_copy || !user_move)
        var movable  = !move_deleted && (user_move || copyable)
        f->copyable      = lifecycle_tri(copyable)
        f->movable       = lifecycle_tri(movable)
        f->user_transfer = user_copy || user_move
        // The declared category is whatever those two bits leave, not which
        // marker was written: a lone `@copy = delete` suppresses the implicit
        // move and a lone `@move = delete` deletes the implicit copy, so
        // either one alone is NON_TRANSFER, the same as both.
        if copyable {
            f->category = LifecycleCategory::Copy
        } else if movable {
            f->category = LifecycleCategory::Move
        } else {
            f->category = LifecycleCategory::NonTransfer
        }

        f->has_user_dtor = user_dtor
        // A defaulted destructor only runs the fields', which the field loop
        // below folds in; it does no work of its own.
        f->own_dtor_work = lifecycle_tri(dtor_provided)
        f->dtor_code     = lifecycle_tri(dtor_provided)
        f->destructible  = lifecycle_tri(!dtor_deleted)
        f->virtual_dtor  = lifecycle_tri(dtor_virtual)
        if dtor_deleted {
            f->why_not_destructible = "its destructor is deleted"
        }

        if !copyable {
            f->why_not_copyable = if (copy_deleted) => ("its copy constructor is deleted")
                                  else => "it declares a move constructor and no copy constructor"
        }

        if !movable {
            f->why_not_movable = if (move_deleted) => ("its move constructor is deleted")
                                 else => f"it declares no move constructor and {f->why_not_copyable}"
        }

        // A transfer the user wrote a body for does whatever that body does,
        // so no base or field can take it away: a hand-written @copy over a
        // std::mutex builds a fresh mutex and copies, and a copy is a valid
        // move. Only a defaulted transfer, or one C++ generates because none
        // was declared, is memberwise and asks the components.
        var copy_pinned = copyable && copy_provided
        var move_pinned = movable && (move_provided || copy_provided)

        // clang's triviality bits for an imported record; ours otherwise.
        // Ours are C++'s for a member defaulted on its first declaration: it
        // is trivial when every base and field is, so `= default` decides
        // nothing here and the folding below does. A body (or a body-less
        // out-of-line declaration) is never trivial, and neither is a virtual
        // destructor. A deleted transfer leaves no transfer to be trivial:
        // the derived `op =` is deleted with it, and a deleted destructor
        // makes nothing trivially copyable or destroyed.
        var *lay? = decl_layout(d)
        if lay != &null && lay->known {
            f->trivially_copyable = lifecycle_tri(lay->trivially_copyable)
            f->transfer_code      = lifecycle_not(f->trivially_copyable)
            f->plain_transfer     = lifecycle_tri(lay->plain_transfer)
            f->trivial_dtor       = lifecycle_tri(lay->trivial_dtor)
            f->dtor_code          = lifecycle_not(f->trivial_dtor)
        } else {
            f->plain_transfer = lifecycle_tri(!generic_transfer)
            f->transfer_code  = lifecycle_tri(copy_provided || move_provided)
            var dtor_trivial = !dtor_provided && !dtor_deleted && !dtor_virtual
            f->trivially_copyable = lifecycle_tri(
                !copy_provided && !move_provided && !copy_deleted && !move_deleted && dtor_trivial,
            )

            f->trivial_dtor = lifecycle_tri(dtor_trivial)
            if copy_deleted || move_deleted {
                self._not_relocatable(
                    f,
                    "it has a deleted transfer constructor",
                )

                f->not_relocatable_at = at_deleted
            } else if copy_provided || move_provided {
                self._not_relocatable(
                    f,
                    "it has a transfer constructor with a body and is not marked '@relocatable'",
                )

                f->not_relocatable_at = at_transfer
            } else if !dtor_trivial {
                self._not_relocatable(
                    f,
                    "it has a destructor and is not marked '@relocatable'",
                )

                f->not_relocatable_at = at_dtor
            }
        }

        // A vptr (a virtual method of its own) or a virtual-base offset
        // makes every copy rewrite part of the object instead of copying its
        // bytes, so a polymorphic record is not trivially copyable however
        // its transfers are declared. A base that is itself polymorphic
        // reaches here through the base fold below. Clang's bit already says
        // so for an imported record; asking again is the same answer. An
        // interface edge adds nothing: a virtual interface dispatches through
        // a witness table built outside the object, not a vptr inside it.
        // The destructor is untouched: only a virtual one is non-trivial,
        // and dtor_virtual already decided that above.
        if isa_and_present<ClassDecl>(d) {
            var *c = cast<ClassDecl>(unwrap!(d))
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *e   = c->derives_list.get(i)
                var *bd? = self._base_decl(e->base)
                if bd != &null && isa<InterfaceDecl>(bd) {
                    continue
                }

                if e->is_virtual {
                    polymorphic = true
                }
            }
        }

        if polymorphic {
            f->trivially_copyable = LifecycleTri::No
            if f->relocatable != LifecycleTri::No {
                self._not_relocatable(f, "it is polymorphic")
                f->not_relocatable_at = at_virtual
            }
        }

        f->polymorphic = lifecycle_tri(polymorphic)

        // Bases.
        if isa_and_present<ClassDecl>(d) {
            var *c = cast<ClassDecl>(unwrap!(d))
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *e   = c->derives_list.get(i)
                var *bd? = self._base_decl(e->base)
                if bd == &null {
                    // `derives T`: no decl to ask, and everything the base
                    // would fold in is the instance's.
                    if self._dependent_base(e->base) {
                        var uf = self._unknown_facts()
                        f->virtual_dtor = lifecycle_or(
                            f->virtual_dtor,
                            uf.virtual_dtor,
                        )

                        f->polymorphic = lifecycle_or(
                            f->polymorphic,
                            uf.polymorphic,
                        )

                        self._absorb(f, &uf, "its base", &null)
                        self._absorb_assign(f, &uf, "its base")
                        parts_destructive = lifecycle_and(
                            parts_destructive,
                            LifecycleTri::Unknown,
                        )
                    }

                    continue
                }

                if isa<InterfaceDecl>(bd) {
                    continue
                }

                var *bf = self.facts_of(bd)
                if bf->in_progress { // a cycle; TypeCycleCheck's.
                    continue
                }

                f->virtual_dtor = lifecycle_or(
                    f->virtual_dtor,
                    bf->virtual_dtor,
                )

                f->polymorphic = lifecycle_or(f->polymorphic, bf->polymorphic)
                parts_destructive = lifecycle_and(
                    parts_destructive,
                    lifecycle_or(bf->trivial_dtor, bf->destructive),
                )

                // A derived class's transfers and destructor may call an
                // imported base's protected ones: only a missing, deleted or
                // private one stops them.
                var *blay? = decl_layout(bd)
                var bc     = bf->copy()
                bc.unfilled_import = bc.unfilled_import || self._unfilled_import(bd)
                if blay != &null && blay->known {
                    self._protected_reachable(&bc, unwrap!(blay))
                }

                self._absorb(f, &bc, f"its base '{self._tu.decl_name(bd)}'", bd)
                if blay == &null || !blay->known || blay->no_assign {
                    self._absorb_assign(
                        f,
                        bf,
                        f"its base '{self._tu.decl_name(bd)}'",
                    )
                }
            }
        }

        // By-value fields.
        var fields = self._fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            if fd->type_ == &null || unwrap!(fd->type_)->canonical == &null {
                continue
            }

            var ff = self.facts_of_type(self._through(unwrap!(fd->type_)->canonical))
            if ff.in_progress {
                continue
            }

            f->own_dtor_work = lifecycle_or(
                f->own_dtor_work,
                lifecycle_not(ff.trivial_dtor),
            )

            parts_destructive = lifecycle_and(
                parts_destructive,
                lifecycle_or(ff.trivial_dtor, ff.destructive),
            )

            // Read as a value an atomic is a plain T, and facts_of_type says
            // so. The place is never copied, and moves with its record.
            if holds_atomic(unwrap!(fd->type_)->canonical) {
                self._atomic_field(
                    f,
                    f"its field '{self.sc->ctx->get_spelling(fd->name)}' is atomic",
                )

                self._store_atomic(f, atomic_size(self.sc, unwrap!(fd->type_)->canonical))
            }

            self._absorb(
                f,
                &ff,
                f"its field '{self.sc->ctx->get_spelling(fd->name)}'",
                fd,
            )

            self._absorb_assign(
                f,
                &ff,
                f"its field '{self.sc->ctx->get_spelling(fd->name)}'",
            )

            // Member by member, a const field cannot be assigned at all (C++
            // deletes the implicit `op =`). A transfer constructor with a body
            // rebuilds in place instead, which a const member does not stop;
            // that branch below overwrites this verdict.
            if fd->is_const() && f->assignable != LifecycleTri::No {
                f->assignable = LifecycleTri::No
                f->why_not_assignable = f"its field '{self.sc->ctx->get_spelling(fd->name)}' is const"
            }
        }

        // Undo what the folding did to a pinned transfer (see above). The
        // folding still ran for it: triviality and destructibility are the
        // components' whatever the transfer ctor's body says.
        if copy_pinned {
            f->copyable         = LifecycleTri::Yes
            f->why_not_copyable = ""
        }

        // A copy the record declares is the one that runs: its own mark
        // counts, and a part's does not reach through a written body (a
        // copy inside that body is reported there). A record that cannot
        // be copied runs none.
        if own_deprecated != &null || copy_pinned {
            f->deprecated_copy     = own_deprecated
            f->deprecated_copy_via = ""
        }

        if f->copyable == LifecycleTri::No {
            f->deprecated_copy     = &null
            f->deprecated_copy_via = ""
        }

        if move_pinned {
            f->movable         = LifecycleTri::Yes
            f->why_not_movable = ""
        }

        // An imported record whose copy C++ deleted because a part cannot
        // be copied (a defaulted copy over a move-only Kairo class: pair,
        // optional, tuple, since the stand-in carries the class's transfers,
        // TypeExport::_mirror_transfers) says which part, not only that the
        // copy is deleted. The verdict is clang's either way. A copy the
        // header deletes itself (`unique_ptr(const unique_ptr&) = delete`)
        // keeps "its copy constructor is deleted": no part is why.
        if copy_deleted && (!copy_written) && decl_is_imported(d) {
            var why = self._imported_copy_reason(d)
            if !why.is_empty() {
                f->why_not_copyable = why.copy()
            }
        }

        // clang's own pick for an imported record: a copy, move or
        // destructor it picks that is private or protected can't be called
        // from Kairo, so the record is no more copyable, movable or
        // destructible than that (a by-value field folds it in above).
        var hidden = false
        if lay != &null && lay->known {
            hidden = self._hidden_specials(f, unwrap!(lay))
        }

        // Nothing declared: the weakest category the bases and fields allow
        // (file header), so the ones C++ would generate are what it reports.
        // Declared: it stands unless a dependent component left a defaulted
        // transfer open (a provided one is pinned above, so it never is).
        // NON_TRANSFER stands regardless: no field brings a deleted transfer
        // back.
        // An imported record whose transfers are all `= default` is the
        // same case as one that declares none: C++ defines a
        // defaulted copy that would copy a move-only member as DELETED and
        // keeps the defaulted move, so `std::pair<Mv, i32>` is MOVE. Both
        // must be declared: with the copy alone, C++ declares no move and an
        // rvalue falls back to the deleted copy. Only a
        // Kairo record keeps what it declared over its fields (a defaulted
        // `@copy` over a move-only field is SC129E there).
        var imported_defaulted = user_copy
            && user_move
            && (!copy_provided)
            && (!move_provided)
            && (!copy_deleted)
            && (!move_deleted)
            && decl_is_imported(d)
        if (!f->user_transfer) || imported_defaulted || hidden {
            f->category = self._folded_category(f)
        } else if f->category != LifecycleCategory::NonTransfer
            && (f->copyable == LifecycleTri::Unknown || f->movable == LifecycleTri::Unknown) {
            f->category = LifecycleCategory::Unknown
        }

        self._settle_non_transfer(f)

        // The derived `op =` (file header, Assignment). The fold above is
        // member by member, which is what a defaulted transfer or none
        // gives; a deleted transfer gives none; a body destroys and rebuilds,
        // which no part's `op =` takes part in but which a polymorphic or an
        // indestructible record cannot take. An imported record's
        // assignment is its own, never derived.
        if lay != &null && lay->known {
            f->assignable = lifecycle_tri(!lay->no_public_assign)
            f->why_not_assignable = if (lay->no_public_assign) => ("it has no usable assignment operator")
                                    else => ""
        } else if copy_deleted || move_deleted {
            f->assignable         = LifecycleTri::No
            f->why_not_assignable = "its transfer constructor is deleted"
        } else if copy_provided || move_provided {
            f->assignable = lifecycle_and(
                lifecycle_not(f->polymorphic),
                f->destructible,
            )

            f->why_not_assignable = ""
            if f->polymorphic == LifecycleTri::Yes {
                f->why_not_assignable = "it is polymorphic, and assigning it would destroy it and rebuild it in place through its transfer constructor"
                f->poly_rebuild = true
            } else if f->destructible == LifecycleTri::No {
                f->why_not_assignable = "assigning it destroys the old value first, and it cannot be destroyed"
            }
        }

        // The declaration decides, not the parts: `@relocatable` says the
        // bytes may be moved (a part that cannot be is _check_relocatable's
        // error), and an imported record passes the way clang says it does.
        if AttrFacts::is_relocatable(d) {
            f->relocatable         = LifecycleTri::Yes
            f->why_not_relocatable = ""
            f->not_relocatable_at  = &null
        } else if lay != &null && lay->known {
            f->relocatable         = lifecycle_tri(lay->trivial_for_calls)
            f->why_not_relocatable = ""
            f->not_relocatable_at  = &null
            if !lay->trivial_for_calls {
                f->why_not_relocatable = "it is a C++ type with a non-trivial copy constructor, move constructor or destructor"
            }
        }

        // Read off the settled facts, so a pinned transfer, an instance's
        // substituted fields and a dependent part all answer as they do
        // for every other reader.
        f->destructive = LifecycleTri::No
        if isa_and_present<ClassDecl>(d) && !decl_is_imported(d) {
            var own = lifecycle_and(lifecycle_not(f->copyable), f->movable)
            own            = lifecycle_and(own, lifecycle_not(f->trivial_dtor))
            own            = lifecycle_and(own, lifecycle_not(f->polymorphic))
            own            = lifecycle_and(own, f->destructible)
            f->destructive = lifecycle_and(own, parts_destructive)
        }

        f->in_progress = false
    }

    /// An enum's facts (file header). A plain enum has no payload, so the
    /// LifecycleFacts defaults stand. An ADT declares no transfer ctor or
    /// destructor of its own, so everything it has comes from the payloads.
    priv fn _compute_enum(self, en: *EnumDecl, f: *LifecycleFacts) {
        f->in_progress = true

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) {
                continue
            }

            for var j: usize = 0; j < v->payload.size(); ++j {
                var *fd = v->payload[j]
                if is_null_addr(fd) {
                    continue
                }

                // Unresolved: T reported it, and guessing here would only add
                // a second error about a type nobody could name.
                if fd->type_ == &null || unwrap!(fd->type_)->canonical == &null {
                    continue
                }

                var fname = self.sc->ctx->get_spelling(fd->name)
                var vname = self.sc->ctx->get_spelling(v->name)
                // A field naming the pack of a pack-expanded variant is one
                // field per element at an instance, so each element is
                // folded: the pack substitutes as no single type.
                var pes: [*Type]
                if v->is_pack_expansion && self._pack_elems(fd, &pes) {
                    for var k: usize = 0; k < pes.size(); ++k {
                        var ef = self.facts_of_type(pes[k])
                        self._absorb_payload(
                            f,
                            &ef,
                            f"the payload field '{fname}: {self._tu.str(pes[k])}' of variant '{vname}'",
                            fd,
                        )
                    }

                    continue
                }

                var pf = self.facts_of_type(self._through(unwrap!(fd->type_)->canonical))
                self._absorb_payload(
                    f,
                    &pf,
                    f"the payload field '{fname}' of variant '{vname}'",
                    fd,
                )
            }
        }

        // The weakest category the payloads allow.
        f->category = self._folded_category(f)
        // Not left to the payload fold: two payloads that are each still
        // trivially copyable (one move-only, one an import with its move
        // deleted) can together leave an ADT that transfers neither way.
        self._settle_non_transfer(f)
        // An ADT's `op =` rebuilds the payload through the payload's own
        // transfer constructor (EnumLayoutLowering) and never assigns it, so
        // it exists whenever the ADT transfers at all.
        f->assignable = lifecycle_or(f->copyable, f->movable)
        if f->assignable == LifecycleTri::No {
            f->why_not_assignable = "it can be neither copied nor moved"
        }

        // Its special members are written out unless every payload is
        // trivial, so a relocatable payload does not make it relocatable.
        f->relocatable = lifecycle_and(f->trivially_copyable, f->trivial_dtor)
        f->why_not_relocatable = ""
        if f->relocatable == LifecycleTri::No {
            f->why_not_relocatable = "an enum with payloads is relocatable only when every payload is trivially copyable and trivially destroyed"
        }

        f->in_progress = false
    }

    /// One payload field's facts `pf` folded into its ADT's `f`.
    priv fn _absorb_payload(self,
                            f:          *LifecycleFacts,
                            pf:         *LifecycleFacts,
                            const what: string,
                            at:         *Decl?) {
        if pf->in_progress { // a cycle; TypeCycleCheck's.
            return
        }

        f->own_dtor_work = lifecycle_or(
            f->own_dtor_work,
            lifecycle_not(pf->trivial_dtor),
        )

        self._absorb(f, pf, what, at)
    }

    /// The elements, in `out`, of the type pack payload field `fd` names
    /// bare (`error: E`) at the instance being computed; false outside an
    /// instance or for any other field.
    priv fn _pack_elems(self, fd: *FieldDecl, out: *[*Type]) -> bool {
        if self._sub == &null {
            return false
        }

        var *g? = dyn_cast_if_present<GenericParamType>(
            canon_unqual(unwrap!(fd->type_)->canonical),
        )

        if g == &null || !g->is_pack {
            return false
        }

        return self._sub->pack_elems(g->owner, g->param_index, out)
    }

    /// The weakest category folded facts allow (COPY > MOVE > NON_TRANSFER),
    /// for an ADT and for a record that declares no transfer constructor.
    /// Read off the copyable / movable bits rather than each component's own
    /// `category`: a declared one records what was WRITTEN, so a defaulted
    /// `@copy` over a move-only field still declares COPY (SC129E's case)
    /// while the folded bits say it copies nothing. A definite NON_TRANSFER
    /// is decided even beside an Unknown (the folding is Kleene AND);
    /// anything else open is Unknown.
    priv fn _folded_category(self, f: *LifecycleFacts) -> LifecycleCategory {
        if f->copyable == LifecycleTri::Yes {
            return LifecycleCategory::Copy
        }

        if f->copyable == LifecycleTri::No && f->movable == LifecycleTri::Yes {
            return LifecycleCategory::Move
        }

        if f->copyable == LifecycleTri::No && f->movable == LifecycleTri::No {
            return LifecycleCategory::NonTransfer
        }

        return LifecycleCategory::Unknown
    }

    /// Turn `f` (an imported record's) to No wherever clang's copy, move
    /// or destructor is private or protected (ForeignLayout::hidden_copy,
    /// ...), or its destructor is missing or deleted, keeping a No a part
    /// already gave with its reason. A deleted copy or move is left to the
    /// reason that deletes it (`expected<Mv, E>`: its element type). True
    /// when the copy or move changed, so the category is read off the facts
    /// again.
    priv fn _hidden_specials(self, f: *LifecycleFacts, lay: *ForeignLayout) -> bool {
        var changed = false
        if lay->hidden_copy && f->copyable == LifecycleTri::Yes {
            f->copyable         = LifecycleTri::No
            f->why_not_copyable = "its copy constructor is not public"
            changed             = true
        }

        if lay->hidden_move && f->movable == LifecycleTri::Yes {
            f->movable         = LifecycleTri::No
            f->why_not_movable = "its move constructor is not public"
            changed            = true
        }

        if lay->no_dtor && !lay->hidden_dtor && f->destructible == LifecycleTri::Yes {
            f->destructible         = LifecycleTri::No
            f->why_not_destructible = "its destructor is deleted"
        }

        if lay->hidden_dtor && f->destructible == LifecycleTri::Yes {
            f->destructible         = LifecycleTri::No
            f->why_not_destructible = "its destructor is not public"
        }

        return changed
    }

    /// `bf`, an imported base's facts, as a derived class sees them: a
    /// protected copy, move or destructor is callable from the derived
    /// one's, so only a missing, deleted or private one (no_copy, ...)
    /// keeps the No _hidden_specials gave.
    priv fn _protected_reachable(self, bf: *LifecycleFacts, lay: *ForeignLayout) {
        if lay->hidden_copy && !lay->no_copy {
            bf->copyable = LifecycleTri::Yes
        }

        if lay->hidden_move && !lay->no_move {
            bf->movable = LifecycleTri::Yes
        }

        if lay->hidden_dtor && !lay->no_dtor {
            bf->destructible = LifecycleTri::Yes
        }
    }

    /// A NON_TRANSFER record is not trivially copyable (file header). Run
    /// once the category is final (a derived category is only known after
    /// the fold), and only for a definite one: an Unknown category leaves
    /// the bit to the instance. Overrides clang too: std::mutex deletes both
    /// transfers yet reads trivially copyable there, and a later lowering
    /// that read that Yes would default a copy the type forbids.
    priv fn _settle_non_transfer(self, f: *LifecycleFacts) {
        if f->category == LifecycleCategory::NonTransfer {
            f->trivially_copyable = LifecycleTri::No
        }
    }

    /// # the virtual-destructor rule

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        if is_null_addr(n) {
            return true
        }

        if n->is_poisoned() {
            return true
        }

        // Every class, not only derived ones: rules 1-4 are about the
        // class's own members, so this sits above the no-base early-out.
        self._check_transfer_shapes(n, self.sc->ctx->get_spelling(n->name))
        self._check_lifecycle_rules(n)
        self._check_relocatable(n)
        self._derive_assign(n)
        self.facts_of(n) // publishes ClassDecl::destructive.
        if n->derives_list.size() == 0 {
            return true
        }

        self.n_checked += 1

        var *df = self.facts_of(n)
        // Own work, not `trivial_dtor`: that absorbs the base's destructor,
        // which made every class deriving a non-trivial base an error, even
        // one adding nothing a base-typed `delete` would skip.
        if df->own_dtor_work == LifecycleTri::No {
            return true
        }

        // An Unknown is the pattern's; each instance is asked again (instance_failures).
        if df->own_dtor_work == LifecycleTri::Unknown {
            return true
        }

        var dn = self.sc->ctx->get_spelling(n->name)

        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *e   = n->derives_list.get(i)
            var *bd? = self._base_decl(e->base)
            if bd == &null {
                continue
            }

            if isa<InterfaceDecl>(bd) {
                continue
            }

            var *bf = self.facts_of(bd)
            if bf->virtual_dtor == LifecycleTri::Yes {
                continue
            }

            // An Unknown is the pattern's; each instance is asked again (instance_failures).
            if bf->virtual_dtor == LifecycleTri::Unknown {
                continue
            }

            // A base that is not polymorphic is reported at a `destroy` of
            // its type instead (_check_destroy_calls).
            if bf->polymorphic != LifecycleTri::Yes {
                self._plain_bases.push(NameLookup::representative(bd))
            }

            // Only a POLYMORPHIC base is deleted through, as clang's
            // -Wdelete-non-virtual-dtor has it: a base with no virtual
            // method is a mixin (Decl, DeclContext, Redeclarable), never the
            // static type of a `delete`. Unknown is the pattern's, as above.
            if bf->polymorphic != LifecycleTri::Yes {
                continue
            }

            var bn = self._tu.decl_name(bd)
            var b = self.sc->diag->report(
                DiagID::SC056E,
                e->range.start,
                f"class '{dn}' has a non-trivial destructor, but its base '{bn}' does not have a virtual destructor; deleting a '{dn}' through a '*{bn}' would run only '{bn}''s destructor and leak the rest",
            )

            b.first(e->range)
            b.note(
                bd->range.start,
                f"declare 'virtual fn op finally(self)' in '{bn}' and 'override fn op finally(self)' in '{dn}'",
            )->child_first(bd->range)
            b.emit()
            self.n_errored += 1
        }

        return true
    }

    fn visit_struct_decl(self, n: *StructDecl) -> bool {
        if is_null_addr(n) {
            return true
        }

        if n->is_poisoned() {
            return true
        }

        self._check_transfer_shapes(n, self.sc->ctx->get_spelling(n->name))

        self._check_relocatable(n)
        self._derive_assign(n)
        return true
    }

    fn visit_union_decl(self, n: *UnionDecl) -> bool {
        if !is_null_addr(n) && !n->is_poisoned() {
            self._check_union_defaults(n)
            self._check_relocatable(n)
        }

        return true
    }

    /// A union's default constructor makes one field the live one: the field
    /// with a default. A second field with a default would be a second live
    /// field. `static` and `eval` fields are not part of the value.
    priv fn _check_union_defaults(self, n: *UnionDecl) {
        var first: *FieldDecl? = null
        for var i: usize = 0; i < n->fields.size(); ++i {
            var *fd = n->fields[i]
            if is_null_addr(fd) || fd->init == &null {
                continue
            }

            if fd->storage == StorageClass::Static || fd->storage == StorageClass::Eval {
                continue
            }

            if first == &null {
                first = fd
                continue
            }

            var un  = self.sc->ctx->get_spelling(n->name)
            var fn_ = self.sc->ctx->get_spelling(fd->name)
            var b = self.sc->diag->report(
                DiagID::SC359E,
                fd->range.start,
                f"only one field of a union may have a default: '{fn_}' and '{self.sc->ctx->get_spelling(first->name)}' of '{un}' both have one",
            )

            // From the end of the written type (else the name) through the
            // initializer: `var f: f32 = 1.0` keeps `var f: f32`.
            var from = if (fd->type_ != &null
                           && unwrap!(fd->type_)->range.is_valid()) => (unwrap!(fd->type_)->range.end)
                       else => fd->name.range.end
            b.first(unwrap!(fd->init)->range)
            b.remove(
                SourceRange(from, unwrap!(fd->init)->range.end),
                "remove this default",
            )

            b.note(first->range.start, "the first field with a default is here")->child_first(
                unwrap!(first->init)->range,
            )

            b.emit()
            fd->poison()
            self.n_errored += 1
        }
    }

    /// # `@relocatable`

    /// What stops `@relocatable` on `d` (a pattern, or an instance's body
    /// read through `sub` and named `dn`): one failure per base and
    /// by-value field that is not relocatable, else the record's own
    /// reason. A part `sub` leaves Unknown is skipped, and so is one the
    /// pattern already answered No for when `sub` is set: the declaration
    /// reported it.
    priv fn _relocatable_failures(self,
                                  d:          *Decl?,
                                  sub:        *Substitution?,
                                  const dn:   string,
                                  @inout out: [LifecycleFailure]) {
        var at   = unwrap!(AttrFacts::find(d, LangAttrs::relocatable()))->range
        var head = f"'{LangAttrs::at(LangAttrs::relocatable())}' cannot be applied to '{dn}'"
        if isa_and_present<ClassDecl>(d) {
            var *c = cast<ClassDecl>(unwrap!(d))
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *e   = c->derives_list.get(i)
                var *pb? = self._base_decl(e->base)
                var *bd? = pb
                if sub != &null {
                    if pb != &null
                        && (isa<InterfaceDecl>(pb)
                            || self.facts_of(pb)->relocatable == LifecycleTri::No) {
                        continue
                    }

                    bd = self._inst_base(&*sub, e->base)
                }

                if bd == &null || isa<InterfaceDecl>(bd) {
                    continue
                }

                var *bf = self.facts_of(bd)
                if bf->in_progress || bf->relocatable != LifecycleTri::No {
                    continue
                }

                var bn = self._tu.decl_name(bd)
                if sub != &null {
                    bn = self._tu.str(
                        self._inst_type(&*sub, e->base->canonical),
                    )
                }

                var x = LifecycleFailure()
                x.id  = DiagID::SC356E
                x.at  = at
                x.msg = f"{head}: its base '{bn}' is not relocatable"
                x.add_note(
                    DiagID::SC356N,
                    e->range,
                    f"'{bn}' is not relocatable: {bf->why_not_relocatable}",
                )

                if sub != &null {
                    x.add_note(DiagID::I900N, at, f"'{dn}' is marked here")
                }

                out.push(x)
            }
        }

        var fields = self._fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            if fd->type_ == &null || unwrap!(fd->type_)->canonical == &null {
                continue
            }

            var *ft? = canon_unqual(unwrap!(fd->type_)->canonical)
            if sub != &null {
                if self.facts_of_type(ft).relocatable == LifecycleTri::No {
                    continue
                }

                ft = self._inst_type(&*sub, ft)
            }

            var ff = self.facts_of_type(ft)
            if ff.in_progress || ff.relocatable != LifecycleTri::No {
                continue
            }

            var fname = self.sc->ctx->get_spelling(fd->name)
            var tn    = self._tu.str(ft)
            var x     = LifecycleFailure()
            x.id  = DiagID::SC356E
            x.at  = at
            x.msg = f"{head}: its field '{fname}' of type '{tn}' is not relocatable"
            x.add_note(
                DiagID::SC356N,
                fd->range,
                f"'{tn}' is not relocatable: {ff.why_not_relocatable}",
            )

            if sub != &null {
                x.add_note(DiagID::I900N, at, f"'{dn}' is marked here")
            }

            out.push(x)
        }

        if out.size() != 0 || sub != &null {
            return
        }

        // The record's own shape, which no instance changes.
        var *f  = self.facts_of(d)
        var why = ""
        if f->polymorphic == LifecycleTri::Yes {
            why = "it is polymorphic, and its bytes hold the address of its virtual table"
        } else if f->category == LifecycleCategory::NonTransfer {
            why = "its transfer constructors are deleted, so nothing moves it"
        }

        if why.is_empty() {
            return
        }

        var x = LifecycleFailure()
        x.id  = DiagID::SC356E
        x.at  = at
        x.msg = f"{head}: {why}"
        out.push(x)
    }

    priv fn _check_relocatable(self, d: *Decl) {
        if !AttrFacts::is_relocatable(d) {
            return
        }

        var fails: [LifecycleFailure]
        self._relocatable_failures(d, &null, self._tu.decl_name(d), &fails)

        for var i: usize = 0; i < fails.size(); ++i {
            var *x = &fails[i]
            var b  = self.sc->diag->report(x->id, x->at.start, x->msg.copy())
            b.first(x->at)
            x->put_notes(&b)
            b.emit()
            self.n_errored += 1
        }
    }

    /// # transfer-constructor shapes

    /// Classify every constructor of `d`, reject the shapes C++ would read
    /// as a transfer constructor Kairo did not declare as one, and stamp the
    /// accepted ones (see the file header). The one writer of both: this is
    /// where the transfer constructor is found, so the rule and the stamp
    /// cannot disagree about which constructor it is.
    priv fn _check_transfer_shapes(self, d: *Decl, const dn: string) {
        var methods = self._methods(d)
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || m->is_operator || m->is_poisoned() {
                continue
            }

            if self._tu.decl_name(m) != dn { // not a constructor.
                self._refuse_default(m)
                continue
            }

            // `self`, then the first parameter after it.
            var selfp: *ParamDecl? = null
            var at                 = usize::MAX
            for var j: usize = 0; j < m->params.size(); ++j {
                var *q = m->params[j]
                if is_null_addr(q) {
                    continue
                }

                if q->is_self {
                    selfp = q
                    continue
                }

                if at == usize::MAX {
                    at = j
                }
            }

            if selfp == &null {
                continue
            }

            if at == usize::MAX {
                if m->generic_params.size() > 0 {
                    self._refuse_default(m)
                }

                continue
            }

            var *p = m->params[at]

            // `Self`, any cv, any mode. The receiver's own canonical IS Self
            // (TypeResolution synthesizes it), generic records included, and
            // canonicals are uniqued, so this is identity, not a structural
            // compare that `Box<i32>` inside `class <T> Box` could fool.
            if p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                continue
            }

            if selfp->type_ == &null || unwrap!(selfp->type_)->canonical == &null {
                continue
            }

            if canon_unqual(unwrap!(p->type_)->canonical) != canon_unqual(
                unwrap!(selfp->type_)->canonical,
            ) {
                self._refuse_default(m)
                continue
            }

            // Every later parameter defaulted, or C++ does not read it as a
            // transfer constructor: `X(self, other: Self, extra: i32)` is an
            // ordinary constructor that happens to take a Self first. A pack
            // has no default and makes it a template, never a copy ctor.
            var tail           = false
            var tail_defaulted = true
            for var j: usize = at + 1; j < m->params.size(); ++j {
                var *q = m->params[j]
                if is_null_addr(q) {
                    continue
                }

                tail = true
                if q->is_pack || q->default_val == &null && !q->has_default {
                    tail_defaulted = false
                }
            }

            if !tail_defaulted {
                self._refuse_default(m)
                continue
            }

            if m->transfer == TransferKind::NotTransfer {
                self._report_unmarked_transfer(m, p, dn)
                continue
            }

            // Marked: `other` is written bare, so the marker is the only
            // thing that decides the C++ shape.
            var marker = if (m->transfer == TransferKind::Copy) => (LangAttrs::at(
                             LangAttrs::transfer_copy(),
                         ))
                         else => LangAttrs::at(LangAttrs::transfer_move())
            // C++ never copies or moves through a constructor template, so
            // the class would transfer through the implicit one instead.
            if m->generic_params.size() > 0 {
                self.sc->diag->report(
                    DiagID::SC110E,
                    m->range.start,
                    f"a '{marker}' constructor cannot have generic parameters of its own; nothing is transferred through a generic one",
                ).first(m->range)->emit()
                m->poison()
                self.n_errored += 1
                continue
            }

            if p->mode != ParamMode::Value || p->default_val != &null || tail {
                var b = self.sc->diag->report(
                    DiagID::SC110E,
                    p->range.start,
                    f"the parameter of a '{marker}' constructor is written 'other: Self', with no mode, no default and nothing after it",
                )

                b.first(p->range)
                if p->mode != ParamMode::Value {
                    b.remove(
                        p->mode_range,
                        f"remove the parameter mode; '{marker}' on the constructor already decides how 'other' is passed",
                    )
                }

                b.emit()
                self.n_errored += 1
                continue
            }

            if m->transfer == TransferKind::Move && p->is_const {
                self.sc->diag->report(
                    DiagID::SC110E,
                    p->range.start,
                    "a move constructor cannot take a const source; it leaves the source empty",
                ).first(p->range)->emit()
                self.n_errored += 1
                continue
            }

            // The stamp. `@copy` keeps `const` as written: `const X&` is the
            // usual copy, plain `X&` is legal C++ and X reports a const or
            // temporary source where the copy is made.
            if m->transfer == TransferKind::Copy {
                p->mode = ParamMode::Inout
            } else {
                p->mode = ParamMode::Move
            }
        }
    }

    /// `= default` on `m`, a method or a constructor the compiler has no
    /// body for.
    priv fn _refuse_default(self, m: *FunctionDecl) {
        if m->body_kind != FnBodyKind::Default || m->is_implicit || m->adt_role != AdtRole::None {
            return
        }

        self.sc->diag->report(
            DiagID::SC001E,
            m->range.start,
            f"'{self._tu.decl_name(m)}' cannot be '= default'; only a constructor with no parameters, a '@copy' or '@move' constructor and 'op finally' have a default, and none of them is generic",
        ).first(m->range)->emit()
        m->poison()
        self.n_errored += 1
    }

    /// A constructor of transfer shape with no `@copy` / `@move`. C++ would
    /// make it a copy or move constructor anyway (or reject it outright as a
    /// by-value one), so it is an error at the declaration, never a second
    /// spelling, since that would bypass every rule keyed on the marker.
    priv fn _report_unmarked_transfer(self, m: *FunctionDecl, p: *ParamDecl, const dn: string) {
        var b = self.sc->diag->report(
            DiagID::SC110E,
            m->range.start,
            f"a constructor taking 'Self' first is a transfer constructor; declare it '{LangAttrs::at(LangAttrs::transfer_copy())} fn {dn}(self, const other: Self)' or '{LangAttrs::at(LangAttrs::transfer_move())} fn {dn}(self, other: Self)'",
        )

        b.first(m->range)
        if p->mode != ParamMode::Value {
            var mw = if (p->mode == ParamMode::Move) => (LangAttrs::at(
                         LangAttrs::param_move(),
                     ))
                     else => LangAttrs::at(LangAttrs::param_inout())
            b.note(
                p->mode_range.start,
                f"'{mw}' on the parameter is not a transfer constructor",
            )->child_first(p->mode_range)
        }

        b.emit()
        self.n_errored += 1
    }

    /// The doc's rules about the lifecycle itself (Classes: Lifecycle
    /// Categories). One error per rule per class, at the offending member.
    priv fn _check_lifecycle_rules(self, n: *ClassDecl) {
        var *f = self.facts_of(n)
        var dn = self.sc->ctx->get_spelling(n->name)

        // The first transfer ctor of each kind, and the first one that
        // repeats a kind already seen (with the one it repeats).
        var copy_ctor: *FunctionDecl? = null
        var move_ctor: *FunctionDecl? = null
        var dup_of:    *FunctionDecl? = null
        var dup:       *FunctionDecl? = null
        var dtor:      *FunctionDecl? = null
        var assign:    *FunctionDecl? = null
        for var i: usize = 0; i < n->methods.size(); ++i {
            var *m = n->methods[i]
            if is_null_addr(m) {
                continue
            }

            // Compiler-made, not declared: "one transfer constructor" and "no
            // user `op =`" are rules about what a user writes (see _methods).
            if m->adt_role != AdtRole::None {
                continue
            }

            if m->transfer == TransferKind::Copy {
                if copy_ctor == &null {
                    copy_ctor = m
                } else if dup == &null {
                    dup_of = copy_ctor
                    dup    = m
                }
            }

            if m->transfer == TransferKind::Move {
                if move_ctor == &null {
                    move_ctor = m
                } else if dup == &null {
                    dup_of = move_ctor
                    dup    = m
                }
            }

            if self._is_dtor(m) {
                dtor = m
            }

            if m->is_operator
                && m->op_token.size() > 0
                && m->op_token[0].kind == TokenKind::OpEqual {
                assign = m
            }
        }

        // 1. One transfer constructor. Both is legal only as NON_TRANSFER
        //    (both `= delete`), the ScopeLock shape. Two of one kind never
        //    are: RedeclMerge keeps any two marked constructors apart so
        //    the error is this one, not a redeclaration: `@copy` with and
        //    without `const` on `other` would otherwise merge as one member,
        //    since top-level const is not in a signature.
        if dup != &null {
            var marker = if (dup->transfer == TransferKind::Copy) => (LangAttrs::at(
                             LangAttrs::transfer_copy(),
                         ))
                         else => LangAttrs::at(LangAttrs::transfer_move())
            self.sc->diag->report(
                DiagID::SC057E,
                dup->range.start,
                f"'{dn}' declares more than one '{marker}' transfer constructor; a class has exactly one transfer constructor",
            ).first(dup->range)->note(
                unwrap!(dup_of)->range.start,
                "the other transfer constructor is here",
            )->child_first(dup_of->range)->emit()
            dup->poison()
            self.n_errored += 1
        } else if copy_ctor != &null
            && move_ctor != &null
            && !(copy_ctor->body_kind == FnBodyKind::Delete
                && move_ctor->body_kind == FnBodyKind::Delete) {
            self.sc->diag->report(
                DiagID::SC057E,
                move_ctor->range.start,
                f"'{dn}' declares both a {LangAttrs::quoted(LangAttrs::transfer_copy())} and a {LangAttrs::quoted(LangAttrs::transfer_move())} transfer constructor; pick one " + "(both may be '= delete' together, which makes the class non-transferable)",
            ).first(move_ctor->range)->note(
                copy_ctor->range.start,
                "the other transfer constructor is here",
            )->child_first(copy_ctor->range)->emit()
            move_ctor->poison()
            self.n_errored += 1
        }

        // 2. `op =` is auto-derived from the transfer constructor; writing
        //    it is an error.
        if assign != &null {
            self.sc->diag->report(
                DiagID::SC058E,
                assign->range.start,
                f"'{dn}' defines 'op ='; assignment is derived from the transfer constructor and cannot be written",
            ).first(assign->range)->emit()
            assign->poison()
            self.n_errored += 1
        }

        // 3. A transfer ctor with a BODY derives an `op =` that destroys
        //    self first; a deleted destructor makes that impossible.
        var *xfer? = if (move_ctor != &null) => (move_ctor) else => copy_ctor
        if xfer != &null
            && dtor != &null
            && (xfer->body_kind == FnBodyKind::Block || xfer->body_kind == FnBodyKind::Expr)
            && dtor->body_kind == FnBodyKind::Delete {
            self.sc->diag->report(
                DiagID::SC059E,
                xfer->range.start,
                f"'{dn}' has a transfer constructor with a body and a deleted destructor; the derived 'op =' must destroy the old value first and cannot",
            ).first(xfer->range)->note(
                dtor->range.start,
                "destructor deleted here",
            )->child_first(dtor->range)->note(
                xfer->range.start,
                "provide a destructor, or make the transfer constructor '= default' / '= delete'",
            )->emit()
            xfer->poison()
            self.n_errored += 1
        }

        // 3b. A move constructor with a body that only reads `other`, in a
        //     class whose destructor may release an address it holds
        //     (_released_field): source and target both hold the address,
        //     and the destructor runs on both. `owned` is the same question
        //     with an empty destructor releasing nothing, which 6b and the
        //     suggested move constructors ask.
        var *owned? = self._released_field(n, dtor, false)
        if move_ctor != &null
            && dtor != &null
            && self._released_field(n, dtor, true) != &null
            && move_ctor->body_kind == FnBodyKind::Block
            && move_ctor->body_block != &null {
            var src: *ParamDecl? = null
            for var i: usize = 0; i < move_ctor->params.size(); ++i {
                var *q = move_ctor->params[i]
                if !is_null_addr(q) && !q->is_self {
                    src = q
                    break
                }
            }

            if src != &null {
                var scan = MoveSourceScan(src)
                scan.scan(move_ctor->body_block)
                if !scan.may_write() {
                    self.sc->diag->report(
                        DiagID::SC377W,
                        move_ctor->range.start,
                        f"the {LangAttrs::quoted(LangAttrs::transfer_move())} constructor of '{dn}' never writes '{self.sc->ctx->get_spelling(src->name)}', so both objects keep the resource and the destructor runs on each",
                    ).first(move_ctor->range)->note(
                        dtor->range.start,
                        "the destructor is here; reset the source's fields in the constructor",
                    )->child_first(dtor->range)->emit()
                }
            }
        }

        // 4. Custom destructor, implicit copy: almost always an owned
        //    resource that will be silently copied. Warning, per the doc.
        //    Only when the derived category really is COPY: a move-only or
        //    non-transferable field already keeps C++ from generating the
        //    copy, so there is nothing silent to warn about.
        //    Not re-asked per instance: an instance of a generic that left
        //    the category open would warn about a declaration it cannot
        //    change.
        if dtor != &null
            && dtor->body_kind != FnBodyKind::Default
            && dtor->body_kind != FnBodyKind::Delete
            && !f->user_transfer
            && f->category == LifecycleCategory::Copy {
            self.sc->diag->report(
                DiagID::SC060W,
                dtor->range.start,
                f"'{dn}' has a custom destructor but no {LangAttrs::quoted(LangAttrs::transfer_copy())} or {LangAttrs::quoted(LangAttrs::transfer_move())} transfer constructor; it is implicitly copyable",
            ).first(dtor->range)->note(
                dtor->range.start,
                f"declare it move-only: {self._move_ctor_hint(dn, owned)}",
            )->note(
                dtor->range.start,
                f"or make it non-transferable: '{LangAttrs::at(LangAttrs::transfer_copy())} fn {dn}(self, const other: Self) = delete'",
            )->emit()
        }

        // 4b. A move-only record with a destructor and no constructor is a
        //     C++ aggregate, and C++ declares no implicit move beside a
        //     user-declared destructor: no value of it could be moved.
        //     Declaring the move would end aggregate initialization, so the
        //     record has to say how it is built or how it moves.
        if dtor != &null
            && !f->user_transfer
            && f->category == LifecycleCategory::Move
            && !self._declares_ctor(n) {
            var b = self.sc->diag->report(
                DiagID::SC358E,
                n->range.start,
                f"'{dn}' is move-only and has a destructor but no constructor, so it cannot be moved: write a constructor or a {LangAttrs::quoted(LangAttrs::transfer_move())} constructor",
            )

            b.first(n->name.range)
            b.note(dtor->range.start, "the destructor is declared here")->child_first(
                dtor->range,
            )

            b.note(
                f"declare a constructor 'fn {dn}(self)', or the move {self._move_ctor_hint(dn, owned)}",
            )

            b.emit()
            self.n_errored += 1
        }

        // 5. Category compatibility with every base (doc table): a COPY
        //    base admits COPY / NON_TRANSFER; MOVE admits MOVE / NON_TRANSFER;
        //    NON_TRANSFER admits NON_TRANSFER only. The bad case is a
        //    copyable base under a move-only derived: slicing through a
        //    base pointer would copy a subobject that promised not to be.
        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *e   = n->derives_list.get(i)
            var *bd? = self._base_decl(e->base)
            if bd == &null || isa<InterfaceDecl>(bd) {
                continue
            }

            var *bf = self.facts_of(bd)
            // An Unknown is the pattern's; each instance is asked again (instance_failures).
            if f->category == LifecycleCategory::Unknown
                || bf->category == LifecycleCategory::Unknown {
                continue
            }

            var ok = f->category == LifecycleCategory::NonTransfer || f->category == bf->category
            if ok {
                continue
            }

            var bn = self._tu.decl_name(bd)
            self.sc->diag->report(
                DiagID::SC061E,
                e->range.start,
                f"'{dn}' is {self._cat_word(f->category)}, but its base '{bn}' is {self._cat_word(bf->category)}; a derived class's lifecycle category must match its base's, or be non-transferable",
            ).first(e->range)->note(bd->range.start, "base declared here")->child_first(
                bd->range,
            )->emit()
            self.n_errored += 1
        }

        // 6. A defaulted transfer constructor transfers memberwise, so every
        //    base and by-value field must transfer that way: a defaulted
        //    `@copy` needs each copyable, a defaulted `@move` each movable (a
        //    COPY-only field is copied as part of the move, per the doc). C++
        //    would quietly define it as deleted instead, and the class would
        //    claim a category it cannot transfer as.
        if copy_ctor != &null
            && !copy_ctor->is_poisoned()
            && copy_ctor->body_kind == FnBodyKind::Default {
            self._check_defaulted_transfer(n, copy_ctor, dn)
        }

        if move_ctor != &null
            && !move_ctor->is_poisoned()
            && move_ctor->body_kind == FnBodyKind::Default {
            var before = self.n_errored
            self._check_defaulted_transfer(n, move_ctor, dn)
            if self.n_errored == before && owned != &null {
                self._defaulted_move_leaves_address(move_ctor, unwrap!(dtor), unwrap!(owned), dn)
            }
        }
    }

    /// 6b. A defaulted `@move` copies a held address and leaves it in the
    ///     source, so when the destructor may release it (_released_field),
    ///     every move that is not destructive (a `@move` parameter, a local
    ///     in a generic body, `std::move` through a pointer) releases it
    ///     twice. The body has to reset the source, so `= default` is
    ///     refused.
    priv fn _defaulted_move_leaves_address(self,
                                           x:        *FunctionDecl,
                                           dtor:     *FunctionDecl,
                                           fd:       *FieldDecl,
                                           const dn: string) {
        var fname = self.sc->ctx->get_spelling(fd->name)
        var b = self.sc->diag->report(
            DiagID::SC377E,
            x->range.start,
            f"'{dn}' cannot have a defaulted {LangAttrs::quoted(LangAttrs::transfer_move())} constructor: it would leave the address in '{fname}' in the moved-from value, and the destructor runs on both",
        )

        b.first(x->range)
        b.note(fd->range.start, f"'{fname}' holds an address")->child_first(
            fd->range,
        )

        b.note(dtor->range.start, "the destructor is here")->child_first(
            dtor->range,
        )

        b.note(
            x->range.start,
            f"write the move: '{LangAttrs::at(LangAttrs::transfer_move())} fn {dn}(self, other: Self) \x7B ... \x7D', taking each field and resetting the source's '{fname}'",
        )

        var ft_or: *Type? = if (fd->type_ != &null) => (canon_unqual(unwrap!(fd->type_)->canonical)) else => null
        var ptr: *PointerType? = dyn_cast_if_present<PointerType>(ft_or)
        if ptr != &null && !unwrap!(ptr)->is_unsafe_ptr {
            var ft: *Type = unwrap!(ft_or)
            b.note(
                fd->range.start,
                f"a '{self._tu.str(ft)}' cannot be '&null': declare '{fname}' as '{self._tu.str(ft)}?' so the move can reset it",
            )
        }

        b.emit()
        x->poison()
        self.n_errored += 1
    }

    /// How SC060W and SC358E spell the move constructor they suggest:
    /// `= default`, unless the destructor may release an address `owned`
    /// holds (6b refuses the default there).
    priv fn _move_ctor_hint(self, const dn: string, owned: *FieldDecl?) -> string {
        var head = f"{LangAttrs::at(LangAttrs::transfer_move())} fn {dn}(self, other: Self)"
        if owned == &null {
            return f"'{head} = default'"
        }

        return f"'{head} \x7B ... \x7D' with a body that resets the source's '{self.sc->ctx->get_spelling(owned->name)}'"
    }

    /// Rule 6 for one defaulted transfer ctor `x` of `n`: the first base,
    /// then the first field, that cannot be transferred the way `x` does,
    /// in the order C++ constructs them. One error per constructor.
    priv fn _check_defaulted_transfer(self, n: *ClassDecl, x: *FunctionDecl, const dn: string) {
        var is_copy = x->transfer == TransferKind::Copy
        var kind    = if (is_copy) => ("copy") else => "move"

        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *e   = n->derives_list.get(i)
            var *bd? = self._base_decl(e->base)
            if bd == &null || isa<InterfaceDecl>(bd) {
                continue
            }

            var *bf = self.facts_of(bd)
            if bf->in_progress { // a cycle; TypeCycleCheck's.
                continue
            }

            var why = self._untransferable(bf, is_copy)
            if why.size() == 0 {
                continue
            }

            var bn = self._tu.decl_name(bd)
            var b = self.sc->diag->report(
                DiagID::SC129E,
                x->range.start,
                f"'{dn}' cannot have a defaulted {kind} constructor: base '{bn}' is {why}",
            )

            b.first(x->range)
            b.note(
                DiagCode(DiagID::SC129N),
                e->range.start,
                f"'{bn}' is a base of '{dn}' here",
            )->child_first(e->range)
            b.emit()
            self.n_errored += 1
            return
        }

        var fields = self._fields(n)
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            if fd->type_ == &null || unwrap!(fd->type_)->canonical == &null {
                continue
            }

            var ff = self.facts_of_type(unwrap!(fd->type_)->canonical)
            if ff.in_progress { // a cycle; TypeCycleCheck's.
                continue
            }

            var why = self._untransferable(&ff, is_copy)
            if why.size() == 0 {
                continue
            }

            var fname = self.sc->ctx->get_spelling(fd->name)
            var tn    = self._tu.str(unwrap!(fd->type_)->canonical)
            var b = self.sc->diag->report(
                DiagID::SC129E,
                x->range.start,
                f"'{dn}' cannot have a defaulted {kind} constructor: field '{fname}' of type '{tn}' is {why}",
            )

            b.first(x->range)
            b.note(
                DiagCode(DiagID::SC129N),
                fd->range.start,
                f"'{fname}' declared here",
            )->child_first(fd->range)

            b.emit()
            self.n_errored += 1
            return
        }
    }

    /// Why a component with facts `c` cannot be transferred by a defaulted
    /// copy (`is_copy`) or move, or "" when it can or cannot be told yet.
    priv fn _untransferable(self, c: *LifecycleFacts, is_copy: bool) -> string {
        // An Unknown is the pattern's; each instance is asked again (instance_failures).
        if is_copy {
            if c->copyable != LifecycleTri::No {
                return ""
            }

            if c->movable == LifecycleTri::Yes {
                return "move-only"
            }

            if c->movable == LifecycleTri::No {
                return "not transferable"
            }

            return "not copyable"
        }

        if c->movable != LifecycleTri::No {
            return ""
        }

        // An imported type can delete its move and keep its copy; a defaulted
        // move then picks the deleted move all the same.
        if c->copyable == LifecycleTri::No {
            return "not transferable"
        }

        return "not movable"
    }

    priv fn _cat_word(self, c: LifecycleCategory) -> string {
        match c {
            case LifecycleCategory::Move {
                return "move-only (" + LangAttrs::at(LangAttrs::transfer_move()) + ")"
            } case LifecycleCategory::NonTransfer {
                return "non-transferable (deleted transfer)"
            } case LifecycleCategory::Unknown {
                return "undecided until instantiation"
            } default {
                return "copyable (" + LangAttrs::at(LangAttrs::transfer_copy()) + ")"
            }
        }
    }

    /// # per instance

    /// The rules a generic class's declaration could not decide (an
    /// Unknown fact skips them, file header, Unknown), asked again of
    /// instance `e` with its own facts (file header, Instances), appended
    /// to `out`: rule 6 (a defaulted transfer over a component the
    /// instance cannot transfer that way), rule 5 (its category against
    /// each base's), the virtual-destructor rule. Only what the pattern did
    /// NOT already report, so a failure the declaration shows is never
    /// reported again per instance. Nothing for an explicit specialization
    /// (it is a declaration of its own, checked as one) or a non-class.
    fn instance_failures(self, e: *InstanceEntry?, out: *[LifecycleFailure]) {
        if e == &null || is_null_addr(out) || e->is_explicit || e->decl == &null {
            return
        }

        if self._concrete_instance(e->decl) != e {
            return
        }

        var *body? = self.sc->body_of(e->decl)
        if body == &null {
            return
        }

        body = NameLookup::representative(body)
        if AttrFacts::is_relocatable(body) && !unwrap!(body)->is_poisoned() {
            var rsub = Substitution(self.sc)
            rsub.bind_from_record(
                self.sc->types->record(e->decl, unsafe &e->args),
            )

            self._relocatable_failures(
                body,
                &rsub,
                self._tu.str(self.sc->types->record(e->decl, unsafe &e->args)),
                &*out,
            )
        }

        if !isa_and_present<ClassDecl>(body) {
            return
        }

        var *n = cast<ClassDecl>(unwrap!(body))
        if n->is_poisoned() {
            return
        }

        var *pf = self.facts_of(body)    // the pattern's: what its declaration already decided.
        var *f  = self.facts_of(e->decl) // the instance's own.
        // The category the pattern left open, as the instance decides it.
        e->copy_denied = pf->category == LifecycleCategory::Unknown
            && (f->category == LifecycleCategory::Move
                || f->category == LifecycleCategory::NonTransfer)
        var sub = Substitution(self.sc)
        sub.bind_from_record(self.sc->types->record(e->decl, unsafe &e->args))
        var iname = self._tu.str(
            self.sc->types->record(e->decl, unsafe &e->args),
        )

        // Rule 6, per defaulted transfer constructor; rule 4b for an
        // instance whose pattern left the category open.
        var copy_ctor: *FunctionDecl? = null
        var move_ctor: *FunctionDecl? = null
        var dtor:      *FunctionDecl? = null
        for var i: usize = 0; i < n->methods.size(); ++i {
            var *m = n->methods[i]
            if is_null_addr(m) || m->is_poisoned() || m->adt_role != AdtRole::None {
                continue
            }

            if self._is_dtor(m) {
                dtor = m
            }

            if m->transfer == TransferKind::Copy && copy_ctor == &null {
                copy_ctor = m
            }

            if m->transfer == TransferKind::Move && move_ctor == &null {
                move_ctor = m
            }
        }

        if copy_ctor != &null && copy_ctor->body_kind == FnBodyKind::Default {
            self._instance_defaulted(n, &sub, iname, copy_ctor, &*out)
        }

        if move_ctor != &null && move_ctor->body_kind == FnBodyKind::Default {
            self._instance_defaulted(n, &sub, iname, move_ctor, &*out)
        }

        if dtor != &null
            && copy_ctor == &null
            && move_ctor == &null
            && pf->category == LifecycleCategory::Unknown
            && f->category == LifecycleCategory::Move
            && !self._declares_ctor(n) {
            var x = LifecycleFailure()
            x.id = DiagID::SC358E
            x.msg = f"'{iname}' is move-only and has a destructor but no constructor, so it cannot be moved: write a constructor or a {LangAttrs::quoted(LangAttrs::transfer_move())} constructor in '{self.sc->ctx->get_spelling(n->name)}'"
            x.add_note(
                DiagID::I900N,
                dtor->range,
                "the destructor is declared here",
            )

            out->push(x)
        }

        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *edge = n->derives_list.get(i)
            var *pb?  = self._base_decl(edge->base)
            var *ib?  = self._inst_base(&sub, edge->base)
            if ib == &null || isa<InterfaceDecl>(ib) {
                continue
            }

            var *bf = self.facts_of(ib)
            if bf->in_progress {
                continue
            }

            var pbf: *LifecycleFacts? = null
            if pb != &null && !isa<InterfaceDecl>(pb) {
                pbf = self.facts_of(pb)
            }

            var bn = self._tu.str(self._inst_type(&sub, edge->base->canonical))

            // Rule 5.
            var p_open = pbf == &null
                || pf->category == LifecycleCategory::Unknown
                || pbf->category == LifecycleCategory::Unknown
            if p_open
                && f->category != LifecycleCategory::Unknown
                && bf->category != LifecycleCategory::Unknown
                && f->category != LifecycleCategory::NonTransfer
                && f->category != bf->category {
                var x = LifecycleFailure()
                x.id = DiagID::SC061E
                x.msg = f"'{iname}' is {self._cat_word(f->category)}, but its base '{bn}' is {self._cat_word(bf->category)}; a derived class's lifecycle category must match its base's, or be non-transferable"
                x.add_note(
                    DiagID::I900N,
                    edge->range,
                    f"'{bn}' is a base of '{iname}' here",
                )

                if ib->range.is_valid() {
                    x.add_note(DiagID::I900N, ib->range, "base declared here")
                }

                out->push(x)
            }

            // The virtual-destructor rule.
            var p_said = pf->own_dtor_work == LifecycleTri::Yes
                && pbf != &null
                && pbf->virtual_dtor == LifecycleTri::No
            // A polymorphic base only, as at the pattern (visit_class_decl).
            if !p_said
                && f->own_dtor_work == LifecycleTri::Yes
                && bf->virtual_dtor == LifecycleTri::No
                && bf->polymorphic == LifecycleTri::Yes {
                var x = LifecycleFailure()
                x.id = DiagID::SC056E
                x.msg = f"class '{iname}' has a non-trivial destructor, but its base '{bn}' does not have a virtual destructor; deleting a '{iname}' through a '*{bn}' would run only '{bn}''s destructor and leak the rest"
                x.add_note(
                    DiagID::I900N,
                    edge->range,
                    f"'{bn}' is a base of '{iname}' here",
                )

                if ib->range.is_valid() {
                    x.add_note(
                        DiagID::I900N,
                        ib->range,
                        f"declare 'virtual fn op finally(self)' in '{bn}'",
                    )
                }

                out->push(x)
            }
        }
    }

    /// Rule 6 for defaulted transfer `x` of `n`'s instance `iname` (its
    /// arguments in `sub`): the first base, then the first field, that the
    /// instance cannot transfer the way `x` does and the pattern did not
    /// already report. One failure per constructor, as the rule has.
    priv fn _instance_defaulted(self,
                                n:           *ClassDecl,
                                sub:         *Substitution,
                                const iname: string,
                                x:           *FunctionDecl,
                                @inout out:  [LifecycleFailure]) {
        var is_copy = x->transfer == TransferKind::Copy
        var kind    = if (is_copy) => ("copy") else => "move"
        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var *edge = n->derives_list.get(i)
            var *pb?  = self._base_decl(edge->base)
            if pb != &null
                && (!isa<InterfaceDecl>(pb))
                && self._untransferable(self.facts_of(pb), is_copy).size() > 0 {
                return
            }

            var *ib? = self._inst_base(sub, edge->base)
            if ib == &null || isa<InterfaceDecl>(ib) {
                continue
            }

            var *bf = self.facts_of(ib)
            if bf->in_progress {
                continue
            }

            var why = self._untransferable(bf, is_copy)
            if why.size() == 0 {
                continue
            }

            var bn = self._tu.str(self._inst_type(sub, edge->base->canonical))
            var f  = LifecycleFailure()
            f.id  = DiagID::SC129E
            f.msg = f"'{iname}' cannot have a defaulted {kind} constructor: base '{bn}' is {why}"
            f.add_note(
                DiagID::SC129N,
                edge->range,
                f"'{bn}' is a base of '{iname}' here",
            )

            f.add_note(
                DiagID::I900N,
                x->range,
                f"the defaulted {kind} constructor is declared here",
            )

            out.push(f)
            return
        }

        var fields = self._fields(n)
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            if fd->type_ == &null || unwrap!(fd->type_)->canonical == &null {
                continue
            }

            var pff = self.facts_of_type(unwrap!(fd->type_)->canonical)
            if self._untransferable(&pff, is_copy).size() > 0 { // the declaration's own SC129E.
                return
            }

            var *it? = self._inst_type(sub, unwrap!(fd->type_)->canonical)
            var ff   = self.facts_of_type(it)
            if ff.in_progress {
                continue
            }

            var why = self._untransferable(&ff, is_copy)
            if why.size() == 0 {
                continue
            }

            var fname = self.sc->ctx->get_spelling(fd->name)
            var f     = LifecycleFailure()
            f.id = DiagID::SC129E
            f.msg = f"'{iname}' cannot have a defaulted {kind} constructor: field '{fname}' of type '{self._tu.str(it)}' is {why}"
            f.add_note(DiagID::SC129N, fd->range, f"'{fname}' declared here")
            f.add_note(
                DiagID::I900N,
                x->range,
                f"the defaulted {kind} constructor is declared here",
            )

            out.push(f)
            return
        }
    }

    /// `t` (a canonical) under `sub`, or `t` where it does not go through.
    priv fn _inst_type(self, sub: *Substitution, t: *Type?) -> *Type? {
        if t == &null {
            return t
        }

        var *c? = canon_unqual(t)
        if !unwrap!(c)->is_dependent() && !unwrap!(c)->is_instantiation_dependent() {
            return c
        }

        var *s? = sub->substitute(c)
        return if (s != &null) => (canon_unqual(s)) else => c
    }

    /// The record a base edge names under `sub`: an instance's own base.
    priv fn _inst_base(self, sub: *Substitution, t: *Type?) -> *Decl? {
        if t == &null || t->canonical == &null {
            return &null
        }

        var *c? = self._inst_type(sub, t->canonical)
        if !isa_and_present<RecordType>(c) {
            return &null
        }

        return cast<RecordType>(unwrap!(c))->decl
    }

    /// # the derived `op =`

    /// Fold a part's assignability into its owner's, for an `op =` that
    /// assigns member by member (file header, Assignment). A reason is kept
    /// for a definite No only, the first, as _absorb keeps its own.
    priv fn _absorb_assign(self, f: *LifecycleFacts, c: *LifecycleFacts, const what: string) {
        var a = lifecycle_and(f->assignable, c->assignable)
        if a == LifecycleTri::No && f->assignable != LifecycleTri::No {
            f->why_not_assignable = f"{what} cannot be assigned"
        }

        f->assignable = a
    }

    /// The transfer constructor `d`'s `op =` is derived from: the first
    /// `@copy` / `@move` constructor that takes `Self` (the shape
    /// _check_transfer_shapes accepts and stamps). Null when none is
    /// written: C++'s implicit assignment is then the derived one. A marker
    /// on a constructor that does not take `Self` makes no transfer
    /// constructor to C++, so nothing derives from it. Rules 1 and 3 poison
    /// the ones they reject.
    priv fn _assign_source(self, d: *Decl) -> *FunctionDecl? {
        var methods = self._methods(d)
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || m->is_poisoned() || m->transfer == TransferKind::NotTransfer {
                continue
            }

            var selfp: *ParamDecl? = null
            var other: *ParamDecl? = null
            for var j: usize = 0; j < m->params.size(); ++j {
                var *q = m->params[j]
                if is_null_addr(q) {
                    continue
                }

                if q->is_self {
                    selfp = q
                    continue
                }

                if other == &null {
                    other = q
                }
            }

            if selfp == &null || other == &null {
                continue
            }

            if selfp->type_ == &null || unwrap!(selfp->type_)->canonical == &null {
                continue
            }

            if other->type_ == &null || unwrap!(other->type_)->canonical == &null {
                continue
            }

            if canon_unqual(unwrap!(other->type_)->canonical) != canon_unqual(
                unwrap!(selfp->type_)->canonical,
            ) {
                continue
            }

            return m
        }

        return &null
    }

    /// The first field of `d` (a base's, after its own) holding an address
    /// its destructor could release: a pointer field, directly or inside a
    /// by-value part whose type has no destructor of its own (a fixed
    /// array, a nullable, a tuple, a trivially destroyed record). A part
    /// whose type has a destructor releases what it holds itself, and a
    /// part whose type depends on a generic parameter is not counted unless
    /// it is a pointer and `generic_ptrs` is set. `depth` bounds the walk on
    /// an ill-formed by-value cycle.
    priv fn _address_field(self, d: *Decl?, depth: u32, generic_ptrs: bool) -> *FieldDecl? {
        if d == &null || depth > 16 {
            return &null
        }

        var fields = self._fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            if fd->type_ != &null
                && self._type_holds_address(unwrap!(fd->type_)->canonical, depth, generic_ptrs) {
                return fd
            }
        }

        if isa<ClassDecl>(d) {
            var *c = cast<ClassDecl>(d)
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *bd? = self._base_decl(c->derives_list.get(i)->base)
                var *fd? = self._address_field(bd, depth + 1, generic_ptrs)
                if fd != &null {
                    return fd
                }
            }
        }

        return &null
    }

    /// The field of `n` (or of a base) holding an address that `n`'s
    /// destructor may release: a destructor with a body, in a record that
    /// holds an address by value (_address_field). With `empty_counts`
    /// false (the defaulted-move form) an empty body (the `virtual fn op
    /// finally(self) { }` of a polymorphic base) releases nothing, and a
    /// pointer to a generic parameter counts. &null otherwise.
    priv fn _released_field(self,
                            n:            *ClassDecl,
                            dtor:         *FunctionDecl?,
                            empty_counts: bool) -> *FieldDecl? {
        if dtor == &null
            || dtor->body_kind == FnBodyKind::Default
            || dtor->body_kind == FnBodyKind::Delete {
            return &null
        }

        var *body? = dtor->body_block
        if !empty_counts
            && dtor->body_kind == FnBodyKind::Block
            && body != &null
            && body->body.size() == 0 {
            return &null
        }

        return self._address_field(n, 0, !empty_counts)
    }

    /// _address_field for one by-value part of type `t_in`.
    priv fn _type_holds_address(self, t_in: *Type?, depth: u32, generic_ptrs: bool) -> bool {
        if t_in == &null || depth > 16 {
            return false
        }

        // With `generic_ptrs` a pointer is an address whatever its
        // pointee, so `*T` and `*T?` in a pattern count; without, a part
        // that depends on a generic parameter never does.
        var *t? = canon_unqual(self._through(t_in))
        if t == &null || (!generic_ptrs && (t->is_dependent() || t->is_instantiation_dependent())) {
            return false
        }

        if isa<PointerType>(t) {
            return true
        }

        if isa<FixedArrayType>(t) {
            return self._type_holds_address(
                cast<FixedArrayType>(t)->element,
                depth + 1,
                generic_ptrs,
            )
        }

        if isa<NullableType>(t) {
            return self._type_holds_address(
                cast<NullableType>(t)->inner,
                depth + 1,
                generic_ptrs,
            )
        }

        if t->is_dependent() || t->is_instantiation_dependent() {
            return false
        }

        if self._tu.is_tuple(t) {
            var elems = self._tu.tuple_elems(t)
            for var i: usize = 0; i < elems.size(); ++i {
                if self._type_holds_address(elems[i], depth + 1, generic_ptrs) {
                    return true
                }
            }

            return false
        }

        if isa<RecordType>(t) {
            var *rd? = cast<RecordType>(t)->decl
            if rd == &null || self.facts_of(rd)->trivial_dtor != LifecycleTri::Yes {
                return false
            }

            return self._address_field(rd, depth + 1, generic_ptrs) != &null
        }

        return false
    }

    /// A by-value field or a base whose type depends on a generic
    /// parameter (_dependent_base asks any type): what leaves a body's
    /// verdict open in the pattern, and what InterfaceEmitter constrains a
    /// Constrained `op =` on: the same test over the same lists.
    priv fn _has_dependent_part(self, d: *Decl) -> bool {
        var fields = self._fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            if self._dependent_base(fd->type_) {
                return true
            }
        }

        if isa<ClassDecl>(d) {
            var *c = cast<ClassDecl>(d)
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                if self._dependent_base(c->derives_list.get(i)->base) {
                    return true
                }
            }
        }

        return false
    }

    /// How `d`'s `op =`, derived from `x`, is given to C++.
    priv fn _assign_form(self, d: *Decl, x: *FunctionDecl?) -> AssignForm {
        if x == &null {
            return AssignForm::Implicit
        }

        if x->body_kind == FnBodyKind::Delete {
            return AssignForm::Deleted
        }

        var *f = self.facts_of(d)
        if f->assignable == LifecycleTri::No {
            return AssignForm::Deleted
        }

        // Member by member: C++'s `= default` is the derived one, and an
        // instance whose part cannot be assigned has it deleted by C++.
        if x->body_kind == FnBodyKind::Default {
            return AssignForm::Default
        }

        // Open only where a dependent part leaves destruction or a vptr to
        // the instance. A record open only because an instance it holds
        // reads its pattern's facts depends on nothing, so it has nothing to
        // constrain on; it is rebuilt, as its destructor already assumes.
        if f->assignable == LifecycleTri::Unknown && self._has_dependent_part(d) {
            return AssignForm::Constrained
        }

        return AssignForm::Body
    }

    /// The transfers `d` declares beside its destructor when it writes no
    /// transfer constructor (Declarations.k ImplicitTransfer). C++ declares
    /// no implicit move beside a user-declared destructor, so a MOVE record
    /// left to C++ falls back to its copy, which a move-only part deletes.
    /// A COPY record keeps C++'s implicit copy and gets no move: a record
    /// has one transfer, its category's. A record with no constructor is an
    /// aggregate to C++ and is built as one; declaring a constructor of any
    /// kind would end that, so it declares nothing.
    priv fn _implicit_transfer(self, d: *Decl) -> ImplicitTransfer {
        if decl_is_imported(d) {
            return ImplicitTransfer::None
        }

        var dtor    = false
        var ctor    = false
        var methods = self._methods(d)
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) {
                continue
            }

            if m->transfer != TransferKind::NotTransfer {
                return ImplicitTransfer::None
            }

            if self._is_dtor(m) {
                dtor = true
            } else if decl_is_ctor(m, self.sc->ctx) {
                ctor = true
            }
        }

        if !dtor || !ctor {
            return ImplicitTransfer::None
        }

        var *f = self.facts_of(d)
        if f->category == LifecycleCategory::Move {
            return ImplicitTransfer::Move
        }

        if f->category != LifecycleCategory::Unknown {
            return ImplicitTransfer::None
        }

        // A part that is known not to copy decides against the copy for
        // every instance; C++ defines the defaulted move as deleted for an
        // instance whose parts cannot move either.
        if f->copyable == LifecycleTri::No {
            return ImplicitTransfer::Move
        }

        return ImplicitTransfer::Open
    }

    /// `n` declares a constructor of its own (a transfer one included).
    priv fn _declares_ctor(self, n: *ClassDecl) -> bool {
        for var i: usize = 0; i < n->methods.size(); ++i {
            var *m = n->methods[i]
            if !is_null_addr(m) && ctor_init_is_ctor(self.sc, m) {
                return true
            }
        }

        return false
    }

    /// The one writer of ClassDecl / StructDecl::assign_from, assign_form
    /// (file header, Assignment) and implicit_transfer.
    priv fn _derive_assign(self, d: *Decl) {
        var *x?  = self._assign_source(d)
        var form = self._assign_form(d, x)
        var it   = self._implicit_transfer(d)
        if isa<ClassDecl>(d) {
            var *c = cast<ClassDecl>(d)
            c->assign_from       = x
            c->assign_form       = form
            c->implicit_transfer = it
        } else if isa<StructDecl>(d) {
            var *s = cast<StructDecl>(d)
            s->assign_from       = x
            s->assign_form       = form
            s->implicit_transfer = it
        }
    }

    /// # assignment

    /// `a = b` where the derived `op =` of a's record does not exist (file
    /// header, Assignment): an error here, in Kairo's terms, rather than
    /// clang's about a deleted operator. A definite No only. A compound
    /// operator is a user or a builtin one, never this.
    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if is_null_addr(n) || n->is_poisoned() {
            return true
        }

        if self.assign_refused_here(self._fn, n) != &null {
            self.refuse_assign(n)
        }

        return true
    }

    /// The record `n` assigns when this pass reports `n` (SC071E) in a body
    /// of `fn_`, else null. MoveCheck asks before its own SC182E on the
    /// right-hand side, so one of the two reports it.
    pub fn assign_refused_here(self, fn_: *FunctionDecl?, n: *AssignOperatorExpr) -> *Decl? {
        if is_null_addr(n->lhs) {
            return &null
        }

        // `self.k = v` on a const field is its one initialization, a
        // mem-initializer (Compiler/Spec/Codegen.md#emitir split) that constructs rather than
        // assigns; CtorInitCheck reports any other write to it.
        var *sf? = ctor_init_self_field(n->lhs)
        if sf != &null && unwrap!(sf)->is_const() {
            return &null
        }

        // A constructor's own field may be built by this write rather than
        // assigned (AssignOperatorExpr::ci_init), which CtorInitCheck
        // decides after this pass and MoveCheck; it calls refuse_assign for
        // the rest.
        if ctor_own_field_write(self.sc, fn_, n->lhs) != &null {
            return &null
        }

        return self._unassigned_record(n)
    }

    /// The record of `n`'s left side when `n` is a plain `a = b` and that
    /// record has no `op =` at all (facts `assignable` No), else null. A
    /// `T?` or any other non-record left side is never this.
    priv fn _unassigned_record(self, n: *AssignOperatorExpr) -> *Decl? {
        if n->op_token.kind != TokenKind::OpEqual {
            return &null
        }

        if is_null_addr(n->lhs) || n->lhs->type_ == &null {
            return &null
        }

        var *rd? = self._tu.record_decl(canon_unqual(n->lhs->type_))
        if rd == &null || self.facts_of(unwrap!(rd))->assignable != LifecycleTri::No {
            return &null
        }

        return rd
    }

    /// SC071E at `n`, a plain `a = b` whose record has no `op =` at all
    /// (facts `assignable` No). True when reported.
    pub fn refuse_assign(self, n: *AssignOperatorExpr) -> bool {
        var *rd? = self._unassigned_record(n)
        if rd == &null {
            return false
        }

        var *c? = canon_unqual(n->lhs->type_)
        var *f  = self.facts_of(unwrap!(rd))
        var b = self.sc->diag->report(
            DiagID::SC071E,
            n->range.start,
            f"cannot assign a '{self._tu.str(c)}': {f->why_not_assignable}",
        )

        b.first(n->range)
        b.note(rd->range.start, type_declared_here())->child_first(rd->range)
        // `op =` cannot be written (rule 2), so there is no assignment to
        // suggest: the value has to be built anew.
        if f->poly_rebuild {
            b.note(
                rd->range.start,
                "a polymorphic class whose transfer constructor has a body cannot be assigned; construct a new value",
            )
        }

        b.emit()
        self.n_errored += 1
        return true
    }

    /// # helpers

    /// `fn op finally(self)`: the destructor. DeclImport keys an imported one
    /// the same way (KwFinally).
    priv fn _is_dtor(self, m: *FunctionDecl) -> bool {
        if !m->is_operator {
            return false
        }

        if m->op_token.size() == 0 {
            return false
        }

        return m->op_token[0].kind == TokenKind::KwFinally
    }

    /// The `@copy` constructor that makes a copy of Kairo record `d_in`
    /// need a non-const source that is not a temporary, or null: the
    /// record's own `@copy fn X(self, other: Self)` (C++ `X(X&)`; a class
    /// declares one transfer constructor, so it then has no move either),
    /// or, for a record that declares no transfer constructor, that of a
    /// base or a by-value field: C++ then gives it `X(X&)` and defines its
    /// move as deleted. `via` is set to the first field on that path, and
    /// left null for the record's own constructor or a base's; `owner` to
    /// the record that declares the constructor. An imported record is
    /// clang's to diagnose; a dependent field decides nothing.
    pub fn mutable_source_copy(self,
                               d_in:  *Decl?,
                               via:   *(*FieldDecl?),
                               owner: *(*Decl?)) -> *FunctionDecl? {
        return self._mutable_source_copy(d_in, via, owner, 0)
    }

    priv fn _mutable_source_copy(self,
                                 d_in:  *Decl?,
                                 via:   *(*FieldDecl?),
                                 owner: *(*Decl?),
                                 depth: u32) -> *FunctionDecl? {
        if d_in == &null || depth > 8 {
            return &null
        }

        var *d? = NameLookup::representative(d_in)
        if d == &null || decl_is_imported(d) {
            return &null
        }

        var *pat? = self._tu.pattern_of(d)
        if pat == &null {
            pat = d
        }

        var ms                     = self._methods(pat)
        var written                = false
        var nc:     *FunctionDecl? = null
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if is_null_addr(m) || m->transfer == TransferKind::NotTransfer {
                continue
            }

            written = true
            if m->transfer == TransferKind::Move || m->body_kind == FnBodyKind::Delete {
                return &null
            }

            if ClassLifecycle::copy_source_param(m) == &null
                || unwrap!(ClassLifecycle::copy_source_param(m))->is_const {
                return &null
            }

            nc = m
        }

        if written {
            if nc != &null && !is_null_addr(owner) {
                *owner = pat
            }

            return nc
        }

        if isa<ClassDecl>(pat) {
            var *c = cast<ClassDecl>(pat)
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *be = c->derives_list.get(i)
                if is_null_addr(be) || is_null_addr(be->base) || be->base->canonical == &null {
                    continue
                }

                if unwrap!(be->base->canonical)->is_dependent() {
                    continue
                }

                var none: *FieldDecl? = null
                var *r? = self._mutable_source_copy(
                    self._tu.record_decl(canon_unqual(be->base->canonical)),
                    &none,
                    owner,
                    depth + 1,
                )

                if r != &null {
                    return r
                }
            }
        }

        var fs = self._fields(pat)
        for var i: usize = 0; i < fs.size(); ++i {
            var *fd = fs[i]
            if is_null_addr(fd)
                || fd->is_static()
                || fd->type_ == &null
                || unwrap!(fd->type_)->canonical == &null
                || unwrap!(unwrap!(fd->type_)->canonical)->is_dependent() {
                continue
            }

            var none: *FieldDecl? = null
            var *r? = self._mutable_source_copy(
                self._tu.record_decl(canon_unqual(unwrap!(fd->type_)->canonical)),
                &none,
                owner,
                depth + 1,
            )

            if r != &null {
                if !is_null_addr(via) && *via == &null {
                    *via = fd
                }

                return r
            }
        }

        return &null
    }

    /// The source parameter of transfer constructor `m` (the first after
    /// `self`), or null.
    pub static fn copy_source_param(m: *FunctionDecl?) -> *ParamDecl? {
        if m == &null {
            return &null
        }

        for var j: usize = 0; j < m->params.size(); ++j {
            var *q = m->params[j]
            if !is_null_addr(q) && !q->is_self {
                return q
            }
        }

        return &null
    }

    priv fn _methods(self, d: *Decl?) -> [*FunctionDecl] {
        var out: [*FunctionDecl]
        var lst: unsafe *FrozenList<*FunctionDecl> = &null
        if isa_and_present<ClassDecl>(d) {
            lst = unsafe &cast<ClassDecl>(unwrap!(d))->methods
        } else if isa_and_present<StructDecl>(d) {
            lst = unsafe &cast<StructDecl>(unwrap!(d))->methods
        } else if isa_and_present<UnionDecl>(d) {
            lst = unsafe &cast<UnionDecl>(unwrap!(d))->methods
        }

        if lst == &null {
            return out
        }

        for var i: usize = 0; i < lst->size(); ++i {
            var *m = (*lst)[i]
            // An ADT layout record's role functions are compiler-made C++
            // (EnumLayoutLowering): no rule about what a user may declare,
            // and no fact a user's declaration decides, is about them.
            if !is_null_addr(m) && m->adt_role != AdtRole::None {
                continue
            }

            out.push(m)
        }

        return out
    }

    priv fn _fields(self, d: *Decl?) -> [*FieldDecl] {
        var out: [*FieldDecl]
        var lst: unsafe *FrozenList<*FieldDecl> = &null
        if isa_and_present<ClassDecl>(d) {
            lst = unsafe &cast<ClassDecl>(unwrap!(d))->fields
        } else if isa_and_present<StructDecl>(d) {
            lst = unsafe &cast<StructDecl>(unwrap!(d))->fields
        } else if isa_and_present<UnionDecl>(d) {
            lst = unsafe &cast<UnionDecl>(unwrap!(d))->fields
        }

        if lst == &null {
            return out
        }

        for var i: usize = 0; i < lst->size(); ++i {
            out.push((*lst)[i])
        }

        return out
    }

    /// The record decl a base edge names, or null (unresolved, dependent).
    /// Read through the instance being computed, if any (_through): an
    /// instance's `derives Base<T>` is its own `Base<i32>`.
    priv fn _base_decl(self, t: *Type?) -> *Decl? {
        if t == &null || t->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(self._through(canon_unqual(t->canonical)))
        if !isa_and_present<RecordType>(c) {
            return &null
        }

        return cast<RecordType>(unwrap!(c))->decl
    }

    /// A base edge _base_decl has no decl for because it names a generic
    /// parameter (`derives T`), as opposed to one T could not resolve.
    priv fn _dependent_base(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var *c? = canon_unqual(self._through(canon_unqual(t->canonical)))
        return unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent()
    }
}

/// `self` as a ParamDecl, the one place the question is answered.
pub fn ctor_init_is_self(e: *Expr?) -> bool {
    var *ni? = dyn_cast_if_present<NamedIdentExpr>(e)
    if ni == &null || ni->resolved_decl == &null {
        return false
    }

    var *p? = dyn_cast_if_present<ParamDecl>(ni->resolved_decl)
    return p != &null && p->is_self
}

/// The field `e` names when it is exactly `self.f` (one step), else null.
pub fn ctor_init_self_field(e: *Expr) -> *FieldDecl? {
    var *c? = dyn_cast<ChainExpr>(e)
    if c == &null || c->steps.size() != 1 || !ctor_init_is_self(c->base) {
        return &null
    }

    var *st = c->steps.get(0)
    if st->resolved_decl == &null || !isa_and_present<FieldDecl>(st->resolved_decl) {
        return &null
    }

    var *f = cast<FieldDecl>(unwrap!(st->resolved_decl))
    if f->is_static() {
        return &null
    }

    return f
}

/// A constructor: a method named after the type it is declared in
/// (StmtTyping's rule), not an ADT's generated member.
pub fn ctor_init_is_ctor(sc: *SemaContext, f: *FunctionDecl) -> bool {
    return f->adt_role == AdtRole::None && decl_is_ctor(f, sc->ctx)
}

/// The field `lhs` names when it is `self.f` inside `fn_`, a constructor of
/// f's own record, else null. Such a write builds f or assigns it, which
/// only CtorInitCheck knows (AssignOperatorExpr::ci_init).
pub fn ctor_own_field_write(sc: *SemaContext, fn_: *FunctionDecl?, lhs: *Expr) -> *FieldDecl? {
    var *f? = ctor_init_self_field(lhs)
    if f == &null || fn_ == &null || !ctor_init_is_ctor(sc, unwrap!(fn_)) {
        return &null
    }

    if unwrap!(fn_)->semantic_dc != unwrap!(f)->semantic_dc {
        return &null
    }

    return f
}

/// The facts of `t` say that destroying a value of it runs code: its
/// destructor is not trivial, written or not (a held string or array
/// counts). A type that hangs on a parameter answers by its declaration
pub fn has_destructor(sc: *SemaContext, t: *Type?) -> bool {
    return lifecycle_of(sc)->facts_of_type(t).trivial_dtor == LifecycleTri::No
}

/// has_destructor, and false for every dependent type
pub fn type_destroys(sc: *SemaContext, t: *Type?) -> bool {
    return t != &null && !unwrap!(t)->is_dependent() && has_destructor(sc, t)
}

/// Where a value crosses a C call.
pub enum CValueAt {
    Param,
    Result,
    Tail, ///< in the `...` of a C variadic function.
}

/// A value of `t` has no by-value form in a C call. As a parameter or a
/// result it has one when its bytes are the value (LifecycleFacts::
/// relocatable): any other record is passed by address, which C reads as the
/// value. In the `...` tail clang copies the bytes and runs nothing, so the
/// copy and the destructor must both be trivial, and `@relocatable` does not
/// help.
///
/// The Microsoft C++ ABI also uses the address of some relocatable records:
/// of a result whose copy, move or destructor is not trivial, and on a 64-bit
/// target of a parameter that has a transfer constructor with a body, or that
/// only moves.
///
/// False for a dependent type, which its instance decides, for a type kept as
/// C++ text, whose facts are a guess on the safe side: the backend judges it,
/// and for an array parameter: it is the address of the first element, in C
/// as here, so what the elements are does not matter.
pub fn no_c_value_form(sc: *SemaContext, t: *Type?, at: CValueAt) -> bool {
    var *c? = canon_unqual(t)
    if c == &null || c->is_dependent() || c->is_instantiation_dependent() || isa<OpaqueFFIType>(c) {
        return false
    }

    if at == CValueAt::Param && isa<FixedArrayType>(c) {
        return false
    }

    var f = lifecycle_of(sc)->facts_of_type(c)
    if f.relocatable == LifecycleTri::No && at != CValueAt::Tail {
        return true
    }

    if at == CValueAt::Param {
        return sc->ms_abi()
            && sc->ctx->ci->target.pointer_width == 64
            && (f.transfer_code == LifecycleTri::Yes || f.copyable == LifecycleTri::No)
    }

    return (at == CValueAt::Tail || sc->ms_abi())
        && (f.trivially_copyable == LifecycleTri::No || f.trivial_dtor == LifecycleTri::No)
}

/// Why no_c_value_form says so of a `t` with the facts `f`, as a parameter or
/// a result. For the Microsoft C++ ABI it leaves out that `t` is not marked
/// `@relocatable`: the marker gives a result no by-value form there.
pub fn no_c_value_why(sc: *SemaContext, f: *const LifecycleFacts, at: CValueAt) -> string {
    if f->relocatable != LifecycleTri::No {
        return if (at == CValueAt::Result) => ("it has a destructor or a transfer constructor with a body, and this target returns the address of such a record")
               else => "it has a transfer constructor with a body or only moves, and this target passes the address of such a record"
    }

    const unmarked = " and is not marked '@relocatable'"
    if sc->ms_abi() && f->why_not_relocatable.ends_with(unmarked) {
        return f->why_not_relocatable[0..f->why_not_relocatable.size() - unmarked.size()].copy()
    }

    return f->why_not_relocatable.copy()
}

/// THE ClassLifecycle of `sc`'s run: Sema owns it and publishes it on
/// SemaContext::lifecycle, untyped there because this file imports that one.
/// Every reader comes through here, so the facts are one memo per TU.
pub fn lifecycle_of(sc: *SemaContext?) -> *ClassLifecycle {
    if sc == &null || sc->lifecycle == &null {
        kairo::std::ice_fail("lifecycle facts read before Sema created them")
    }

    return unsafe ((sc->lifecycle as unsafe *ClassLifecycle) as *ClassLifecycle)
}

/// One of `types` has a destructor to run where `sub` binds the parameters.
pub fn any_drops(sc: *SemaContext, types: FrozenList<*Type>, sub: *Substitution) -> bool {
    for var i: usize = 0; i < types.size(); ++i {
        if lifecycle_of(sc)->drops(sub->substitute(types[i])) {
            return true
        }
    }

    return false
}

/// `written` is a record whose category is MOVE, so passing a value of it
/// moves the value (Doc: Ownership, Function Parameters). Overload resolution
/// binds such an lvalue as an xvalue and MoveCheck counts the move, both
/// from this one answer. A category that hangs on a generic parameter is
/// not MOVE here; the instance decides. A `T?` moves when its `T` does:
/// passing it hands on the payload, and `*T?` holds a pointer, which copies.
pub fn moves_on_pass(sc: *SemaContext, written: *Type?) -> bool {
    if written == &null {
        return false
    }

    var tu  = TypeUtil(sc)
    var *t? = tu.strip_nullables(written)
    var *d? = tu.record_decl(t)
    if d == &null || isa<InterfaceDecl>(d) {
        return false
    }

    // A tuple's facts are its elements' (facts_of_type), not its pattern's,
    // which hang on the parameters and would read Unknown.
    if tu.is_tuple(t) {
        return lifecycle_of(sc)->facts_of_type_concrete(
            t,
            "moves_on_pass",
        ).category == LifecycleCategory::Move
    }

    return lifecycle_of(sc)->facts_of(d)->category == LifecycleCategory::Move
}

/// The facts of `t` say it has no copy, an array by its elements (cannot_copy
/// answers for the array itself)
pub fn has_no_copy(sc: *SemaContext, t: *Type?) -> bool {
    return lifecycle_of(sc)->facts_of_type(t).copyable == LifecycleTri::No
}

/// `t` (through a C++ reference) definitely cannot be copied: a record, a
/// tuple or a nullable of one whose facts say so, or an array, which is no
/// value whatever its elements are (collections.mdx). A type that hangs on
/// a generic parameter is not one here; its instance decides
/// (binder_mode_by_instance).
///
/// A plain `for` or `case` binder of such a type borrows its element
/// read-only rather than copying it (control-flow.mdx, Loop binders).
pub fn cannot_copy(sc: *SemaContext, t: *Type?) -> bool {
    return isa_and_present<FixedArrayType>(TypeUtil(sc).as_value(t))
        || _cannot_transfer(sc, t, false)
}

/// `t` is a dependent type whose category its instance decides: one body
/// serves the instances that copy a value of it and those that only move it.
pub fn instance_decides(sc: *SemaContext, t: *Type?) -> bool {
    var *c? = canon_unqual(t)
    return c != &null
        && (c->is_dependent() || c->is_instantiation_dependent())
        && lifecycle_of(sc)->facts_of_type(c).category == LifecycleCategory::Unknown
}

/// `t` (through a C++ reference) definitely cannot be moved, so not handed
/// on at all (a NON_TRANSFER record): a value of it is built where it is
/// kept. Dependent: the instance decides, as for cannot_copy.
pub fn cannot_move(sc: *SemaContext, t: *Type?) -> bool {
    return _cannot_transfer(sc, t, true)
}

/// cannot_move, and for a type that hangs on a generic parameter what its
/// own declaration says: `Pin<T>` whose `@move` is deleted for every T.
pub fn never_moves(sc: *SemaContext, t: *Type?) -> bool {
    return _cannot_transfer(sc, t, true, true)
}

/// `open`: a type that hangs on a generic parameter is judged too.
priv fn _cannot_transfer(sc: *SemaContext, t: *Type?, by_move: bool, open: bool = false) -> bool {
    if t == &null {
        return false
    }

    var tu  = TypeUtil(sc)
    var *c? = tu.as_value(t)
    if c == &null || !open && (c->is_dependent() || c->is_instantiation_dependent()) {
        return false
    }

    var *r? = tu.record_decl(tu.strip_nullables(c))
    if r == &null || isa<InterfaceDecl>(r) {
        return false
    }

    if tu.is_tuple(c) || isa<NullableType>(unwrap!(canon_unqual(c))) {
        var tf = lifecycle_of(sc)->facts_of_type(c)
        return if (by_move) => (tf.movable == LifecycleTri::No)
               else => (tf.copyable == LifecycleTri::No)
    }

    var *f = lifecycle_of(sc)->facts_of(r)
    return if (by_move) => (f->movable == LifecycleTri::No)
           else => (f->copyable == LifecycleTri::No)
}

/// SC051E for a value of `t` moved where `t` cannot be (cannot_move), as
/// data: the message says why, the note is at the deleted `@move` the type
/// declares, else its deleted `@copy`, else a field that cannot be moved,
/// else the type. A tuple is declared nowhere: no note. MoveCheck reports
/// it at the moved value, ConformanceChecking at the use of an instance
/// whose signature moves one, so both read the same.
pub fn unmovable_failure(sc: *SemaContext, t: *Type) -> LifecycleFailure {
    var tu   = TypeUtil(sc)
    var x    = LifecycleFailure()
    var *c?  = tu.as_value(t)
    var *rd? = tu.record_decl(c)
    x.id = DiagID::SC051E
    if c == &null || rd == &null {
        x.msg = f"cannot move a value of type '{tu.str(t)}'"
        return x
    }

    // A tuple's facts are its elements' (facts_of_type); its pattern's
    // hang on the parameters.
    if tu.is_tuple(c) {
        var tf = lifecycle_of(sc)->facts_of_type(c)
        x.msg = f"cannot move a value of type '{tu.str(c)}': {tf.why_not_movable}"
        return x
    }

    x.msg = f"cannot move a value of type '{tu.str(c)}': {lifecycle_of(sc)->facts_of(unwrap!(rd))->why_not_movable}"
    var *mv? = deleted_transfer_ctor(unwrap!(rd), TransferKind::Move)
    var *cp? = deleted_transfer_ctor(unwrap!(rd), TransferKind::Copy)
    var *fd? = _unmovable_field(sc, unwrap!(rd))
    if mv != &null {
        x.add_note(
            DiagID::I900N,
            mv->range,
            "the move constructor is deleted here",
        )
    } else if cp != &null {
        x.add_note(
            DiagID::I900N,
            cp->range,
            "the copy constructor is deleted here, and a declared copy constructor leaves the type no move constructor",
        )
    } else if fd != &null {
        x.add_note(
            DiagID::I900N,
            fd->range,
            f"field '{sc->ctx->get_spelling(fd->name)}' cannot be moved",
        )
    } else {
        x.add_note(DiagID::I900N, unwrap!(rd)->range, type_declared_here())
    }

    return x
}

/// The `@copy ... = delete` (`kind` Copy) or `@move ... = delete` (`kind`
/// Move) a Kairo class or struct `rd` declares itself, or null (an
/// imported record, or one that lacks the transfer for another reason:
/// a field, a base, the other transfer constructor alone).
pub fn deleted_transfer_ctor(rd: *Decl, kind: TransferKind) -> *FunctionDecl? {
    if decl_is_imported(rd) {
        return &null
    }

    var *cd? = dyn_cast<ClassDecl>(rd)
    if cd != &null {
        return _deleted_transfer_in(&cd->methods, kind)
    }

    var *sd? = dyn_cast<StructDecl>(rd)
    if sd != &null {
        return _deleted_transfer_in(&sd->methods, kind)
    }

    return &null
}

priv fn _deleted_transfer_in(methods: *FrozenList<*FunctionDecl>,
                             kind:    TransferKind) -> *FunctionDecl? {
    for var i: usize = 0; i < methods->size(); ++i {
        var *m = (*methods)[i]
        if !is_null_addr(m) && m->transfer == kind && m->body_kind == FnBodyKind::Delete {
            return m
        }
    }

    return &null
}

/// The first instance field of the Kairo class or struct `rd` whose type
/// cannot be moved, or null.
priv fn _unmovable_field(sc: *SemaContext, rd: *Decl) -> *FieldDecl? {
    var *cd? = dyn_cast<ClassDecl>(rd)
    if cd != &null {
        return _unmovable_field_in(sc, &cd->fields)
    }

    var *sd? = dyn_cast<StructDecl>(rd)
    if sd != &null {
        return _unmovable_field_in(sc, &sd->fields)
    }

    return &null
}

priv fn _unmovable_field_in(sc: *SemaContext, fields: *FrozenList<*FieldDecl>) -> *FieldDecl? {
    for var i: usize = 0; i < fields->size(); ++i {
        var *f = (*fields)[i]
        // A field's written type is its spelling; the record is its canonical.
        if !is_null_addr(f)
            && f->storage != StorageClass::Static
            && cannot_move(sc, _canon_or(f->type_)) {
            return f
        }
    }

    return &null
}

/// `t`'s canonical type, or `t` when it has none.
priv fn _canon_or(t: *Type?) -> *Type? {
    if t != &null && t->canonical != &null {
        return t->canonical
    }

    return t
}

/// The Kairo record `t` names when it is copy-only: it writes a `@copy`
/// constructor, so it has no move of its own (Doc: Parameter Modes, `@move`
/// is checked). Null for a dependent type (the instance decides), a tuple,
/// a record imported from C++ (clang's constructors, nothing written) and
/// a record that writes no transfer constructor (DEFAULT, folded).
pub fn copy_only_record(sc: *SemaContext, t: *Type?) -> *Decl? {
    if t == &null {
        return &null
    }

    var tu  = TypeUtil(sc)
    var *c? = tu.as_value(t)
    if c == &null || c->is_dependent() || c->is_instantiation_dependent() || tu.is_tuple(c) {
        return &null
    }

    var *r? = tu.record_decl(c)
    if r == &null
        || isa<InterfaceDecl>(r)
        || decl_is_imported(r)
        || MemberLookup::filled_by_clang(r) {
        return &null
    }

    var *f = lifecycle_of(sc)->facts_of(r)
    if !f->user_transfer || f->category != LifecycleCategory::Copy {
        return &null
    }

    return r
}

/// SC001E as data for `@move` on the parameter `pname` of `rd`, a record
/// copy_only_record named: the declaration reports it with a fix-it, an
/// instance (DestructibleCheck) at its use with the chain.
pub fn copy_only_move_failure(sc:          *SemaContext,
                              rd:          *Decl,
                              const pname: string) -> LifecycleFailure {
    var mv = LangAttrs::at(LangAttrs::param_move())
    var cn = TypeUtil(sc).decl_name(rd)
    var x  = LifecycleFailure()
    x.msg = f"parameter '{pname}' cannot be '{mv}': '{cn}' is copy-only and has no move"
    x.add_note(
        DiagID::I900N,
        rd->range,
        f"'{cn}' declares '{LangAttrs::at(LangAttrs::transfer_copy())}' and no '{mv}' constructor",
    )

    return x
}

/// `t` hangs on a generic parameter, so whether a plain binder of it copies
/// or borrows is each instance's: it borrows where the instance cannot copy
/// the value.
pub fn binder_mode_by_instance(t: *Type?) -> bool {
    return t != &null && (t->is_dependent() || t->is_instantiation_dependent())
}
