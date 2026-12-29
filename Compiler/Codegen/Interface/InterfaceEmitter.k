/// --- The Kairo Project --------- Codegen/Interface/InterfaceEmitter.k --- ///
///
/// Emit an EmitPlan as C++ declarations. Two callers, one emitter
/// (Compiler/Spec/Codegen.md#plan-modes): Backend for a TU's preamble
///     (TokenSink),
/// EmitCXXHeader for the module's interop header (TextSink).
///
///   \par Where its parts are
///     This file holds the class: its fields, construction, run() (the
///     walk over the plan's tiers), the header prologue, the namespace
///     wrapping and the helpers every part uses. The rest of its methods
///     are `extend InterfaceEmitter` blocks, one file per concern, reaching
///     the fields as `prot` (Codegen/module.k makes Codegen/ one module); a
///     helper only its own part calls stays `priv` there:
///       Records.k             forward declarations, record definitions
///       Derived.k             derived comparisons and assignment, unions
///       Helpers.k             the runtime helper blocks (HelperBlock)
///       Enums.k               plain enums, ADT enums, niche records
///       Interop.k             C++ factories and allocation operators
///       Fields.k              field initializers, ctor slots, static fields
///       Functions.k           functions, extension scopes, instantiations
///
///   \par Text fragments, one per declaration
///     Every declaration is built as a C++ string and landed through
///     EmitSink::spell() anchored on the decl's name span. The string is a
///     pure function of the decl, so the same class is the same bytes in
///     every TU and in the header. That is the whole ODR argument, and it
///     is why nothing here is per-sink.
///
///   \par ADT enums
///     Written as the record EnumLayoutLowering built (EnumDecl::
///     adt_layout), under the enum's own name and template head (_adt_def).
///     Its role functions are the one place a declaration here carries
///     bodies and constraints: they have no Kairo spelling, so the text is
///     rendered from FunctionDecl::adt_role / adt_form, and it is still a
///     pure function of the decl. The constraints are C++ mechanics over the
///     record's flags, never a Kairo requires_clause.
///
///   \par Derived assignment
///     A record's `op =` is derived from its transfer constructor and has
///     no Kairo decl. ClassLifecycle decides how (ClassDecl / StructDecl::
///     assign_form) and _derived_assign writes it after the methods, a pure
///     function of the record. With a body it is the other member that
///     carries one in the class: destroy, then rebuild through the global
///     placement `::new`, so a TU or header that writes one asks the sink
///     for <new> before any class (_needs_new). Included, not declared:
///     libc++ declares that operator with an abi_tag and, from C++26,
///     constexpr, and clang rejects a redeclaration that differs, whichever
///     of the two comes first.
///
///   \par Field initializers
///     A default is a C++ default member initializer. A constant
///     FieldInitLowering folded is spelled as it is (`signed int n = 5;`);
///     any other initializer is the body of the member function it made
///     (FieldDecl::init_thunk), and the default calls it
///     (`signed int d = __kairo_init_d();`). The class names only a member
///     of the record, so it is still a pure function of the decl, and the
///     body goes out of line like every user-written body (invariant 12: no
///     user-written function body is ever emitted in-class).
///
///   \par Static fields
///     Declared in the class with no initializer (C++ allows one in-class
///     only on a const static), then DEFINED right after the outermost
///     record, in its namespace wrapper, as an inline variable:
///     `inline [constinit] T R::s = <init>;` (_static_defs). Inline, because
///     every TU that holds the class must also hold the definition of a
///     static it can odr-use, and the linker keeps one. `constinit` exactly
///     when FieldInitLowering folded the initializer to a literal: that is a
///     constant expression for every instantiation, so clang can never
///     reject it, and it turns cross-TU initialization order from a runtime
///     surprise into a guarantee. A thunk's call is dynamic initialization,
///     never `constinit`, since deciding constness per instance needs the
///     monomorphizer (Compiler/Spec/Codegen.md#remaining-work). The
///     interface PCH's stream leaves a dynamically initialized one out, and a
///     TU under the PCH writes it at the end of tier 1 (_dynamic_static,
///     pch_static_owners). No initializer
///         at all is `{}`: Kairo
///     has no uninitialized variable. Not inside a nested record's braces:
///     `T Outer::Inner::s = ...;` is a namespace-scope declaration.
///
///   \par What is NOT emitted (each an ICE naming its owner)
///     Named unions (later; an anonymous one is written inline as the field
///     that declares it), interfaces (no entity; witnesses MISSING), a
///     field initializer FieldInitLowering did not lower (it leaves only an
///     eval array field's, which FeatureGateCheck rejects), packs in expansion position, structural containers (the
///     container migration). Parameter defaults are not declared:
///     CallLowering's thunks supply them at every call.
///
///   Import law: CodegenContext only.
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
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::AttrFacts::AttrFacts
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts
import AST::EnumNiche::enum_has_niche_trait
import AST::Kind::DeclKind::DeclKind
import AST::LangItems::{
    ABORT_EXIT_CODE,
    FMT_DEBUG,
    FMT_SHIFT_FLAGS,
    LangMembers,
    LowerTargets,
    fmt_put_name,
    format_kind_of,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_info,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::{
    default_visibility_of,
    is_operator_fn,
}
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
    LINE_KEYED,
}
import Codegen::CodegenICE::codegen_ice
import Codegen::Emit::EmitIR::{
    EmitIR,
    tu_start_range,
}
import Codegen::Interface::Derived
import Codegen::Interface::Enums
import Codegen::Interface::Fields
import Codegen::Interface::Functions
import Codegen::Interface::Helpers
import Codegen::Interface::Interop
import Codegen::Interface::Records
import Codegen::Interface::Witness::EmitWitness
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    ExtScope,
    PlanEntry,
    PlanMode,
    PlanNeed,
    PlanTier,
}
import Codegen::Spell::Spell::{
    Speller,
    vis_none,
    vis_priv,
    vis_prot,
    vis_pub,
}
import Location::SourceRange::SourceRange
import Support::Ascii::copy_strings
import Support::FlagSet::{
    FlagBit,
    FlagSet,
}
import Support::NullAddr::is_null_addr

/// A helper block a C++ TU holds at most once (run() writes each): a
/// definition, so a second copy is a redefinition, and an include's token
/// stream has no `#ifndef` to guard it with. One set, not a bool apiece:
/// the host TU's copy (Backend/IncludeEmitter.k) is handed to each emitter
/// and taken back whole, so a block added here cannot be missed by the
/// copy or by the reset at TU end.
pub enum HelperBlock derives u64 {
    Helpers      = 1 << 0,  ///< The lowering helpers (__kairo_tmp, ...).
    CtorSlots    = 1 << 1,  ///< _ctor_slot_helpers.
    FnValue      = 1 << 2,  ///< _fn_value_helper (`::__kairo_fn`).
    FmtDyn       = 1 << 3,  ///< _fmt_dyn_helper.
    EvalHelpers  = 1 << 4,  ///< `eval for` / eval generators.
    NicheHelpers = 1 << 5,  ///< _niche_helpers.
    PackUnion    = 1 << 6,  ///< _pack_union.
    PanicHelpers = 1 << 7,  ///< _panic_helpers.
    SiteType     = 1 << 8,  ///< _site_type.
    PanicApi     = 1 << 9,  ///< _panic_api.
    RawSlot      = 1 << 10, ///< _raw_slot_helpers.
    Nopanic      = 1 << 11, ///< _nopanic_helpers.
    CxxAlloc     = 1 << 12, ///< _cxx_alloc_helpers.
    UnionLocal   = 1 << 13, ///< _union_local_helpers.
    InstanceMove = 1 << 14, ///< LowerTargets::instance_move.
    IndexCheck   = 1 << 15, ///< _index_check_helpers.
    MayAlias     = 1 << 16, ///< LowerTargets::may_alias.
    GenEach      = 1 << 17, ///< `::__kairo_each` / `::__kairo_at` (a generator's push form).
    DmTrait      = 1 << 18, ///< _dm_trait_helper (`::__kairo_dm`).
    ValueParam   = 1 << 19, ///< _value_param_helpers (`::__kairo_param`).
    Derives      = 1 << 20, ///< LowerTargets::derives_concept.
    NonNull      = 1 << 21, ///< LowerTargets::nonnull_ptr.
    SiteLink     = 1 << 22, ///< _site_link_hooks.
    Lanes        = 1 << 23, ///< _lane_helpers.
    EvalFloat    = 1 << 24, ///< _float_routines.
    ArrayRecord  = 1 << 25, ///< _array_record_helpers.
    RuntimeArray = 1 << 26, ///< _rta_helpers.
    Unit         = 1 << 27, ///< _unit_block (LowerTargets::unit_type).
    Zst          = 1 << 28, ///< _zst_helpers.
    Placement    = 1 << 29, ///< _placement_block (LowerTargets::placement_tag).
    CxxHeap      = 1 << 30, ///< _cxx_heap_helpers.
    Later        = 1 << 31, ///< _later_block (LowerTargets::later).
    ReadOnly     = 1 << 32, ///< LowerTargets::read_only.
    Atomic       = 1 << 33, ///< _atomic_block (LowerTargets::atomic_type).
    CPass        = 1 << 34, ///< _c_pass_helpers (LowerTargets::c_bytes).
}

/// HelperBlock's variants are its FlagSet's bits (Support/FlagSet.k).
extend HelperBlock impl FlagBit<u64> {
    inline fn bit(const self) -> u64 {
        return self as u64
    }
}

pub class InterfaceEmitter {
    prot var _cg:    *CodegenContext
    prot var _plan:  *EmitPlan
    prot var _spell: *Speller
    /// Header mode: the module's own ffi includes, as directive lines, from
    /// EmitCXXHeader (which may see the HeaderSet; this file may not).
    priv var _ffi_lines: [string]

    /// The host C++ TU already holds the lowering helpers / the const-field
    /// constructor helpers: an earlier `#include "*.k"` in it wrote them
    /// (Backend/IncludeEmitter.k). They are definitions, and a token stream
    /// has no `#ifndef` to guard them with, so they are left out. run() marks
    /// each once it writes it, for the next include to read.
    pub var written: FlagSet<HelperBlock, u64>
    /// The host C++ TU compiles with exceptions (a kcc include: its
    /// LangOptions), so it gets the throwing half of the C++ view
    /// (_panic_api). A header decides with `#if __cpp_exceptions`; an
    /// object's own TU never throws and never gets it.
    pub var cxx_exceptions: bool = false
    /// The `__kairo_tid` and `__kairo_ct` specializations and the address
    /// names (_fmt_name_decl) already written into this C++ TU, by their
    /// keys (_first_in_tu): a token stream carries no guard, so a kcc
    /// include chain and the interface PCH carry this from one stream to the
    /// next (IncludedDecls).
    pub var tid_seen: [u64]
    /// The long compile-time strings (EmitPlan::big_strs, Compiler/Spec/Eval.md
    /// §11) already defined in this C++ TU, for the same reason.
    pub var estr_seen: [u64]
    /// The body emitter the caller runs after this one (EmitPlan::early,
    /// Compiler/Spec/Eval.md#value-nodes): tier 1 hands it each early item to define in place, and
    /// it skips them later. Null (`--print-cxx`'s preamble dump): a local
    /// one defines them.
    pub var ir: *EmitIR? = null

    /// Header mode: this header sits in an include cycle (EmitPlan::
    /// header_cycle), so run() writes its declarations only (EmitCXXHeader
    /// writes the rest): it includes the headers the declarations need, and
    /// leaves tier 3 to emit_extern_instantiations, which needs every
    /// template defined. A header of its own cycle is included as its
    /// declaration part (EmitPlan::decl_unit_path), or with `cycle_tail`
    /// as itself, guarded by its EmitPlan::cycle_macro, the deferred-tail
    /// shape kals' bridge modes write.
    pub var split_cycle: bool = false
    pub var cycle_tail:  bool = false
    /// split_cycle: this header defines the records of its cycle its own
    /// definitions need (_note_cycle_defs) and guards every record of the
    /// cycle it writes. Off in layout mode, whose prelude would take a
    /// guard opened ahead of the first Kairo line and the whole record
    /// with it (TextSink::finish_layout).
    pub var cycle_defs: bool = false
    /// A plain header (no #line directives): EmitPlan::macro_guard_mark
    /// follows its includes, where EmitCXXHeader::guard_macros shields the
    /// rest from the includer's macros.
    pub var macro_guard: bool = false
    /// The instances a kcc include's plan named but does not instantiate
    /// (IncludeEmitter prunes tier 3): their type-id specializations are
    /// still the host's to see.
    pub var pruned_insts: [*InstanceEntry]
    /// This is the interface PCH's stream (IncludeEmitter in program
    /// mode): the static definitions clang would emit into every TU that
    /// loads the PCH are left out (_dynamic_static).
    pub var pch_stream: bool = false
    /// A TU under the interface PCH: the records whose definitions its plan
    /// named and the PCH holds (keep_pch_statics), in plan order. The TU
    /// writes their dynamic static definitions itself, at the end of tier 1.
    pub var pch_static_owners: [*Decl]
    /// The value-parameter templates tier 1 has forward-declared
    /// (_vp_fwd_decls), each once.
    prot var _vp_declared: [*Decl]
    /// The `__kairo_fmt_conv` rows this TU has written (_scope_traits), by
    /// `T, R, K` as spelled: one record reached through two scopes, or two
    /// spellings of one type, must not be specialized twice.
    prot var _fmt_conv_seen: [string]
    /// split_cycle: the records of the other headers of this header's
    /// cycle that it defines itself (_note_cycle_defs), by address, and
    /// the TUs they come from.
    priv var _cycle_defs: llvm::DenseSet<u64>
    priv var _cycle_tus:  llvm::DenseSet<u64>
    /// The block a run of variable declarations shares (_run_wrapped): its
    /// namespace, whether it nests the unnamed one, the braces it opened.
    priv var _run_ns:     [string]
    priv var _run_anon:   bool     = false
    priv var _run_braces: u32      = 0
    priv var _run_open:   bool     = false

    pub fn InterfaceEmitter(self, cg: *CodegenContext, plan: *EmitPlan) {
        self._cg    = cg
        self._plan  = plan
        self._spell = plan->spell()
    }

    /// A TU under the interface PCH: `d` is the record of a definition
    /// entry the PCH holds. Kept in pch_static_owners when it or a nested
    /// record has a static the PCH left out.
    pub fn keep_pch_statics(self, d: *Decl?) {
        if self._has_dynamic_statics(d) {
            self.pch_static_owners.push(unwrap!(d))
        }
    }

    fn set_ffi_lines(self, lines: [string]) {
        self._ffi_lines = lines
    }

    /// `struct __kairo_unit {};` once per unit: `void` as a value (a local, a
    /// parameter, `()`), since C++'s `void` is no object type, and the Panic
    /// preamble's `void` Ok. It is zero-sized (__kairo_zst_mark), so a
    /// `void?`'s `Null<__kairo_unit>` takes the zero-sized form. Guarded in
    /// a header: one C++ TU may include several Kairo headers.
    prot fn _unit_block(self) {
        if self.written.has(HelperBlock::Unit) {
            return
        }

        var header = self._plan->mode() == PlanMode::Header
        if header {
            self._cg->out()->directive(
                self._tu_at(),
                "#ifndef " + LowerTargets::unit_guard(),
            )

            self._cg->out()->directive(
                self._tu_at(),
                "#define " + LowerTargets::unit_guard(),
            )
        }

        self._cg->out()->spell(
            self._tu_at(),
            "struct " + LowerTargets::unit_type() + " { using " + LowerTargets::zst_tag() + " = " + LowerTargets::unit_type() + "; };",
        )

        if header {
            self._cg->out()->directive(self._tu_at(), "#endif")
        }

        self.written.set(HelperBlock::Unit)
    }

    /// The placement tag and its `operator new` / `delete` once per unit:
    /// the zero-sized members and the runtime arrays both construct in
    /// place through it, and a second definition in one unit is an error.
    /// With them, LowerTargets::cx_construct_at: a constexpr `op =` rebuilds
    /// through it, as C++ before 2c takes a placement `new` in a constant
    /// expression only inside a function of namespace std.
    /// Guarded in a header, as _unit_block.
    prot fn _placement_block(self) {
        if self.written.has(HelperBlock::Placement) {
            return
        }

        var header = self._plan->mode() == PlanMode::Header
        if header {
            self._cg->out()->directive(
                self._tu_at(),
                "#ifndef " + LowerTargets::placement_guard(),
            )

            self._cg->out()->directive(
                self._tu_at(),
                "#define " + LowerTargets::placement_guard(),
            )
        }

        var pn = LowerTargets::placement_tag()
        var sz = LowerTargets::cxx_size_t()
        self._cg->out()->spell(
            self._tu_at(),
            "struct " + pn + " { explicit " + pn + "() = default; };",
        )

        self._cg->out()->spell(
            self._tu_at(),
            "inline void* operator new(" + sz + ", void* p, ::" + pn + ") noexcept { return p; }",
        )

        self._cg->out()->spell(
            self._tu_at(),
            "inline void operator delete(void*, void*, ::" + pn + ") noexcept {}",
        )

        // `::new` needs <new>, which a TU that writes a rebuilding `op =`
        // includes (_needs_new); the template is instantiated nowhere else.
        self._cg->out()->spell(
            self._tu_at(),
            "namespace std { template <class T, class... A> constexpr T* " + LowerTargets::cx_construct_at() + "(T* p, A&&... a) { return ::new (static_cast<void*>(p)) T(static_cast<A&&>(a)...); } }",
        )

        if header {
            self._cg->out()->directive(self._tu_at(), "#endif")
        }

        self.written.set(HelperBlock::Placement)
    }

    /// The array record (LowerTargets::array_record) and what converts to
    /// and from it. Its element is spelled as any template argument, so a
    /// nested array nests records; `_raw` undoes that, `_w` does it to a raw
    /// array type (a const element hoisted onto the record, as Speller::
    /// type_specifier spells it). Converting from the raw array (implicit,
    /// element by element) builds a record wherever one is wanted from a
    /// list literal or an array lvalue, and N elements build one where a
    /// raw array of records is initialized from braces; converting to it (by reference)
    /// binds a `const T (&)[N]` parameter and decays to `T*`. The defaulted
    /// default, copy and move keep it trivially copyable when T is, and
    /// standard layout always: the same object representation as `T[N]`,
    /// which the layout-identical reinterprets of _ptr and the conversion
    /// rely on.
    priv static fn _array_record_helpers() -> string {
        var w   = LowerTargets::array_record()
        var z   = "decltype(sizeof(0))"
        var ix  = LowerTargets::array_record() + "_ix"
        var raw = LowerTargets::array_record_raw()
        var wt  = LowerTargets::array_record() + "_w"
        var yes = LowerTargets::array_record() + "_if"
        var seq = "__make_integer_seq<" + ix + ", " + z + ", N>{}"
        var re  = "typename " + raw + "<E>::t"
        var out = "template <class T, T... I> struct " + ix + " {};"
        // enable-if, not `requires`: a header is plain C++17 too
        out += " template <bool B> struct " + yes + " {}; template <> struct " + yes + "<true> { using t = int; };"
        out += " template <class E, " + z + " N> struct " + w + ";"
        out += " template <class T> struct " + raw + " { using t = T; };"
        out += " template <class E, " + z + " N> struct " + raw + "<" + w + "<E, N>> { using t = " + re + "[N]; };"
        out += " template <class T> struct " + wt + " { using t = T; };"
        out += " template <class E, " + z + " N> struct " + wt + "<E[N]> { using t = " + w + "<typename " + wt + "<E>::t, N>; };"
        out += " template <class E, " + z + " N> struct " + wt + "<const E[N]> { using t = const " + w + "<typename " + wt + "<E>::t, N>; };"
        out += " template <class E, " + z + " N> struct " + w + " { using __kairo_raw = " + re + "[N]; E v[N]; " + w + "() = default;"
        out += " template <bool B = __is_constructible(E, const " + re + "&), typename " + yes + "<B>::t = 0> constexpr " + w + "(const __kairo_raw& a) : " + w + "(a, " + seq + ") {}"
        out += " template <class... A, typename " + yes + "<sizeof...(A) == N && (... && __is_constructible(E, A&&)) && (N != 1 || (... && !__is_same(__remove_cvref(A), " + w + ")))>::t = 0> constexpr " + w + "(A&&... a) : v{static_cast<A&&>(a)...} {}"
        out += " constexpr " + w + "(__kairo_raw&& a) : " + w + "(static_cast<__kairo_raw&&>(a), " + seq + ", 0) {}"
        out += " template <" + z + "... I> constexpr " + w + "(const __kairo_raw& a, " + ix + "<" + z + ", I...>) : v{a[I]...} {}"
        out += " template <" + z + "... I> constexpr " + w + "(__kairo_raw&& a, " + ix + "<" + z + ", I...>, int) : v{static_cast<" + re + "&&>(a[I])...} {}"
        out += " constexpr operator __kairo_raw&() & noexcept { if constexpr (__is_same(E[N], __kairo_raw)) return v; else return reinterpret_cast<__kairo_raw&>(v); }"
        out += " constexpr operator const __kairo_raw&() const& noexcept { if constexpr (__is_same(E[N], __kairo_raw)) return v; else return reinterpret_cast<const __kairo_raw&>(v); }"
        out += " constexpr E& operator[](" + z + " i) noexcept { return v[i]; }"
        out += " constexpr const E& operator[](" + z + " i) const noexcept { return v[i]; }"
        out += " constexpr E* begin() noexcept { return v; } constexpr E* end() noexcept { return v + N; }"
        out += " constexpr const E* begin() const noexcept { return v; } constexpr const E* end() const noexcept { return v + N; } };"
        out += " template <class A> constexpr typename " + wt + "<A>::t* " + LowerTargets::array_record_ptr() + "(A* p) noexcept {"
        out += " if constexpr (__is_array(A)) return reinterpret_cast<typename " + wt + "<A>::t*>(p); else return p; }"
        out += " template <class A> struct " + LowerTargets::array_cell() + " { A v; };"
        return out
    }

    /// `__kairo_fmt_put`, LowerTargets::fmt_dyn: the put a generic body's
    /// f-string hole gets at each instance, chosen from the value's C++
    /// type in LiteralTyping's order: a builtin's own row (spelled from
    /// builtin_info, so the rows are the types EmitIR writes), a builtin
    /// number spelled as a class calling that class's put
    /// (LowerTargets::fmt_self_mark), a string, a
    /// pointer's address, a `T?`'s value or `null`, a fixed array's elements,
    /// a record's or enum's `repr()`, its `op as` string (each its own
    /// member or an extension's), a container's elements
    /// (LowerTargets::fmt_elements), a plain enum's variant name (_enum_names),
    /// or `E(number)` when no variant has the value, a struct's fields
    /// (_fmt_fields, each field in its `?` form), a tuple's elements
    /// (_fmt_tuple, a string or char quoted), its address, led by the
    /// variant's name for an ADT, and a static_assert for anything
    /// else, which is that instance's error. A conversion that answers only
    /// on a mutable value is that error too on a const one: the concrete
    /// hole is SC063E there, never the address form. An address print
    /// names the instance's type through LowerTargets::fmt_addr. Rows in `kinds` name their C++
    /// type, so only types every target has go there. The rest (`wide`:
    /// byte, the wide ints, f16, bf16, f80, f128) never spell their type,
    /// since clang rejects `_Float16` & co on a target without it even in a
    /// discarded `if constexpr`: each row asks B for its put and matches U
    /// against that put's parameter (LowerTargets::fmt_dyn_arg), so a row is
    /// live exactly where FmtBuf declares the put, the same fact a concrete
    /// hole binds (LiteralTyping). Its two-argument overload holds a value
    /// at its hole's turn (FStringLowering::_deferred_hold).
    priv fn _fmt_dyn_helper(self) -> string {
        var kinds = llvm::SmallVector<BuiltinKind, 16>()
        kinds.push_back(BuiltinKind::Bool)
        kinds.push_back(BuiltinKind::Char)
        kinds.push_back(BuiltinKind::I8)
        kinds.push_back(BuiltinKind::I16)
        kinds.push_back(BuiltinKind::I32)
        kinds.push_back(BuiltinKind::I64)
        kinds.push_back(BuiltinKind::U8)
        kinds.push_back(BuiltinKind::U16)
        kinds.push_back(BuiltinKind::U32)
        kinds.push_back(BuiltinKind::U64)
        kinds.push_back(BuiltinKind::USize)
        kinds.push_back(BuiltinKind::ISize)
        kinds.push_back(BuiltinKind::F32)
        kinds.push_back(BuiltinKind::F64)

        var wide = llvm::SmallVector<BuiltinKind, 16>()
        wide.push_back(BuiltinKind::Byte)
        wide.push_back(BuiltinKind::I128)
        wide.push_back(BuiltinKind::U128)
        wide.push_back(BuiltinKind::I256)
        wide.push_back(BuiltinKind::U256)
        wide.push_back(BuiltinKind::I512)
        wide.push_back(BuiltinKind::U512)
        wide.push_back(BuiltinKind::F16)
        wide.push_back(BuiltinKind::BF16)
        wide.push_back(BuiltinKind::F80)
        wide.push_back(BuiltinKind::F128)

        var sz  = builtin_info(BuiltinKind::USize)->cxx.copy()
        var byt = builtin_info(BuiltinKind::U8)->cxx.copy()
        var arg = LowerTargets::fmt_dyn_arg()
        // The function of the builtin interface Repr, by its declared name.
        var rn = OperatorFacts::repr_name(self._cg->tu)
        // A record's repr / op as from an extension, keyed by its result
        // (LowerTargets::fmt_conv_trait), ranked as a concrete hole ranks
        // them (OperatorFacts::fmt_conv): repr from either place, then op as.
        var fc      = "::" + LowerTargets::fmt_conv_trait()
        var get     = LowerTargets::fmt_conv_get()
        var tag     = LowerTargets::fmt_name_tag()
        var own_tag = LowerTargets::fmt_name_tag(true)
        var nst     = LowerTargets::fmt_name_str()
        var nam     = LowerTargets::fmt_name()
        var adr     = "::" + LowerTargets::fmt_addr() + "<U>"
        var out     = "template <class C, class R, class P, class Q> P " + arg + "(R (C::*)(P, Q));"
        out += " template <class T, class R, int K> struct " + LowerTargets::fmt_conv_trait() + ";"
        // the instance's name for an address print (_fmt_name_decls): an
        // unqualified call, so ADL at the instance finds the declarations
        // written after this; none or two leave the body's name
        var ask = nam.copy() + "(static_cast<" + tag + "<U>*>(nullptr), nullptr)"
        out += " template <class T> struct " + tag + " {};"
        out += " template <class T> struct " + own_tag + " {};"
        out += " template <" + byt + "... C> struct " + nst + " { static constexpr " + byt + " s[sizeof...(C) + 1] = {C..., 0}; };"
        // an enum's text as its fmt_enum hands it over
        var enm = LowerTargets::fmt_enum_name()
        out += " struct " + enm + " { const " + byt + "* t; " + sz + " k, o, n;"
        out += " void set(const char* p, " + sz + " a, " + sz + " b, " + sz + " c) { t = reinterpret_cast<const " + byt + "*>(p); k = a; o = b; n = c; }"
        out += " template <class B> static void text(B& b, const " + byt + "* p, " + sz + " n) { " + sz + " c = 0; for (" + sz + " i = 0; i < n; ++i) c += (p[i] & 0xC0) != 0x80; b.text(p, n, c); }"
        out += " template <class B> void put(B& b) const { text(b, t, k); text(b, t + o, n); } };"
        out += " template <class U, class B> inline void " + LowerTargets::fmt_addr() + "(B& b, " + sz + " a, const " + byt + "* n, " + sz + " nl, unsigned long long s, const " + enm + "* r = nullptr) {"
        // a final name (LowerTargets::fmt_dyn): counted here, never replaced
        out += " if (nl == 0) { while (n[nl]) ++nl; }"
        out += " else if constexpr (requires { " + ask + "; }) { using N = decltype(" + ask + "); n = N::s; nl = sizeof(N::s) - 1; }"
        out += " if (!r) return b.put_ptr(a, n, nl, s);"
        // padded, the address counts in the width: the name goes with it
        out += " auto w = [&](B& o) { " + enm + "::text(o, n, nl); o.text(reinterpret_cast<const " + byt + "*>(\"::\"), 2, 2); r->put(o); };"
        out += " if (s == 0) { w(b); b.put_ptr(a, n, 0, 0); } else { B t; w(t); b.put_ptr(a, t.data, t.len, s); } }"
        // a conversion only a mutable value has, asked on a const one
        var mut = " else if constexpr (requires (U& w) { "
        // the same for an `op as`, whose rows a hole with `?` leaves out (`A`)
        var mut_as = " else if constexpr (A && requires (U& w) { "
        var bad = "; }) static_assert(sizeof(U) == 0, \"an f-string hole in a generic body calls a repr() or op as that is not const on a const value of this instance's type\");"
        // a container (LowerTargets::fmt_elements): the call's type is written,
        // so asking for it builds no text
        var has_el = "requires { v.template " + LowerTargets::fmt_elements() + "<S>(); }"
        // A record's own `op as` string. A cast takes every way to a string,
        // and a `[u8]` has one that is no text of its elements, string's
        // constructor from bytes: a container is asked for the operator.
        var rec    = "(__is_class(U) || __is_union(U))"
        var box_as = " else if constexpr (A && " + has_el + " && requires { v.operator S(); }) "
        var rec_as = " else if constexpr (A && " + rec + " && !" + has_el + " && requires { static_cast<S>(v); }) "
        // `v.repr()`, a member C++ finds by itself, as a condition and a call
        var own = "requires { v." + rn + "(); }"
        // A struct's fields (InterfaceEmitter::_fmt_fields) put through
        // this: declared first, so the member template that calls it
        // through `fp` needs no declaration of its own.
        var fp = LowerTargets::fmt_field_put()
        // a fixed array held as a record (LowerTargets::array_record), told by
        // its `__kairo_raw`, which reads the same where the record is not
        // defined
        var arr_rec = "requires { typename U::__kairo_raw; }"
        // each field in its `?` form, a string or char quoted and escaped:
        // unquoted, a field's text could pass for the struct's own syntax
        var dbg = f"{(FMT_DEBUG as u64) << FMT_SHIFT_FLAGS}ULL"
        var put = "class B, class T> inline void " + LowerTargets::fmt_dyn() + "(B& b, T&& v, const " + byt + "* n, " + sz + " nl, unsigned long long s"
        out += " template <bool A = true, " + put + ");"
        out += " template <class Z, " + sz + " N> struct " + LowerTargets::zst_array_class() + ";"
        out += " struct " + fp + " { template <class B> static void text(B& b, const char* t, " + sz + " n, " + sz + " cp) { b.text(reinterpret_cast<const " + byt + "*>(t), n, cp); }"
        out += " template <class B, class T> static void value(B& b, const T& v, const char* t, " + sz + " n) { ::" + LowerTargets::fmt_dyn() + "(b, v, reinterpret_cast<const " + byt + "*>(t), n, " + dbg + "); }"
        // A tuple's elements, as a container's: a string or char is quoted,
        // in a `T?` and a fixed array too, and the text of a `repr()` or an
        // `op as` is not. `leaf` is the type that text is of, as a key of its
        // name (LowerTargets::fmt_name_tag); `value` shows where it has none.
        // Either is final: a list's name for that C++ type can be another's.
        // `len` and `elem` read an array of zero-sized elements
        out += " template <class Z, " + sz + " N> static constexpr " + sz + " len(const ::" + LowerTargets::zst_array_class() + "<Z, N>&) { return N; }"
        out += " template <class Z, " + sz + " N> static Z* elem(const ::" + LowerTargets::zst_array_class() + "<Z, N>&);"
        out += " template <class T> static constexpr auto leaf() { using U = __remove_cvref(__remove_all_extents(__remove_cvref(T)));"
        out += " if constexpr (requires (const U& u) { " + LowerTargets::nullable_calls(
            "u",
            ".",
        ) + " }) return leaf<decltype(static_cast<const U*>(nullptr)->" + LowerTargets::nullable_value() + "())>();"
        out += " else if constexpr (" + arr_rec + ") return leaf<typename U::__kairo_raw>();"
        out += " else if constexpr (requires (const U& u) { elem(u); }) return leaf<decltype(*elem(*static_cast<const U*>(nullptr)))>();"
        out += " else return static_cast<" + own_tag + "<U>*>(nullptr); }"
        out += " template <class B, class T> static void item(B& b, const T& v) { using L = decltype(leaf<T>());"
        out += " constexpr unsigned long long s = __is_same(L, " + own_tag + "<__remove_cvref(decltype(b.finish()))>*) || __is_same(L, " + own_tag + "<" + builtin_info(
            BuiltinKind::Char,
        )->cxx + ">*) ? " + dbg + " : 0;"
        out += " if constexpr (requires { " + nam + "(L(nullptr), nullptr); }) { using N = decltype(" + nam + "(L(nullptr), nullptr)); ::" + LowerTargets::fmt_dyn() + "(b, v, N::s, 0, s); }"
        out += " else ::" + LowerTargets::fmt_dyn() + "(b, v, reinterpret_cast<const " + byt + "*>(\"value\"), 0, s); }"
        out += " template <class B, class... T> static void tuple(B& b, const T&... v) { bool next = false; text(b, \"(\", 1, 1);"
        out += " ((next ? text(b, \", \", 2, 2) : void(), next = true, item(b, v)), ...); text(b, \")\", 1, 1); } };"
        out += " template <bool A, " + put + ") { using U = __remove_cvref(T); using S = __remove_cvref(decltype(b.finish()));"
        out += " if constexpr (__is_same(U, char)) b.put_u8(static_cast<" + byt + ">(v), s);"
        for var i: usize = 0; i < kinds.size(); ++i {
            var k = kinds[i]
            out += " else if constexpr (__is_same(U, " + builtin_info(
                k,
            )->cxx + ")) b." + fmt_put_name(format_kind_of(k)) + "(v, s);"
        }

        // a nested requirement whose `&B::put_*` is ill-formed is false,
        // never a hard error: B is dependent
        for var i: usize = 0; i < wide.size(); ++i {
            var put = fmt_put_name(format_kind_of(wide[i]))
            out += " else if constexpr (requires { requires __is_same(U, __remove_cvref(decltype(" + arg + "(&B::" + put + ")))); }) b." + put + "(v, s);"
        }

        // f256, f512, f8e4m3, f8e5m2: the class's own put, as a concrete
        // hole calls it (self_formatting_class), keyed on the mark only those
        // classes carry, never on a record that happens to declare the put
        var self_mark = " else if constexpr (requires { requires __is_same(U, typename U::" + LowerTargets::fmt_self_mark() + "); })"
        out += self_mark
        out += " v." + LangMembers::fmt_put_self() + "(" + LowerTargets::address_of(
            "b",
        ) + ", s);"
        // a lane vector or mask: `[l0, l1, ...]`, each lane put as its own
        // hole; a mask is known by its tag (LowerTargets::lane_mask_tag)
        var lb = "{ const " + byt + "* p = reinterpret_cast<const " + byt + "*>(\"[, ]\"); b.text(p, 1, 1); for (int i = 0; i < "
        var le = "; ++i) { if (i) b.text(p + 1, 2, 2); "
        out += " else if constexpr (requires { __builtin_vectorelements(v); }) " + lb + "(int)__builtin_vectorelements(v)" + le + LowerTargets::fmt_dyn() + "(b, (__typeof__(v[0]))v[i], n, nl, s); } b.text(p + 3, 1, 1); }"
        out += " else if constexpr (requires { typename U::" + LowerTargets::lane_mask_tag() + "; }) " + lb + "(int)__builtin_vectorelements(v.v)" + le + LowerTargets::fmt_dyn() + "(b, v.v[i] != 0, n, nl, s); } b.text(p + 3, 1, 1); }"
        out += " else if constexpr (__is_same(U, S)) b.put_str(v, s);"
        out += " else if constexpr (__is_pointer(U)) " + adr + "(b, reinterpret_cast<" + sz + ">(v), n, nl, s);"
        // a `T?` (the Null record: is_null() and __value()) as its value or
        // `null`, a fixed array as its elements in brackets
        var lit = "reinterpret_cast<const " + byt + "*>("
        out += " else if constexpr (requires { " + LowerTargets::nullable_calls(
            "v",
            ".",
        ) + " }) { if (v." + LowerTargets::nullable_is_null() + "()) b.text(" + lit + "\"null\"), 4, 4); else ::" + LowerTargets::fmt_dyn() + "(b, v." + LowerTargets::nullable_value() + "(), n, nl, s); }"
        var each = " { b.text(" + lit + "\"[\"), 1, 1); for (" + sz + " i = 0; i < "
        var every = "; ++i) { if (i != 0) b.text(" + lit + "\", \"), 2, 2); ::" + LowerTargets::fmt_dyn() + "(b, v[i], n, nl, s); } b.text(" + lit + "\"]\"), 1, 1); }"
        out += " else if constexpr (__is_array(U))" + each + "__array_extent(U, 0)" + every
        out += " else if constexpr (" + arr_rec + ")" + each + "__array_extent(decltype(v.v), 0)" + every
        out += " else if constexpr (requires { " + fp + "::len(v); })" + each + fp + "::len(v)" + every
        if rn != "" {
            out += " else if constexpr (" + own + ") b.put_str(v." + rn + "(), s);"
            out += mut.copy() + "w." + rn + "()" + bad
        }

        out += " else if constexpr (requires { " + fc + "<U, S, 0>::" + get + "(v); }) b.put_str(" + fc + "<U, S, 0>::" + get + "(v), s);"
        out += mut.copy() + fc + "<U, S, 0>::" + get + "(w)" + bad
        out += box_as.copy() + "b.put_str(v.operator S(), s);"
        out += rec_as.copy() + "b.put_str(static_cast<S>(v), s);"
        out += " else if constexpr (A && " + rec + " && !" + has_el + " && requires (U& w) { static_cast<S>(w)" + bad
        out += " else if constexpr (A && " + has_el + " && requires (U& w) { w.operator S()" + bad
        out += " else if constexpr (A && requires { " + fc + "<U, S, 1>::" + get + "(v); }) b.put_str(" + fc + "<U, S, 1>::" + get + "(v), s);"
        out += mut_as + fc + "<U, S, 1>::" + get + "(w)" + bad
        // a container with no conversion: its elements, never quoted
        out += " else if constexpr (" + has_el + ") b.put_str(v.template " + LowerTargets::fmt_elements() + "<S>(), s & ~" + dbg + ");"
        // a plain enum with no conversion: its variant's name, and for a
        // value no variant has `E(number)`, which no variant's name reads
        // as; padded as one text. An enum with no names (an imported one)
        // has the number alone.
        var fe = LowerTargets::fmt_enum()
        var num = " { if constexpr (static_cast<__underlying_type(U)>(-1) < static_cast<__underlying_type(U)>(0)) b.put_i64(static_cast<long long>(v), s); else b.put_u64(static_cast<unsigned long long>(v), s); }"
        var chr = "(reinterpret_cast<const " + byt + "*>("
        out += " else if constexpr (requires (" + enm + "& r) { " + fe + "(v, r); }) { " + enm + " r; unsigned long long p = s & ~" + dbg + ";"
        out += " auto w = [&](B& b) { if (" + fe + "(v, r)) return r.put(b); if constexpr (__is_enum(U)) { unsigned long long s = 0; " + enm + "::text(b, r.t, r.k - 2); b.text" + chr + "\"(\"), 1, 1);" + num + " b.text" + chr + "\")\"), 1, 1); } };"
        out += " if (p == 0) w(b); else { B t; w(t); b.put_str(t.view(), p); } }"
        out += " else if constexpr (__is_enum(U))" + num
        // a struct with no conversion: its fields, padded as one text; a
        // tuple: its elements, the same way
        var ffs: [string] = [
            "v." + LowerTargets::fmt_fields() + "(",
            LowerTargets::fmt_fields() + "(v, ",
        ]

        for var i: usize = 0; i < ffs.size(); ++i {
            var *ff = &ffs[i]
            out += " else if constexpr (requires { " + *ff + "b, " + fp + "{}); }) { unsigned long long p = s & ~" + dbg + "; if (p == 0) " + *ff + "b, " + fp + "{}); else { B t; " + *ff + "t, " + fp + "{}); b.put_str(t.finish(), p); } }"
        }

        var obj = "reinterpret_cast<" + sz + ">(" + LowerTargets::address_of(
            "v",
        ) + ")"
        out += " else if constexpr (requires (" + enm + "& r) { v." + fe + "(r); }) { " + enm + " r; " + adr + "(b, " + obj + ", n, nl, s & ~" + dbg + ", v." + fe + "(r) ? " + LowerTargets::address_of(
            "r",
        ) + " : nullptr); }"
        out += " else if constexpr (" + rec + ") " + adr + "(b, " + obj + ", n, nl, s);"
        out += " else static_assert(sizeof(U) == 0, \"an f-string hole in a generic body has no formatter for this instance's type\"); }"
        out += " template <" + put + ", int) { ::" + LowerTargets::fmt_dyn() + "<false>(b, static_cast<T&&>(v), n, nl, s); }"

        // The hold (FStringLowering::_deferred_hold), always on an lvalue,
        // rows in the put's order so it reads what the put would: a
        // non-record or a self-formatting number class copied, a string borrowed (the reference, never a
        // copy), a record's or enum's `repr()` or an `op as` string run here, in order, any
        // other record returned as `T&&` so an address print still shows
        // that object. The tag only carries the string type, which the
        // preamble cannot name and the put reads off its buffer.
        out += " template <bool A = true, class T, class S> inline decltype(auto) " + LowerTargets::fmt_dyn() + "(T&& v, S*) { using U = __remove_cvref(T);"
        out += " if constexpr (!__is_class(U) && !__is_union(U) && !__is_array(U) && !(__is_enum(U) && (requires { " + fc + "<U, S, 0>::" + get + "(v); } || (A && requires { " + fc + "<U, S, 1>::" + get + "(v); })))) return U(v);"
        out += self_mark
        out += " return U(v);"
        out += " else if constexpr (requires { typename U::" + LowerTargets::lane_mask_tag() + "; }) return U(v);"
        out += " else if constexpr (__is_same(U, S)) return static_cast<T&&>(v);"
        if rn != "" {
            out += " else if constexpr (" + own + ") return v." + rn + "();"
        }

        out += " else if constexpr (requires { " + fc + "<U, S, 0>::" + get + "(v); }) return " + fc + "<U, S, 0>::" + get + "(v);"
        out += box_as + "return v.operator S();"
        out += rec_as + "return static_cast<S>(v);"
        out += " else if constexpr (A && requires { " + fc + "<U, S, 1>::" + get + "(v); }) return " + fc + "<U, S, 1>::" + get + "(v);"
        out += " else return static_cast<T&&>(v); }"
        out += " template <class T, class S> inline decltype(auto) " + LowerTargets::fmt_dyn() + "(T&& v, S* s, int) { return ::" + LowerTargets::fmt_dyn() + "<false>(static_cast<T&&>(v), s); }"
        return out
    }

    /// ICE naming the Kairo source at `at` (CodegenICE).
    prot fn _ice(self, at: SourceRange, const msg: string) {
        codegen_ice(self._cg->ctx, at, msg)
    }

    /// # Entry point

    pub fn run(self) {
        self._cg->require_phase(CodegenPhase::Planned)
        var header = self._plan->mode() == PlanMode::Header
        self._spell->nua_macro = header
        // before anything asks defines(), _needs_new below included
        if header && self.cycle_defs {
            self._note_cycle_defs()
        }

        if header {
            self._header_prologue()
        }

        // A rebuilding `op =` calls the global placement `::new`, which only
        // <new> declares: asked for ahead of every class, and only by a TU or
        // header that writes one (_needs_new). Outside the guard below:
        // a header that needs it may follow one that defined the guard
        // without it.
        if self._needs_new() {
            self._cg->out()->system_header(
                self._tu_at(),
                LowerTargets::cxx_new_header(),
            )
        }

        // A constexpr one calls cx_construct_at, which the placement block
        // writes (it has no header: a target with no C++ library has no
        // <memory>).
        if self._needs_new(true) {
            self._cg->out()->unanchored(true)
            self._placement_block()
            self._cg->out()->unanchored(false)
        }

        // after the header's every include, <new> included: what an include
        // defines must be shielded too (a later one, <exception> in the
        // panic helpers, gets its own #undefs from guard_macros)
        if header && self.macro_guard {
            self._cg->out()->directive(
                self._tu_at(),
                EmitPlan::macro_guard_mark(),
            )
        }

        // A header carries the module's inline and template bodies too
        // (EmitPlan::visible_bodies), so it needs these as much as a
        // preamble. Guarded there: one C++ TU may include several Kairo
        // headers, and __kairo_tmp is a DEFINITION. An include's token
        // stream cannot be guarded; HelperBlock::Helpers stands in for the macro.
        if !self.written.has(HelperBlock::Helpers) {
            self._cg->out()->unanchored(true)
            if header && self._cg->opts.crash_handler {
                self._library_handler_mark()
            }

            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::lower_helpers_guard(),
                )
            }

            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::lower_helpers_guard(),
                )
            }

            // The array-prvalue alias, once per TU, ahead of every body that
            // can name it.
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, decltype(sizeof(0)) N> using " + LowerTargets::array_alias() + " = T[N];",
            )

            self._cg->out()->brk()
            // The materialized-temporary helper: the one place it is spelled.
            // A forwarding reference binds the prvalue, so the address is the
            // temporary's, which lives to the end of the full-expression.
            // constexpr: an eval extension call's prvalue receiver
            // (`Pt(1).m()`) is materialized inside the constant evaluation
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> constexpr auto " + LowerTargets::tmp_addr() + "(T&& t) { return " + LowerTargets::address_of(
                    "t",
                ) + "; }",
            )

            self._cg->out()->brk()
            // The non-deduced spelling of a type (Functions.k, _forwarder).
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> struct " + LowerTargets::nondeduced() + " { using type = T; };",
            )

            self._cg->out()->brk()
            // An ADT's variant tags: `E(::__kairo_adt_variant<I>{}, ...)` picks variant I's
            // constructor. The explicit default constructor keeps a bare `{}`
            // from converting into a tag.
            self._cg->out()->spell(
                self._tu_at(),
                "template <" + builtin_info(
                    BuiltinKind::U32,
                )->cxx + " I> struct " + LowerTargets::adt_variant_tag() + " { explicit " + LowerTargets::adt_variant_tag() + "() = default; };",
            )

            self._cg->out()->brk()
            // Construction and destruction in place. `new (p) T(...)` finds T's
            // own placement operator new first (an ADT payload declares one),
            // which needs no <new>, so it is never `::new`.
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, class... A> inline void " + LowerTargets::construct_at() + "(T* p, A&&... a) { new (p) T(static_cast<A&&>(a)...); }",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> inline void " + LowerTargets::destroy_at() + "(T* p) noexcept { p->~T(); }",
            )

            self._cg->out()->brk()
            // An integer division's zero-divisor crash (EmitIR::_div_form).
            // Cold and noreturn: the check is one predicted branch, and in a
            // constant expression the call makes it non-constant, so an eval
            // division by zero is a compile error.
            if self._cg->opts.crash_handler {
                // The program's handler takes the runtime's place: declared
                // for every crash this TU spells itself, and the division's
                // entry is an inline function of the same name that calls
                // it, so the checks are spelled one way in every program.
                var dz = LowerTargets::div_zero_message()
                self._cg->out()->spell(
                    self._tu_at(),
                    LowerTargets::crash_handler_decl(LowerTargets::cxx_size_t()),
                )

                self._cg->out()->brk()
                self._cg->out()->spell(
                    self._tu_at(),
                    "[[noreturn, gnu::cold]] inline void " + LowerTargets::div_zero_fn() + "() noexcept { ::" + LowerTargets::crash_exit(
                        true,
                    ) + "(reinterpret_cast<const unsigned char*>(\"" + dz + "\"), " + f"{dz.size()}" + ", " + f"{ABORT_EXIT_CODE}" + "); }",
                )
            } else {
                // The runtime's entry, for an `assert` (EmitIR::_assert):
                // with the builtin library rt/crash.h declares it, without
                // it (--freestanding) nothing else does.
                if self._cg->opts.no_builtins {
                    self._cg->out()->spell(
                        self._tu_at(),
                        LowerTargets::rt_crash_exit_decl(
                            LowerTargets::cxx_size_t(),
                        ),
                    )

                    self._cg->out()->brk()
                }

                self._cg->out()->spell(
                    self._tu_at(),
                    "extern \"C\" [[noreturn, gnu::cold]] void " + LowerTargets::div_zero_fn() + "() noexcept;",
                )
            }

            self._cg->out()->brk()

            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::Helpers)
        }

        // An atomic type and its operations (EmitPlan::needs_atomic), ahead of
        // the f-string put, which has to find the overloads it deletes.
        if !self.written.has(HelperBlock::Atomic) && self._plan->needs_atomic {
            self._cg->out()->unanchored(true)
            self._atomic_block()
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::Atomic)
        }

        // A memberwise constructor evaluates its deferred values, and braces in a
        // generic body name the same helpers (EmitPlan::needs_later).
        if !self.written.has(HelperBlock::Later)
            && (self._plan->needs_later || self._needs_later()) {
            self._cg->out()->unanchored(true)
            self._later_block()
            self._cg->out()->unanchored(false)
        }

        // The zero-sized helpers, only where the TU names one (EmitPlan::
        // needs_zst, or a record it defines that may be zero-sized or holds
        // a wrapped member), guarded on their own for the same reason.
        if !self.written.has(HelperBlock::Zst) && (self._plan->needs_zst || self._needs_zst()) {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::zst_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::zst_guard(),
                )

                // a header may be compiled for either ABI: MSVC's overlaps
                // an empty member only under its own spelling
                var nua = LowerTargets::nua_macro()
                self._cg->out()->directive(
                    self._tu_at(),
                    "#if defined(_MSC_VER) && !defined(__MINGW32__)",
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + nua + " [[msvc::no_unique_address]]",
                )

                self._cg->out()->directive(self._tu_at(), "#else")
                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + nua + " [[no_unique_address]]",
                )

                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._zst_helpers(header)
            self.written.set(HelperBlock::Zst)
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            if self.written.has(HelperBlock::DmTrait) {
                self._zst_dm_specs(header)
            }

            self._cg->out()->unanchored(false)
        }

        // The unit class (EmitPlan::needs_unit), guarded on its own for the
        // same reason; the Panic preamble writes it too (_unit_block).
        if self._plan->needs_unit || self._spell->any_void_form() {
            self._cg->out()->unanchored(true)
            self._unit_block()
            self._cg->out()->unanchored(false)
        }

        // The array record (EmitPlan::needs_array_record), guarded on its own
        // for the same reason.
        if !self.written.has(HelperBlock::ArrayRecord) && self._plan->needs_array_record {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::array_record_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::array_record_guard(),
                )
            }

            self._cg->out()->spell(
                self._tu_at(),
                InterfaceEmitter::_array_record_helpers(),
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::ArrayRecord)
        }

        // `T derives B` in a head (Speller::derives_text): a named concept,
        // so the same bound in two heads is one atom to clang's ordering.
        // Only where a requires clause the plan expands tests `derives`
        // (EmitPlan::needs_derives), so no other TU's text changes. A header
        // is read at its host's language level and a concept needs C++20;
        // any head that names it already carries a requires-clause.
        if !self.written.has(HelperBlock::Derives) && self._plan->needs_derives {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::derives_concept_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::derives_concept_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#if __cplusplus >= 202002L",
                )
            }

            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, class B> concept " + LowerTargets::derives_concept() + " = " + Speller::is_base_of_text(
                    "B",
                    "T",
                ) + ";",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::Derives)
        }

        // A generator's push form (Compiler/Spec/Codegen.md#push-form), only
        // where the plan declares a generator, so no other TU's text
        // changes: the body of the `for` that calls it, as a pointer to the
        // body's lambda and the one function that calls it (`th<F>`). An
        // aggregate of two words, built from constants where the loop is
        // written (EmitIR::_push_for): once the push form is inlined the
        // function is a constant, so each `yield` is a direct call of the
        // body from the first pass of the optimizer on. A constructor
        // would hide the constant behind a call until a later round. The
        // rvalue overload takes a yielded temporary, which lives until the
        // body returns. `__kairo_at` names the yielded value's address as
        // the loop's generator local does.
        if !self.written.has(HelperBlock::GenEach) && self._plan->declares_generator() {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::gen_each_guard(),
                )
            }

            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::gen_each_guard(),
                )
            }

            var ge = LowerTargets::gen_each()
            var ai = LowerTargets::attr_always_inline()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> struct " + ge + " { bool (*c)(void*, T&) noexcept; void* x; template <class F> static bool th(void* p, T& v) noexcept { return (*static_cast<F*>(p))(v); } " + ai + "bool operator()(T& v) const noexcept { return c(x, v); } " + ai + "bool operator()(T&& v) const noexcept { return c(x, v); } };",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> struct " + LowerTargets::gen_at() + " { T* p; " + ai + "T* current() const noexcept { return p; } };",
            )

            self._cg->out()->brk()
            self._gen_iter_helper()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::GenEach)
        }

        // The destructive-move trait: before the slots, which ask it, and
        // before any record definition specializes it. Only where one does,
        // a slot is planned, a by-value parameter's helpers are (they ask
        // it too: EmitPlan::needs_value_param), or an instance decides a
        // move, whose site asks it (EmitIR::_disarm_site), so no other TU's
        // text changes.
        var slots = !self.written.has(HelperBlock::CtorSlots) && self._needs_ctor_slots()
        var vparam = self._plan->needs_value_param
        if !self.written.has(HelperBlock::DmTrait)
            && (slots || vparam || self._plan->needs_instance_move || self._needs_dm_trait()) {
            self._cg->out()->unanchored(true)
            self._dm_trait_helper(header)
            self._cg->out()->unanchored(false)
        }

        if !self.written.has(HelperBlock::ValueParam) && vparam {
            self._cg->out()->unanchored(true)
            self._value_param_helpers(header)
            self._cg->out()->unanchored(false)
        }

        // A constructor that initializes a field in place (_ctor_slot_helpers).
        // Only when one is planned, so no other TU's text changes; guarded
        // apart from the helpers above, which an earlier header may have
        // defined without these.
        if slots {
            self._cg->out()->unanchored(true)
            self._ctor_slot_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::CtorSlots)
        }

        // A deferred f-string hole's put (EmitPlan::needs_fmt_dyn), guarded
        // on its own for the same reason.
        if !self.written.has(HelperBlock::FmtDyn) && self._plan->needs_fmt_dyn {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::fmt_dyn_guard(),
                )
            }

            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::fmt_dyn_guard(),
                )
            }

            self._cg->out()->spell(self._tu_at(), self._fmt_dyn_helper())
            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::FmtDyn)
        }

        // The instance-decided move and binder type (EmitPlan::
        // needs_instance_move), guarded on their own for the same reason:
        // the same test the instance check reads as "cannot be copied".
        if !self.written.has(HelperBlock::InstanceMove) && self._plan->needs_instance_move {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::instance_move_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::instance_move_guard(),
                )
            }

            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> constexpr decltype(auto) " + LowerTargets::instance_move() + "(T& v) noexcept { if constexpr (__is_constructible(T, T&)) { return static_cast<T&>(v); } else { return static_cast<T&&>(v); } }",
            )

            self._cg->out()->brk()
            // an array record has a copy constructor, an array no copy: the
            // record is told by its `__kairo_raw`, which reads the same
            // where the record is not defined
            var cp = LowerTargets::binder_type() + "_copies"
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, class = void> inline constexpr bool " + cp + " = __is_constructible(T, T&); template <class T> inline constexpr bool " + cp + "<T, decltype(static_cast<typename T::__kairo_raw*>(nullptr), void())> = false;",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> using " + LowerTargets::binder_type() + " = __type_pack_element<" + cp + "<T> ? 0 : 1, T, const T&>;",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> using " + LowerTargets::take_type() + " = __type_pack_element<" + cp + "<T> ? 0 : 1, T, T&&>;",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, class R, class C> requires (!__is_rvalue_reference(R)) void " + LowerTargets::takes_rvalue() + "(R (C::*)(T&&)) noexcept;",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, class R, class C> requires (!__is_rvalue_reference(R)) void " + LowerTargets::takes_rvalue() + "(R (C::*)(T&&) const) noexcept;",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <bool B, class T> constexpr decltype(auto) " + LowerTargets::move_to() + "(T&& v) noexcept { if constexpr (B) { return static_cast<T&&>(v); } else { return T(static_cast<T&&>(v)); } }",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::InstanceMove)
        }

        // A fixed array's bounds check (EmitPlan::needs_index_check),
        // guarded on its own for the same reason.
        if !self.written.has(HelperBlock::IndexCheck) && self._plan->needs_index_check {
            self._cg->out()->unanchored(true)
            self._index_check_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::IndexCheck)
        }

        // A failed `assert`'s entry (EmitPlan::needs_assert_fail): only
        // declared, so a second copy in a C++ TU needs no guard.
        if self._plan->needs_assert_fail {
            var z = LowerTargets::cxx_size_t()
            self._cg->out()->unanchored(true)
            self._cg->out()->spell(
                self._tu_at(),
                "extern \"C\" [[noreturn, gnu::cold]] void " + LowerTargets::assert_fail() + "(const unsigned char* at, " + z + " at_len, const unsigned char* msg, " + z + " msg_len) noexcept;",
            )

            self._cg->out()->brk()
            self._cg->out()->unanchored(false)
        }

        // The eval float routines (EmitPlan::float_routines), ahead of the
        // lane helpers that build on them, guarded on their own for the
        // same reason.
        if !self.written.has(HelperBlock::EvalFloat) && self._plan->float_routines() {
            self._cg->out()->unanchored(true)
            self._float_routines(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::EvalFloat)
        }

        // The lane vector and mask types (EmitPlan::needs_lanes), guarded
        // on their own for the same reason.
        if !self.written.has(HelperBlock::Lanes) && self._plan->needs_lanes {
            self._cg->out()->unanchored(true)
            self._lane_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::Lanes)
        }

        // The may_alias pointee of an `unsafe *T` (EmitPlan::
        // needs_may_alias), guarded on its own for the same reason.
        if !self.written.has(HelperBlock::MayAlias) && self._plan->needs_may_alias {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::may_alias_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::may_alias_guard(),
                )
            }

            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> struct " + LowerTargets::may_alias() + " { typedef T __attribute__((may_alias)) t; };",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::MayAlias)
        }

        // The read-only view of an unmarked argument (EmitPlan::
        // needs_read_only), guarded on its own for the same reason.
        if !self.written.has(HelperBlock::ReadOnly) && self._plan->needs_read_only {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::read_only_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::read_only_guard(),
                )
            }

            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> [[gnu::always_inline]] constexpr T const& " + LowerTargets::read_only() + "(T const& t) noexcept { return t; }",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::ReadOnly)
        }

        // -fnonnull-safe-pointers (EmitIR::_nonnull_params, _nonnull_wrap), guarded on its own
        // for the same reason. constexpr: a field read in an eval body goes
        // through it too, and in a constant evaluation the assumption is
        // ignored and the trap is never reached on a non-null pointer.
        if !self.written.has(HelperBlock::NonNull)
            && (self._cg->opts.nonnull_ptrs || self._cg->opts.align_ptrs) {
            self._cg->out()->unanchored(true)
            // Under a guard of its own and with no option in it: two headers
            // built with different options can meet in one file, and the one
            // that comes second may be the only one to use param_align.
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::is_known_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::is_known_guard(),
                )
            }

            var z  = "decltype(sizeof(0))"
            var kn = LowerTargets::is_known()
            var pa = LowerTargets::param_align()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> inline constexpr bool " + kn + " = requires { sizeof(T); }; template <class T> requires (!__is_same(T, __remove_cv(T))) inline constexpr bool " + kn + "<T> = " + kn + "<__remove_cv(T)>; template <template <class, " + z + "> class A, class E, " + z + " N> requires (!" + kn + "<E>) inline constexpr bool " + kn + "<A<E, N>> = false;",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> inline constexpr " + z + " " + pa + " = 1; template <class T> requires " + kn + "<T> inline constexpr " + z + " " + pa + "<T> = alignof(T);",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::nonnull_ptr_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::nonnull_ptr_guard(),
                )
            }

            var check = if (self._cg->opts.check_assume) => ("if (p == nullptr) { " + LowerTargets::clang_trap() + "(); }")
                        else => LowerTargets::clang_assume() + "(p != nullptr);"
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T> [[gnu::always_inline]] constexpr T* " + LowerTargets::nonnull_ptr() + "(T* p) noexcept { " + check + " return p; }",
            )

            // sized_ptr: align where optimizing, dereferenceable where null is
            // ruled out. An incomplete T and a constant evaluation say nothing.
            // `Align` is false for a parameter that carries align_value
            // (EmitIR::_align_attr): only the dereferenceable fact is left.
            var facts = ""
            if self._cg->opts.align_ptrs {
                // alignof 1 is always true, and clang warns about the check
                facts += "if constexpr (Align && alignof(T) > 1) { " + LowerTargets::clang_assume() + "(__builtin_is_aligned(p, alignof(T))); } "
            }

            if self._cg->opts.nonnull_ptrs {
                // the builtin takes no volatile pointer
                facts += "__builtin_assume_dereferenceable(const_cast<const void*>(static_cast<const volatile void*>(p)), sizeof(T)); "
            }

            self._cg->out()->spell(
                self._tu_at(),
                "template <bool Align = true, class T> [[gnu::always_inline]] constexpr T* " + LowerTargets::sized_ptr() + "(T* p) noexcept { if constexpr (::" + kn + "<T>) { if (!__builtin_is_constant_evaluated()) { " + facts + "} } return p; }",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::NonNull)
        }

        // A Kairo `fn` value (EmitPlan::needs_fn_value), guarded on its own
        // for the same reason.
        if !self.written.has(HelperBlock::FnValue) && self._plan->needs_fn_value {
            self._cg->out()->unanchored(true)
            self._fn_value_helper(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::FnValue)
        }

        // The carriers of a record in a signature C shares (EmitPlan::
        // needs_c_pass).
        if !self.written.has(HelperBlock::CPass) && self._plan->needs_c_pass {
            self._cg->out()->unanchored(true)
            self._c_pass_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::CPass)
        }

        // `eval for` and eval generators (Compiler/Spec/Eval.md#eval-for), only where one is:
        // every other TU's text is unchanged.
        if !self.written.has(HelperBlock::EvalHelpers) && self._needs_eval_helpers() {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::eval_helpers_guard(),
                )
            }

            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::eval_helpers_guard(),
                )
            }

            // `eval for` and eval generators (Compiler/Spec/Eval.md#eval-for): the index pack an
            // expansion runs over, the compile-time buffer a generator
            // pushes into (a transient constexpr allocation, freed before
            // the constant escapes), and the literal array its values are
            // copied into. Plain text, needing no header.
            var sz = "decltype(sizeof(0))"
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, T... I> struct " + LowerTargets::eval_iseq() + " {};",
            )

            self._cg->out()->brk()
            var eb = LowerTargets::eval_buf()
            var bp = LowerTargets::eval_buf_data()  // EmitIR reads these three.
            var bn = LowerTargets::eval_buf_count()
            var bu = LowerTargets::eval_buf_push()
            self._cg->out()->spell(self._tu_at(),
                "template <class T> struct " + eb + " { T* " + bp + " = nullptr; " + sz + " " + bn + " = 0; " + sz + " cap = 0; " +
                "constexpr " + eb + "() = default; " +
                "constexpr " + eb + "(" + eb + "&& o) : " + bp + "(o." + bp + "), " + bn + "(o." + bn + "), cap(o.cap) { o." + bp + " = nullptr; o." + bn + " = 0; o.cap = 0; } " +
                eb + "(const " + eb + "&) = delete; " +
                // `::new` / `::delete[]`: in C++-facing text a Kairo record
                // has its own operator new (_cxx_alloc_ops), which constant
                // evaluation refuses; only the global one may run there.
                "constexpr void " + bu + "(T v) { if (" + bn + " == cap) { " + sz + " c = cap ? cap * 2 : 8; T* q = ::new T[c]; " +
                "for (" + sz + " i = 0; i < " + bn + "; ++i) q[i] = " + bp + "[i]; ::delete[] " + bp + "; " + bp + " = q; cap = c; } " + bp + "[" + bn + "++] = v; } " +
                "constexpr ~" + eb + "() { ::delete[] " + bp + "; } };")
            self._cg->out()->brk()
            self._cg->out()->spell(
                self._tu_at(),
                "template <class T, " + sz + " N> struct " + LowerTargets::eval_arr() + " { T " + LowerTargets::eval_arr_values() + "[N ? N : 1]; };",
            )

            self._cg->out()->brk()
            // A string literal C++ reads at compile time (Compiler/Spec/Eval.md#strings-at-compile-time): its
            // bytes and a NUL, keyed on the bytes, so one literal is one
            // object wherever it is spelled.
            self._cg->out()->spell(
                self._tu_at(),
                "template <unsigned char... C> inline constexpr unsigned char " + LowerTargets::eval_str() + "[sizeof...(C) + 1] = {C..., 0};",
            )

            self._cg->out()->brk()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::EvalHelpers)
        }

        // Each long compile-time string (Compiler/Spec/Eval.md#value-nodes): ahead of every type
        // and body, which may spell it (a consteval body, an eval binding,
        // a value argument), foreign ones included.
        self._big_strs(header)

        // The niche trait (_niche_helpers), wherever an enum is defined: a
        // plain enum's specialization of it follows the enum, and an ADT's
        // record answers it.
        if !self.written.has(HelperBlock::NicheHelpers) && self._needs_niche_helpers() {
            self._cg->out()->unanchored(true)
            self._niche_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::NicheHelpers)
        }

        // What a record's C++ operator new / delete call (_cxx_alloc_ops),
        // ahead of the first record C++-facing text defines.
        if !self.written.has(HelperBlock::CxxAlloc)
            && (self._needs_cxx_alloc()
                || self._plan->needs_runtime_array
                || self._plan->needs_cxx_heap) {
            self._cg->out()->unanchored(true)
            self._cxx_alloc_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::CxxAlloc)
        }

        // `@cxx::new` / `@cxx::delete` of a Kairo record.
        if !self.written.has(HelperBlock::CxxHeap) && self._plan->needs_cxx_heap {
            self._cg->out()->unanchored(true)
            self._cxx_heap_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::CxxHeap)
        }

        // Runtime arrays (_rta_helpers), after the bounds check and the
        // allocator's block, both of which it calls.
        if !self.written.has(HelperBlock::RuntimeArray) && self._plan->needs_runtime_array {
            self._cg->out()->unanchored(true)
            self._rta_helpers(header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::RuntimeArray)
        }

        // A pack-expanded variant's payload union (_pack_union), wherever an
        // ADT with one is defined.
        if !self.written.has(HelperBlock::PackUnion) && self._needs_pack_union() {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::adt_pack_guard(),
                )
            }

            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::adt_pack_guard(),
                )
            }

            self._pack_union()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::PackUnion)
        }

        // The Panic lang item's layout helpers (_panic_helpers), wherever an
        // ADT with its knobs is defined.
        // The type id and panic set helpers come with it, and alone where only a
        // generator handle is defined (its set is spelled through them).
        if !self.written.has(HelperBlock::PanicHelpers)
            && (self._panic_enum_defined() != &null || self._panic_yield_defined()) {
            self._cg->out()->unanchored(true)
            if header {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::panic_set_guard(),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::panic_set_guard(),
                )
            }

            self._panic_set_helpers()
            if header {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            if self._panic_enum_defined() != &null {
                if header {
                    self._cg->out()->directive(
                        self._tu_at(),
                        "#ifndef " + LowerTargets::panic_helpers_guard(),
                    )

                    self._cg->out()->directive(
                        self._tu_at(),
                        "#define " + LowerTargets::panic_helpers_guard(),
                    )
                }

                self._panic_helpers(self._panic_enum_defined())
                if header {
                    self._cg->out()->directive(self._tu_at(), "#endif")
                }
            }

            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::PanicHelpers)
        }

        // A `try`'s raw slot with no Panic lang item defined here (a C++
        // exception arm's value, EmitPlan::needs_raw_slot).
        if !self.written.has(HelperBlock::RawSlot) && self._plan->needs_raw_slot {
            self._cg->out()->unanchored(true)
            self._raw_slot_helpers(header)
            self._cg->out()->unanchored(false)
        }

        // Union storage for locals a site ends early (EmitPlan::needs_union_local).
        if !self.written.has(HelperBlock::UnionLocal) && self._plan->needs_union_local {
            self._cg->out()->unanchored(true)
            self._union_local_helpers(header)
            self._cg->out()->unanchored(false)
        }

        // The duck-call wrapper's tag (EmitPlan::needs_nopanic).
        if !self.written.has(HelperBlock::Nopanic) && self._plan->needs_nopanic {
            self._cg->out()->unanchored(true)
            self._nopanic_helpers()
            self._cg->out()->unanchored(false)
        }

        // The record type of the TU's panic site table (EmitIR::_panic_sites,
        // Compiler/Spec/Panic.md#site-ids), when it has sites. The C++ view reads the table too
        // (_panic_api writes it then).
        if !self.written.has(HelperBlock::SiteType) && unwrap!(self._cg->tu)->panic_sites.size() > 0 {
            self._cg->out()->unanchored(true)
            self._site_type(header)
            self._cg->out()->unanchored(false)
        }

        // Under the interface PCH the table's code came with the PCH, which
        // leaves its constructor out (_site_type): a TU with sites writes it.
        if !self.pch_stream && !self.written.has(HelperBlock::SiteLink) && unwrap!(self._cg->tu)->panic_sites.size() > 0 {
            self._cg->out()->unanchored(true)
            self._site_link_hooks()
            self._cg->out()->unanchored(false)
        }

        var i: usize = 0
        var n        = self._plan->entries.size()

        // tier 0: consecutive same-namespace entries share one wrapper.
        while i < n && self._plan->entries[i].tier == PlanTier::FwdDecls {
            var *e = &self._plan->entries[i]
            var ns = self._entry_ns(e)
            // The unnamed nesting is part of the wrapper, so a run shares one
            // only if it agrees on that too: grouping on the segments alone
            // would put a `priv` decl in a `pub` decl's namespace.
            var anon   = self._entry_anon(e)
            var opened = self._ns_open(e->decl, ns, anon)
            while i < n && self._plan->entries[i].tier == PlanTier::FwdDecls {
                var *f  = &self._plan->entries[i]
                var fns = self._entry_ns(f)
                if !self._same_ns(ns, fns) {
                    break
                }

                if self._entry_anon(f) != anon {
                    break
                }

                if header && !f->own && f->need == PlanNeed::Complete {
                    i += 1
                    continue
                } // included.

                if f->scope != &null {
                    self._cg->out()->spell(
                        self._at(f->decl),
                        "struct " + unwrap!(f->scope)->name + ";",
                    )
                } else if f->witness != &null && f->is_concept {
                    // Guarded in a header, as the primary is: a definition.
                    var g = LowerTargets::concept_guard(
                        Speller::_path_ident(unwrap!(f->witness)->key),
                    )

                    if header {
                        self._cg->out()->directive(
                            self._tu_at(),
                            "#ifndef " + g,
                        )
                    }

                    if header {
                        self._cg->out()->directive(
                            self._tu_at(),
                            "#define " + g,
                        )
                    }

                    EmitWitness(self._cg, self._spell).concept_def(f->witness)
                    if header {
                        self._cg->out()->directive(self._tu_at(), "#endif")
                    }
                } else if f->witness != &null && unwrap!(f->witness)->std_hash {
                    // A class definition, so guarded in a header as a concept is.
                    var g = LowerTargets::witness_guard(
                        "decl_" + Speller::_path_ident(unwrap!(f->witness)->key),
                    )

                    if header {
                        self._cg->out()->directive(
                            self._tu_at(),
                            "#ifndef " + g,
                        )
                    }

                    if header {
                        self._cg->out()->directive(
                            self._tu_at(),
                            "#define " + g,
                        )
                    }

                    EmitWitness(self._cg, self._spell).fwd(unwrap!(f->witness))
                    if header {
                        self._cg->out()->directive(self._tu_at(), "#endif")
                    }
                } else if f->witness != &null {
                    EmitWitness(self._cg, self._spell).fwd(unwrap!(f->witness))
                } else if !self._plan->value_param_record(f->decl, &null) {
                    // A template over a class-typed value parameter (Compiler/Spec/Eval.md
                    // 7e) cannot be declared before that class is complete:
                    // tier 1 declares it right after the class (_vp_fwd_decls).
                    self._fwd_decl(unwrap!(f->decl))
                }

                i += 1
            }

            self._ns_close(opened)
        }

        // The C++ view of a panic result (_panic_api), after the forward
        // declarations: its templates name the Panic lang item.
        if !self.written.has(HelperBlock::PanicApi) && self._panic_enum_defined() != &null {
            self._cg->out()->unanchored(true)
            self._panic_api(unwrap!(self._panic_enum_defined()), header)
            self._cg->out()->unanchored(false)
            self.written.set(HelperBlock::PanicApi)
        }

        // Each type-id-tagged instance's element ids (_type_id_specs), at
        // global scope after the forward declarations they name and before
        // any definition or body could use one.
        for var j: usize = 0; j < n; ++j {
            var *te = &self._plan->entries[j]
            if te->tier == PlanTier::Instantiations {
                self._type_id_specs(te->decl, te->inst)
            }
        }

        // Those that have no line but may still be formed here
        // (EmitPlan::id_only), in the interface PCH's stream too
        for *oe in self._plan->id_only {
            self._type_id_specs((*oe)->primary, *oe)
        }

        // A kcc include writes no instantiation, but its host instantiates
        // every Panic it uses: IncludeEmitter hands over the ones it pruned.
        for var j: usize = 0; j < self.pruned_insts.size(); ++j {
            var *pe = self.pruned_insts[j]
            self._type_id_specs(pe->primary, pe)
        }

        if self._plan->needs_c_trait {
            self._c_trait_specs(header)
        }

        // The early items (EmitPlan::early, Compiler/Spec/Eval.md#value-nodes) are defined among
        // the records below; declared first, so a body may call one defined
        // after it, and read an eval binding whose definition follows. A
        // method is declared by its class. One whose own signature computes
        // from another early item (`eval fn f(a: [i32; g(1)])`) evaluates
        // that item where it is declared: it is declared once those are
        // defined instead (_late_decls), and EmitPlan::_early puts every
        // item that calls it after them too.
        var late:   [*Declarations::FunctionDecl]
        var late_d: [*Decl?]
        var todo:   [*Decl]                       // the early items tier 1 below still defines.
        for var j: usize = i; j < n && self._plan->entries[j].tier == PlanTier::Definitions; ++j {
            var *te = &self._plan->entries[j]
            if te->eval_item != &null && self.defines(te) {
                todo.push(unwrap!(te->eval_item))
            }
        }

        for var j: usize = i; j < n && self._plan->entries[j].tier == PlanTier::Definitions; ++j {
            var *ee = &self._plan->entries[j]
            if ee->eval_item == &null || !self.defines(ee) {
                continue
            }

            var *ev? = dyn_cast_if_present<Declarations::VariableDecl>(
                ee->eval_item,
            )

            if ev != &null {
                self._run_wrapped(
                    ee->decl,
                    !header,
                    fn () { self._global_var_decl(ev) },
                )

                continue
            }

            var *ef? = dyn_cast_if_present<Declarations::FunctionDecl>(
                ee->eval_item,
            )

            if ef == &null || DeclFacts::decl_extension_of(ee->eval_item) != &null {
                continue
            }

            var *fdc? = ef->semantic_dc
            if fdc != &null && fdc->is_type_scope() {
                continue
            }

            var sig: [*Decl]
            self._plan->sig_items(ef, &sig)
            if sig.size() > 0 {
                late.push(ef)
                late_d.push(ee->decl)
                continue
            }

            self._run_close()
            self._wrapped(ee->decl, fn () { self._free_fn_decl(ef, &null) })
        }

        self._run_close()
        self._late_decls(&late, &late_d, todo)

        // What an early body names at run time (string's empty literal, say)
        // has its tier 2 declaration here: once only, C++ refuses a default
        // argument given twice.
        var ahead: llvm::DenseSet<u64>
        for var j: usize = i; j < n; ++j {
            var *ae = &self._plan->entries[j]
            if ae->tier != PlanTier::Functions || (header && !ae->own) {
                continue
            }

            for var k: usize = 0; k < self._plan->early_decls.size(); ++k {
                if self._plan->early_decls[k] == ae->decl {
                    self._tier2_decl(unwrap!(ae->decl), header)
                    ahead.insert(unwrap!(ae->decl) as usize as u64)
                    break
                }
            }
        }

        self._run_close()

        // The functions a record's friend line names qualified
        // (EmitPlan::friend_early), declared ahead of every record. A header
        // declares only those of the modules whose records it defines:
        // another's come with the header that defines the record.
        for var j: usize = 0; j < self._plan->friend_early.size(); ++j {
            var *fe        = self._plan->friend_early[j]
            var fed: *Decl = fe
            if ahead.contains(fed as usize as u64) {
                continue
            }

            if header && Speller::fid_of(fe) != self._plan->home() && !self._cycle_tu(fe) {
                continue
            }

            self._wrapped(fe, fn () { self._free_fn_decl(fe, &null) })
        }

        // tier 1
        var t0_end: usize = 0
        while t0_end < n && self._plan->entries[t0_end].tier == PlanTier::FwdDecls {
            t0_end += 1
        }

        // The destructive-move trait of each class whose answer needs no
        // definition, ahead of them all (_dm_ahead).
        for var j: usize = i; j < n && self._plan->entries[j].tier == PlanTier::Definitions; ++j {
            var *de = &self._plan->entries[j]
            if !self.defines(de) {
                continue
            }

            if de->eval_item != &null || de->scope != &null || de->witness != &null {
                continue
            }

            self._dm_spec_ahead(de->decl, self._cycle_guard(de, true))
        }

        self._vp_declared.clear()
        while i < n && self._plan->entries[i].tier == PlanTier::Definitions {
            self._vp_fwd_decls(t0_end, i, header)
            var *e = &self._plan->entries[i]
            i += 1
            if !self.defines(e) { // its header was included.
                continue
            }

            if e->eval_item != &null {
                if self.ir != &null {
                    self.ir->early(e->eval_item)
                } else {
                    var local_ir = EmitIR(self._cg)
                    local_ir.early(e->eval_item)
                }

                var left: [*Decl]
                for var k: usize = 0; k < todo.size(); ++k {
                    if todo[k] != e->eval_item {
                        left.push(todo[k])
                    }
                }

                todo = left
                self._late_decls(&late, &late_d, todo)
                continue
            }

            if e->scope != &null {
                var opened = self._ns_open(e->decl, unwrap!(e->scope)->ns, false)
                self._scope_def(unwrap!(e->scope))
                self._ns_close(opened)
                self._scope_traits(unwrap!(e->scope))
                continue
            }

            if e->witness != &null {
                // Written by every header that reaches it, so guarded there
                // as a tuple record is: two headers in one C++ TU.
                var g = LowerTargets::witness_guard(
                    Speller::_path_ident(unwrap!(e->witness)->key),
                )

                if header {
                    self._cg->out()->directive(self._tu_at(), "#ifndef " + g)
                }

                if header {
                    self._cg->out()->directive(self._tu_at(), "#define " + g)
                }

                var ahead = header && self.split_cycle && !self.cycle_defs
                if unwrap!(e->witness)->std_hash {
                    var sns     = Speller::std_ns()
                    var sopened = self._ns_open(e->decl, sns, false)
                    EmitWitness(self._cg, self._spell).def(unwrap!(e->witness))
                    self._ns_close(sopened)
                } else {
                    self._wrapped(
                        e->decl,
                        fn () {
                            EmitWitness(self._cg, self._spell).def(unwrap!(e->witness), ahead)
                        },
                    )
                }

                if header {
                    self._cg->out()->directive(self._tu_at(), "#endif")
                }

                continue
            }

            // A tuple record is defined by every TU and header that reaches
            // it (EmitPlan::_entry marks it own), so a HEADER's definition
            // is guarded: two headers in one C++ TU would define it twice.
            // A preamble includes nothing and is a token stream, which
            // carries no directive (the helpers above are guarded the same
            // way).
            var *tup? = dyn_cast_if_present<Declarations::StructDecl>(e->decl)
            var guard = header && (tup != &null && tup->tuple_arity > 0)
            var cyc   = self._cycle_guard(e, false)
            self._guard_open(cyc)
            if guard {
                self._cg->out()->directive(
                    self._tu_at(),
                    "#ifndef " + LowerTargets::tuple_guard(
                        unwrap!(tup)->tuple_arity as usize,
                    ),
                )

                self._cg->out()->directive(
                    self._tu_at(),
                    "#define " + LowerTargets::tuple_guard(
                        unwrap!(tup)->tuple_arity as usize,
                    ),
                )
            }

            self._wrapped(
                e->decl,
                fn () {
                    self._type_def(unwrap!(e->decl))
                    self._static_defs(e->decl)
                },
            )

            if guard {
                self._cg->out()->directive(self._tu_at(), "#endif")
            }

            // The destructive-move trait's specializations: at global scope,
            // right after the definition every use of them needs.
            self._dm_specs(e->decl)
            self._zst_marks(e->decl)

            // A plain enum's niche: the trait's explicit specialization, at
            // global scope, right after the definition every use of it needs.
            var *pe? = dyn_cast_if_present<Declarations::EnumDecl>(e->decl)
            if pe != &null && enum_has_niche_trait(pe) {
                self._enum_niche_trait(pe)
            }

            self._guard_close(cyc)
        }

        // Any left (its class is not defined in this stream): declared
        // before the functions, which may name it.
        self._vp_fwd_decls(t0_end, i, header)
        self._cxx_heap_marks()
        if !self.split_cycle {
            self._fmt_names()
        }

        for var j: usize = 0; j < self.pch_static_owners.size(); ++j {
            var *so = self.pch_static_owners[j]
            self._wrapped(so, fn () { self._static_defs(so, true) })
        }

        // tier 2
        while i < n && self._plan->entries[i].tier == PlanTier::Functions {
            var *e = &self._plan->entries[i]
            i += 1
            if header && !e->own {
                continue
            }

            if !ahead.contains(unwrap!(e->decl) as usize as u64) {
                self._tier2_decl(unwrap!(e->decl), header)
            }

            self._c_companion(unwrap!(e->decl))
        }

        self._run_close()

        // tier 3. A keyed companion writes none: each instance it uses is
        // instantiated in it, as in a kcc include's host.
        if self.split_cycle || self._cg->opts.line_role == LINE_KEYED {
            return
        }

        while i < n && self._plan->entries[i].tier == PlanTier::Instantiations {
            var *e = &self._plan->entries[i]
            i += 1
            if e->is_home { // definitions come after the bodies; see emit_home_instantiations
                continue
            }

            self._instantiation(e)
        }
    }

    /// Tier 3's explicit instantiation declarations and the address names, for
    /// a header whose run() left them out (split_cycle): after its includes,
    /// which define every type and template they name.
    fn emit_extern_instantiations(self) {
        self._cg->require_phase(CodegenPhase::Planned)
        self._fmt_names()
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Instantiations || e->is_home {
                continue
            }

            self._instantiation(e)
        }
    }

    /// Explicit instantiation DEFINITIONS, emitted by the backend after every
    /// body: an explicit instantiation only instantiates members defined
    /// before it.
    fn emit_home_instantiations(self) {
        self._cg->require_phase(CodegenPhase::Planned)
        if self._cg->opts.line_role == LINE_KEYED {
            return
        }

        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Instantiations || !e->is_home {
                continue
            }

            self._instantiation(e)
        }
    }

    /// # Records of an include cycle
    ///
    /// The headers of an include cycle include each other, so whichever one
    /// a C++ TU enters first, the others are written inside it while it is
    /// still open, its definitions not yet there. A record of the open
    /// header that another header's record holds by value is incomplete
    /// there (`x::X1 { y: Y1 }` beside `y::Y2 { x: X2 }`), and no order of
    /// whole headers defines both pairs. So each header of a cycle defines
    /// every record of the cycle its own definitions need complete, in its
    /// plan's order, and every header that writes such a record guards it
    /// with one macro (EmitPlan::cycle_def_macro): the first to reach it
    /// defines it, and only once.

    /// Fills _cycle_defs and _cycle_tus from the tier-1 records of another
    /// header of this header's cycle.
    priv fn _note_cycle_defs(self) {
        var group = EmitPlan::header_cycle(
            self._spell->header_path(self._cg->tu),
        )

        if group == 0 {
            return
        }

        // tu address -> 1 in the cycle, 2 not; header_cycle walks every
        // cycle header, so ask it once per TU
        var asked = llvm::DenseMap<u64, u8>()
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Definitions || e->own || !InterfaceEmitter::_record_entry(e) {
                continue
            }

            var *tu? = Speller::tu_of(e->decl)
            var key  = InterfaceEmitter::_tu_key(tu)
            var it   = asked.find(key)
            var hit  = false
            if it != asked.end() {
                hit = it->second == (1 as u8)
            } else {
                hit = EmitPlan::header_cycle(self._spell->header_path(tu)) == group
                asked.try_emplace(key, if (hit) => (1 as u8) else => (2 as u8))
            }

            if hit {
                self._cycle_defs.insert((unwrap!(e->decl) as usize) as u64)
                self._cycle_tus.insert(key)
            }
        }
    }

    /// `tu`'s address as a set key, 0 for none.
    priv static fn _tu_key(tu: *TranslationUnit?) -> u64 {
        return ((if (tu != null) => (unwrap!(tu) as usize) else => (0 as usize)) as u64)
    }

    /// `d` comes from a TU whose records of this header's cycle it defines
    /// (_note_cycle_defs).
    priv fn _cycle_tu(self, d: *Decl?) -> bool {
        return self._cycle_tus.contains(
            InterfaceEmitter::_tu_key(Speller::tu_of(d)),
        )
    }

    /// A tier-1 entry that is a record's definition: no extension scope,
    /// witness or early item.
    priv static fn _record_entry(e: *PlanEntry) -> bool {
        return e->decl != &null && e->scope == &null && e->witness == &null && e->eval_item == &null
    }

    /// The declaration of a tier 2 entry, a variable's in the open run.
    priv fn _tier2_decl(self, d: *Decl, header: bool) {
        if d->kind == DeclKind::VariableDecl {
            self._run_wrapped(
                d,
                !header,
                fn () {
                    self._global_var_decl(cast<Declarations::VariableDecl>(d))
                },
            )

            return
        }

        self._run_close()
        self._wrapped(
            d,
            fn () {
                self._free_fn_decl(cast<Declarations::FunctionDecl>(d), &null)
            },
        )
    }

    /// This text writes tier-1 entry `e`'s definition. A header leaves
    /// another module's to that module's header, which it includes, except
    /// the records of its include cycle it needs (above).
    prot fn defines(self, e: *PlanEntry) -> bool {
        if self._plan->mode() != PlanMode::Header || e->own {
            return true
        }

        return InterfaceEmitter::_record_entry(e)
            && self._cycle_defs.contains((unwrap!(e->decl) as usize) as u64)
    }

    /// The macro guarding entry `e`'s definition (with `ahead`, its
    /// destructive-move specialization ahead of the definitions), or "":
    /// a record of an include cycle, in every header of the cycle that
    /// writes it (above). A tuple record has its own guard.
    priv fn _cycle_guard(self, e: *PlanEntry, ahead: bool) -> string {
        if !self.cycle_defs || !InterfaceEmitter::_record_entry(e) || !self.defines(e) {
            return ""
        }

        var *tup? = dyn_cast_if_present<Declarations::StructDecl>(e->decl)
        if tup != &null && tup->tuple_arity > 0 {
            return ""
        }

        return EmitPlan::cycle_def_macro(
            self._spell->qual_name(e->decl) + self._spell->spec_suffix(e->decl),
            ahead,
        )
    }

    /// `#ifndef g` / `#define g` before a guarded definition, nothing for "".
    prot fn _guard_open(self, const g: string) {
        if g.is_empty() {
            return
        }

        self._cg->out()->directive(self._tu_at(), "#ifndef " + g)
        self._cg->out()->directive(self._tu_at(), "#define " + g)
    }

    /// `#endif` after a definition _guard_open guarded.
    prot fn _guard_close(self, const g: string) {
        if !g.is_empty() {
            self._cg->out()->directive(self._tu_at(), "#endif")
        }
    }

    /// # Header prologue

    /// `#pragma once`, then one `#include` per foreign module reached at
    /// Complete, or whose FUNCTION is declared (EmitPlan::header_includes).
    /// A header in an include cycle (split_cycle) has its declarations
    /// here, which include each other header of its cycle the declarations
    /// need, and the whole header of every other module they need. With
    /// cycle_tail it first defines its cycle_macro and, when no header of
    /// its cycle is open, opens the cycle as its root (EmitPlan::
    /// tail_unit_path).
    priv fn _header_prologue(self) {
        var at = self._tu_at()
        self._cg->out()->directive(at, "#pragma once")
        var group: u32 = 0
        if self.split_cycle {
            group = EmitPlan::header_cycle(
                self._spell->header_path(self._cg->tu),
            )
        }

        if self.cycle_tail && group != 0 {
            var own  = self._spell->header_path(self._cg->tu)
            var open = EmitPlan::cycle_open_macro(group)
            self._cg->out()->directive(
                at,
                "#define " + EmitPlan::cycle_macro(own),
            )

            self._cg->out()->directive(at, "#ifndef " + open)
            self._cg->out()->directive(at, "#define " + open)
            self._cg->out()->directive(
                at,
                "#define " + EmitPlan::cycle_root_macro(own),
            )

            self._cg->out()->directive(at, "#endif")
        }

        self._abi_guard(at)
        // The module's ffi headers first: its declarations and its inline
        // bodies name what they declare, exactly as the module's own TU did.
        for var i: usize = 0; i < self._ffi_lines.size(); ++i {
            self._cg->out()->directive(at, self._ffi_lines[i])
        }

        var incs = self._plan->header_includes(
            if (self.split_cycle) => (1 as u8) else => (0 as u8),
        )

        for var i: usize = 0; i < incs.size(); ++i {
            var p = incs[i].copy()
            if group != 0 && EmitPlan::header_cycle(p) == group {
                if self.cycle_tail {
                    self.include_cycle_header(p)
                    continue
                }

                p = EmitPlan::decl_unit_path(p)
            }

            self._cg->out()->directive(at, "#include \"" + p + "\"")
        }
    }

    /// `#include "p"` for header `p` of this header's cycle, skipped while
    /// `p` is being entered (EmitPlan::cycle_macro).
    fn include_cycle_header(self, const p: string) {
        var at = self._tu_at()
        self._cg->out()->directive(at, "#ifndef " + EmitPlan::cycle_macro(p))
        self._cg->out()->directive(at, "#include \"" + p + "\"")
        self._cg->out()->directive(at, "#endif")
    }

    /// A header that defines a `@relocatable` record refuses a compiler
    /// without `trivial_abi`: that compiler would pass the record through
    /// memory where Kairo's object code passes it in registers, and the two
    /// would link and corrupt each other's arguments.
    priv fn _abi_guard(self, at: SourceRange) {
        var found = false
        for var i: usize = 0; i < self._plan->entries.size() && !found; ++i {
            var *e = &self._plan->entries[i]
            found = e->own
                && e->decl != &null
                && e->scope == &null
                && e->witness == &null
                && self._holds_relocatable(e->decl)
        }

        if !found {
            return
        }

        self._cg->out()->directive(
            at,
            "#if !defined(__clang__) || !__has_cpp_attribute(clang::trivial_abi)",
        )

        self._cg->out()->directive(
            at,
            "#error \"Kairo headers require the Kairo Clang toolchain (trivial_abi)\"",
        )

        self._cg->out()->directive(at, "#endif")
    }

    /// `d`, or a record nested in it, is `@relocatable`.
    priv fn _holds_relocatable(self, d: *Decl?) -> bool {
        if !self._is_type(d) {
            return false
        }

        if AttrFacts::is_relocatable(d) {
            return true
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return false
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if !is_null_addr(nd) && self._holds_relocatable(nd) {
                return true
            }
        }

        return false
    }

    /// The C++ is compiled for the Microsoft C++ ABI.
    prot fn _ms_abi(self) -> bool {
        return self._spell->ms_abi()
    }

    /// # Namespace wrapping

    priv fn _same_ns(self, a: [const string;], b: [const string;]) -> bool {
        if a.size() != b.size() {
            return false
        }

        for var i: usize = 0; i < a.size(); ++i {
            if a[i] != b[i] {
                return false
            }
        }

        return true
    }

    /// Returns how many braces were opened: the named namespace, plus an
    /// unnamed one nested in it for a decl with no linkage outside its file.
    priv fn _ns_open(self, d: *Decl?, const ns: [string], anon: bool) -> u32 {
        var at     = self._at(d)
        var n: u32 = 0
        if ns.size() > 0 {
            var s = "namespace "
            s += self._spell->ns_join(ns)
            s += " {"
            self._cg->out()->spell(at, s)
            n += 1
        }

        if anon {
            self._cg->out()->spell(at, "namespace {")
            n += 1
        }

        return n
    }

    priv fn _ns_close(self, n: u32) {
        // Closing braces anchored on nothing better than the TU: the wrapper
        // has no bytes of its own.
        for var i: u32 = 0; i < n; ++i {
            self._cg->out()->spell(self._tu_at(), "}")
        }

        if n > 0 {
            self._cg->out()->brk()
        }
    }

    /// The early fns held back from the declarations ahead of tier 1 (their
    /// signature computes from another early item), each declared once no
    /// item its signature needs is still in `todo`; one defined meanwhile
    /// needs no declaration. Taken off `late` either way.
    priv fn _late_decls(self,
                        @inout late:   [*Declarations::FunctionDecl],
                        @inout late_d: [*Decl?],
                        todo:          [const *Decl;]) {
        var keep:   [*Declarations::FunctionDecl]
        var keep_d: [*Decl?]
        for var k: usize = 0; k < late.size(); ++k {
            var *f            = (late)[k]
            var fd:     *Decl = f
            var defined       = true
            for var t: usize = 0; t < todo.size(); ++t {
                if (todo)[t] == fd {
                    defined = false
                    break
                }
            }

            if defined {
                continue
            }

            var sig: [*Decl]
            self._plan->sig_items(f, &sig)
            var ready = true
            for var a: usize = 0; a < sig.size() && ready; ++a {
                for var t: usize = 0; t < todo.size(); ++t {
                    if (todo)[t] == sig[a] {
                        ready = false
                        break
                    }
                }
            }

            if !ready {
                keep.push(f)
                keep_d.push((late_d)[k])
                continue
            }

            self._wrapped((late_d)[k], fn () { self._free_fn_decl(f, &null) })
        }

        (late)   = keep
        (late_d) = keep_d
    }

    prot fn _wrapped(self, d: *Decl?, body: fn()) {
        // A definition of a C++-declared function declares nothing, so it
        // opens no namespace either (it is not in the module's).
        var *df? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if df != &null && Speller::defines_foreign(df) {
            return
        }

        var ns     = self._spell->ns_segments(d)
        var opened = self._ns_open(d, ns, Speller::is_anon(d))
        body()
        self._ns_close(opened)
    }

    /// `body` in `d`'s wrapper, the block the declaration before it left
    /// open when both are in one namespace with the same unnamed nesting:
    /// clang walks every earlier opening of a namespace each time the TU
    /// reopens it, so a block per declaration costs time quadratic in a
    /// module's constants. `merge` false gives `d` a block of its own (a
    /// header's layout reads a block's first declaration as the block's
    /// own). Whatever is written next at another scope calls _run_close
    /// first.
    priv fn _run_wrapped(self, d: *Decl?, merge: bool, body: fn()) {
        if !merge {
            self._wrapped(d, body)
            return
        }

        var ns   = self._spell->ns_segments(d)
        var anon = Speller::is_anon(d)
        if !self._run_open || anon != self._run_anon || !self._same_ns(ns, self._run_ns) {
            self._run_close()
            self._run_braces = self._ns_open(d, ns, anon)
            self._run_ns     = ns
            self._run_anon   = anon
            self._run_open   = true
        }

        body()
    }

    /// Ends the run _run_wrapped left open, if any.
    prot fn _run_close(self) {
        if self._run_open {
            self._ns_close(self._run_braces)
            self._run_open = false
        }
    }

    /// A plan entry's namespace: an extension scope's own, else its decl's.
    priv fn _entry_ns(self, e: *PlanEntry) -> [string] {
        if e->scope != &null {
            return copy_strings(unwrap!(e->scope)->ns)
        }

        if e->witness != &null && unwrap!(e->witness)->std_hash {
            return Speller::std_ns()
        }

        return self._spell->ns_segments(e->decl)
    }

    /// An extension scope is never in the unnamed namespace: its members
    /// are reached as `::N::__kairo_ext_X::m` from other TUs' preambles,
    /// and a priv member is AccessCheck's to hide, not linkage's.
    priv fn _entry_anon(self, e: *PlanEntry) -> bool {
        if e->scope != &null {
            return false
        }

        return Speller::is_anon(e->decl)
    }

    prot fn _scope_qual(self, s: *ExtScope) -> string {
        var q = ""
        for var i: usize = 0; i < s->ns.size(); ++i {
            q += "::"
            q += s->ns[i]
        }

        return q + "::" + s->name
    }

    /// True the first time `key` is written into this C++ TU (tid_seen).
    prot fn _first_in_tu(self, key: u64) -> bool {
        if key in self.tid_seen {
            return false
        }

        self.tid_seen.push(key)
        return true
    }

    prot fn _at(self, d: *Decl?) -> SourceRange {
        return Speller::at(d)
    }

    /// Byte 0 of the TU: the anchor for tokens that have no bytes of their
    /// own (a directive, a namespace's closing brace), as the sink places
    /// them (EmitSink::tu_anchor).
    prot fn _tu_at(self) -> SourceRange {
        var at = tu_start_range(self._cg->ctx->sm, unwrap!(self._cg->tu)->fid)
        if self._cg->sink == &null {
            return at
        }

        return self._cg->out()->tu_anchor(at)
    }

    prot fn _is_type(self, d: *Decl?) -> bool {
        return unwrap!(d)->kind == DeclKind::ClassDecl
            || unwrap!(d)->kind == DeclKind::StructDecl
            || unwrap!(d)->kind == DeclKind::EnumDecl
            || unwrap!(d)->kind == DeclKind::UnionDecl
    }

    /// Emit an access specifier when the member's visibility differs from
    /// the running one. `prot` is `protected`.
    /// `default_priv`: an unmarked member of this kind is private (a class's
    /// variables, and nothing else).
    prot fn _access(self, cur: u8, want_in: u8, default_priv: bool, at: SourceRange) -> u8 {
        var want = want_in
        if want == vis_none() {
            want = if (default_priv) => (vis_priv()) else => vis_pub()
        }

        if want == cur {
            return cur
        }

        if want == vis_pub() {
            self._cg->out()->spell(at, "public:")
        }

        if want == vis_prot() {
            self._cg->out()->spell(at, "protected:")
        }

        if want == vis_priv() {
            self._cg->out()->spell(at, "private:")
        }

        self._cg->out()->brk()
        return want
    }

    /// Every base is public in C++, whatever the edge says: a private base refuses the upcast
    /// Kairo allows through a `derives priv` edge from another file, and makes the checked
    /// downcast return null at run time: a silent miscompile. AccessCheck enforces it in Kairo.
    prot fn _base_access(self) -> string {
        return "public"
    }

    /// The access a member is written at: Kairo's own, with the record
    /// befriending its file (_friends). Speller::cxx_vis has the rule and
    /// the members that stay public whatever they say, Speller::written_vis
    /// the module layer (a `prot` member in a module is `public:`); this
    /// adds what depends on the plan mode:
    ///
    ///   - an unmarked member that is `priv` by default is `private:` in
    ///     what C++ includes (a header, `#include "x.k"`), which may not see
    ///     it; the module's own object keeps the old spelling, a class's
    ///     variables private and the rest public, so nothing Kairo-made
    ///     outside the record's friends loses access to it.
    ///     Not an operator: C++ probes those (VisibilityFacts::is_operator_fn).
    /// What a record's C++ `begin()` returns over its iteration `op in`
    /// (Functions.k _protocol_members): an input iterator that owns the
    /// generator `G` and resumes it once per step, and the sentinel
    /// `end()` returns. Generic over `G`, so it names nothing the TU may
    /// not have declared yet; `D` (the generator yields the element's
    /// address) picks `**current()` over `*current()`, as a Kairo `for x`
    /// reads it. With the push-form helpers: a record with an `op in`
    /// declares a generator.
    priv fn _gen_iter_helper(self) {
        var gi = LowerTargets::gen_iter()
        var ge = "::" + LowerTargets::gen_end()
        self._cg->out()->spell(
            self._tu_at(),
            "struct " + LowerTargets::gen_end() + " {};",
        )

        self._cg->out()->brk()
        self._gen_iter_form(
            "template <class G, bool D> struct " + gi,
            "__type_pack_element<D, __y, __remove_pointer(__y)>",
            "if constexpr (D) { return **__g.current(); } else { return *__g.current(); }",
        )

        // a void form's generator of `*T` yields `void*`, which names no object
        if self._spell->any_void_form() {
            var p = "__remove_pointer(__remove_pointer(decltype(static_cast<G*>(nullptr)->current())))"
            var u = Speller::unit_spelling()
            self._gen_iter_form(
                "template <class G> requires (__is_void(" + p + ")) struct " + gi + "<G, true>",
                "__type_pack_element<__is_const(__remove_pointer(__y)), " + u + ", const " + u + ">",
                "return *static_cast<__e*>(*__g.current());",
            )
        }
    }

    /// The mark of a library with a crash handler (LowerTargets::
    /// library_handler_mark), under a guard of its own: the header of a library
    /// without one may come first in the file and take the helpers' guard.
    priv fn _library_handler_mark(self) {
        var guard = LowerTargets::library_handler_guard()
        self._cg->out()->directive(self._tu_at(), "#ifndef " + guard)
        self._cg->out()->directive(self._tu_at(), "#define " + guard)
        self._cg->out()->spell(
            self._tu_at(),
            "extern \"C\" [[gnu::used, gnu::visibility(\"hidden\")]] inline void " + LowerTargets::library_handler_mark() + "() noexcept {}",
        )

        self._cg->out()->brk()
        self._cg->out()->directive(self._tu_at(), "#endif")
    }

    /// _gen_iter_helper's iterator under `head`: `elem` its element's type,
    /// `read` the body that reads one.
    priv fn _gen_iter_form(self, const head: string, const elem: string, const read: string) {
        var gi = LowerTargets::gen_iter()
        var ge = "::" + LowerTargets::gen_end()
        var t  = head.copy() + " { "
        t += "using __y = __remove_pointer(decltype(static_cast<G*>(nullptr)->current())); "
        t += "using __e = " + elem + "; "
        t += "using value_type = __remove_cv(__e); using reference = __e&; "
        t += "using difference_type = decltype(static_cast<char*>(nullptr) - static_cast<char*>(nullptr)); "
        t += "mutable G __g; bool __live; "
        t += "explicit " + gi + "(G&& g) noexcept : __g(static_cast<G&&>(g)), __live(__g.resume()) {} "
        t += "reference operator*() const noexcept { " + read + " } "
        t += gi.copy() + "& operator++() noexcept { __live = __g.resume(); return *this; } "
        t += "void operator++(int) noexcept { __live = __g.resume(); } "
        t += "friend bool operator==(const " + gi + "& i, " + ge + ") noexcept { return !i.__live; } "
        t += "friend bool operator!=(const " + gi + "& i, " + ge + ") noexcept { return i.__live; } };"
        self._cg->out()->spell(self._tu_at(), t)
        self._cg->out()->brk()
    }

    prot fn _cxx_vis(self, d: *Decl?) -> u8 {
        var v = self._spell->written_vis(d)
        if d == &null || d->is_implicit || v != vis_none() {
            return v
        }

        if default_visibility_of(d) == VisibilityKind::Public || is_operator_fn(d) {
            return v
        }

        return if (self._plan->mode() != PlanMode::Preamble) => (vis_priv()) else => v
    }

    prot fn _is_ctor(self, m: *Declarations::FunctionDecl, owner: *Decl) -> bool {
        return self._spell->is_ctor_of(m, owner)
    }
}
