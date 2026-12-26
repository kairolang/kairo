/// --- The Kairo Project ------------------------ Codegen/Spell/Spell.k --- ///
///
/// The ONE C++ speller: canonical type -> text, decl -> qualified
/// name, decl -> namespace path. Both emitters call it; there is
/// no second copy anywhere, because two spellers drift and the
/// drift is a silent link error.
///
///   \par Where its parts are
///     This file holds the class: its fields, construction and the namespace
///     tops every TU shares (NsTops). Its methods are `extend Speller`
///     blocks, one file per concern, reaching the fields as `prot`
///     (Codegen/module.k makes Codegen/ one module). Every emitter, and code
///     outside Codegen/, calls methods of every part, so this file re-exports
///     the parts (`pub import`): importing Spell.k brings all of it.
///       Facts.k             visibility, widths, homes, attributes, linkage
///       Operators.k         operator names, place operators, return types
///       Scopes.k            leaf and qualified names, namespaces
///       Types.k             types, values, signatures, dependent names
///       Constraints.k       witnesses, requires clauses, asserts, heads
///       Records.k           specializations and record spellings
///       CPass.k             how a record crosses a C call
///
///   \par Everything is derived, nothing is stored per use
///     A decl's namespace is its semantic DeclContext chain: `module X`
///     names on the way up, then the owning TU's module_base at the root
///     (Compiler/Spec/Imports.md invariant 9). An alias never appears
///         (invariant 10).
///
///   \par Input is CANONICAL
///     type() reads `t->canonical` and refuses a null one. A syntax node
///     with no canonical reaching codegen is a sema gate failure.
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

ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "vector"

import AST::Context::InstantiationRegistry::InstanceEntry
import AST::LangItems::entry_point_name
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::Declarations
import Codegen::CodegenContext::CodegenContext
import Codegen::CodegenICE::codegen_ice
pub import Codegen::Spell::CPass
pub import Codegen::Spell::Constraints
pub import Codegen::Spell::Facts
pub import Codegen::Spell::Operators
pub import Codegen::Spell::Records
pub import Codegen::Spell::Scopes
pub import Codegen::Spell::Types
pub import Codegen::Spell::VoidParams
import Codegen::Spell::VoidParams::{
    VoidForm,
    VoidParamUse,
}
import Location::SourceRange::SourceRange
import Support::NullAddr::unset_ptr

/// VisibilityKind enumerator values (AST/Mixin/Annotation.k): None,
/// Private, Protected, Public, Internal. Read through vis_of() and nowhere
/// else. InheritEdge's comment gives 0 none / pub / prot / priv, which is
/// not this enum's order.
pub eval fn vis_none() -> u8 {
    return VisibilityKind::None as u8
}

pub eval fn vis_priv() -> u8 {
    return VisibilityKind::Private as u8
}

pub eval fn vis_prot() -> u8 {
    return VisibilityKind::Protected as u8
}

pub eval fn vis_pub()  -> u8 {
    return VisibilityKind::Public as u8
}

pub eval fn vis_internal() -> u8 {
    return VisibilityKind::Internal as u8
}

/// # Top-level namespace spellings
///
/// A module's FIRST namespace segment sits at C++ global scope, where the
/// TU also holds whatever its headers declare there (`::malloc`, `::exit`)
/// and the program's `int main`. `namespace malloc {` beside `void
/// *malloc(size_t)` is "redefinition of 'malloc' as different kind of
/// symbol". Such a segment is renamed by ONE fixed rule, the same shape the
/// keyword rule in cxx_segment already has: append `_` (`malloc` ->
/// `malloc_`), and keep appending while the result is still taken
/// (`malloc__`). Taken means: an entry-point name (is_entry_point_name), a
/// non-namespace global some header of the build declares (a namespace is
/// only reopened, never a clash), or another module's own top segment.
/// Only the C++ spelling moves; Kairo source still writes `main::x`
/// (Compiler/Spec/Codegen.md, Top-level namespace collisions).
///
/// Decided ONCE per build, on the driver thread at the header join
/// (FrontendAction::_sema -> decide_tops), from the build's header sets,
/// before any stand-in or TU is spelled; recorded here so that every TU,
/// every Speller (TypeExport's sink-less ones too) and every later input of
/// the same run read the same answer: a name that differed between two
/// TUs would be a link error. A segment decided once is never re-decided.
/// Process-wide because a kairo/kcc process is one build.
///
/// is_entry_point_name: the names an emitted TU may hold at global scope
/// besides its headers' declarations: the program's entry point and every
/// other platform's (Windows' wide, GUI and DLL entries; the ELF
/// `_start`). Fixed, not asked of clang: `int main` is the TU's own
/// definition, so no header declares it, and the others must not depend on
/// which target a module happened to be built for.
pub fn is_entry_point_name(const s: string) -> bool {
    return s == entry_point_name()
        || s == "wmain"
        || s == "WinMain"
        || s == "wWinMain"
        || s == "DllMain"
        || s == "_start"
}

class NsTops {
    priv var _mu: kairo::std::Mutex
    /// _from.size(): read without the lock, so a build with no renames (the
    /// common case) never takes it on the hot path (_ns_from runs per name).
    priv var _n:       kairo::std::Atomic<u32> = kairo::std::Atomic<u32>(0)
    priv var _from:    [string] ///< renamed top segments, as cxx_segment spells them.
    priv var _to:      [string] ///< parallel: their C++ spelling.
    priv var _decided: [string] ///< every segment decided, renamed or not.

    fn NsTops(self) { }

    /// `s`'s C++ spelling: the recorded one, else the entry-point rule
    /// alone (no build decided it: a tool's bare parse, or a TU outside the
    /// graph), which is also what the build's decision gives such a name
    /// whenever no header claims its `_` forms.
    fn spelling(self, const s: string) -> string {
        if self._n.load() != 0 {
            var lock = kairo::std::LockGuard(self._mu)
            for var i: usize = 0; i < self._from.size(); ++i {
                if self._from[i] == s {
                    return self._to[i].copy()
                }
            }
        }

        if !is_entry_point_name(s) {
            return s.copy()
        }

        var c = s.copy() + "_"
        while is_entry_point_name(c) {
            c += "_"
        }

        return c
    }

    /// The Kairo top segment whose C++ spelling is `c` (identity if none).
    fn kairo_of(self, const c: string) -> string {
        if self._n.load() != 0 {
            var lock = kairo::std::LockGuard(self._mu)
            for var i: usize = 0; i < self._to.size(); ++i {
                if self._to[i] == c {
                    return self._from[i].copy()
                }
            }
        }

        return c.copy()
    }

    fn decided(self, const s: string) -> bool {
        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < self._decided.size(); ++i {
            if self._decided[i] == s {
                return true
            }
        }

        return false
    }

    /// `c` is already some OTHER segment's renamed spelling.
    fn is_target(self, const c: string) -> bool {
        var lock = kairo::std::LockGuard(self._mu)
        for var i: usize = 0; i < self._to.size(); ++i {
            if self._to[i] == c {
                return true
            }
        }

        return false
    }

    fn record(self, const s: string, const c: string) {
        var lock = kairo::std::LockGuard(self._mu)
        self._decided.push(s.copy())
        if c == s {
            return
        }

        self._from.push(s.copy())
        self._to.push(c.copy())
        self._n.store((self._from.size() as u32))
    }
}

/// The one instance (see NsTops).
var _ns_tops: NsTops = NsTops()

pub class Speller {
    prot var _cg: *CodegenContext = unset_ptr<CodegenContext>()

    /// While EmitWitness spells a witness member: the interface whose bare
    /// `Self` (an argument-less record of it) is spelled `self_spelling`:
    /// `__kairo_Self` in the primary, the conformer in a specialization.
    /// Null everywhere else, where an interface type is still an ICE.
    pub var self_iface: *Decl? = null
    /// While EmitWitness writes a CONCEPT: the witness an associated type
    /// over Self is a member of, spelled (`::ns::I_witness<__kairo_Self>`).
    /// Empty inside a specialization, whose own `using Node = ...;` the
    /// bare name finds.
    pub var assoc_self_qual: string = ""
    pub var self_spelling:   string = ""
    /// While EmitWitness writes a requirement's head inside a witness
    /// specialization: the interface instance's arguments, which a clause
    /// of the requirement that names the interface's own parameters is
    /// spelled over (`requires __builtin_is_same<J::Item, T>()` at
    /// `FromIterator<i64>` reads `T` as `i64`; the specialization declares
    /// no `T`). Null everywhere else: a clause is spelled as written.
    pub var pred_subst: *InstanceEntry? = null
    /// While InterfaceEmitter writes a pack-expanded variant's payload struct
    /// (a template over one element): the enum's pack parameter, which
    /// spells there as that element, LowerTargets::adt_pack_elem(). Null
    /// everywhere else.
    pub var pack_alias: *Declarations::GenericParamDecl? = null
    /// The type packs whose `for x in xs` bodies EmitIR has open, innermost
    /// last, with each one's binding name: in there the pack's type is one
    /// element's, `__remove_cvref(decltype(x))` (pack_elem).
    pub var pe_gp:   [*Type]
    pub var pe_name: [string]
    /// Each one's binding, null for `_`: `typeof x` names one loop's element
    /// where two loops over one pack are open (_cmp_side).
    pub var pe_var: [*Decl?]
    /// While InterfaceEmitter writes the payload structs of an ADT whose
    /// layout holds a `void` argument as an empty struct (EnumDecl::
    /// adt_void_unit, the Panic lang item): that enum, whose own non-pack
    /// parameters spell as `::__kairo_nv<T>` there. Null everywhere else.
    pub var void_unit_owner: *Decl? = null
    /// While InterfaceEmitter writes an EnumDecl::adt_zst_spec ADT's
    /// zero-sized specialization: that enum, whose payload members are
    /// `__kairo_zs` stores there, read through `.get()` (field_ref).
    pub var zst_store_owner: *Decl? = null
    /// While set (EmitPlan's instance key): `usize` / `isize` spell
    /// as the fixed-width builtin they ARE in C++ on this target
    /// (size_fold), so two Kairo instances that are one C++ entity spell
    /// alike. sizes_folded counts the spellings that changed. Never set
    /// while emitting: the emitted spelling stays `decltype(sizeof(0))`,
    /// which is right on every target.
    /// A local's declarator is being spelled (EmitIR::_var_decl): a record
    /// that C++ would refuse to name here is written `auto` instead.
    pub var auto_hidden: bool = false
    /// A header is spelled: `[[no_unique_address]]` is the macro the
    /// header's helpers define for whichever C++ compiler includes it
    /// (Scopes.k, nua).
    pub var nua_macro:    bool = false
    pub var fold_sizes:   bool = false
    pub var sizes_folded: u32  = 0
    /// While set, the template parameters of this decl are spelled
    /// `__kairo_ft<i>` (LowerTargets::friend_tparam), head, signature and
    /// requires-clause alike: a friend declaration of a generic function or
    /// record inside a class template must not redeclare the class's own
    /// parameter names ([temp.local]/6), and a redeclaration's parameters
    /// may be named anything (InterfaceEmitter::_friends).
    pub var rename_tparams: *Decl? = null
    /// rename_tparams's parameters (template_params), filled on first use:
    /// a parameter is matched by entity, so a default-argument thunk spelling
    /// its function's parameters is renamed with them.
    prot var _renamed:     [*Declarations::GenericParamDecl]
    prot var _renamed_for: *Decl?                            = null
    /// While set (EmitPlan::dump): a top namespace segment is spelled as
    /// the Kairo module names it, not as its renamed C++ form (NsTops),
    /// so a dump shows `::main::f` for the module the source calls `main`.
    /// Never set while emitting.
    pub var kairo_top: bool = false
    /// While set (EmitCXXHeader's declarations): a lane vector is spelled as
    /// the GNU vector type itself, `float __attribute__((vector_size(16)))`,
    /// so a C++ includer sees no alias name in a signature. Never set for a
    /// body: `T{}` needs a type name there.
    pub var inline_lanes: bool = false
    /// module_segments' answers, by TU: every qualified name asks for its
    /// TU's, and each answer reads the symbol table under its lock.
    prot var _segs_of: llvm::DenseMap<u64, u32>
    prot var _segs:    [[string]]
    /// void_param_holds' answers, by declaration and parameter: 1 while it
    /// is worked out, 2 no, 3 yes.
    prot var _void_holds: llvm::DenseMap<u64, u8>
    prot var _void_cycle: bool                    = false
    prot var _void_depth: u32                     = 0
    /// How each generic scanned uses a parameter (_void_use_of), and where
    /// in the list the answer for a declaration and parameter is.
    prot var _void_use_at: llvm::DenseMap<u64, u32>
    prot var _void_uses:   [VoidParamUse]
    /// The generics with void forms (void_form_bits), and the void forms
    /// being spelled (each_form).
    prot var _void_forms:  llvm::DenseMap<u64, u64>
    prot var _void_filled: bool                     = false
    prot var _void_open:   [VoidForm]
    /// While set, a type parameter's pointee is spelled as in the first
    /// form: for a name every form shares.
    pub var void_names_off: bool = false
    /// While an arm of a field's choice is spelled (EmitIR::_field_choice): the
    /// type the arms are chosen by. A generic's arguments are then spelled over it
    /// (args_str), so what the arm names is each instance's to form: C++ checks an
    /// arm that names no parameter where the body is defined, taken or not.
    pub var arm_of: string = ""

    fn Speller(self) { }

    pub fn Speller(self, cg: *CodegenContext) {
        self._cg = cg
    }

    /// ICE naming the Kairo source at `at` (CodegenICE). A canonical type
    /// carries no range; pass the written node or the owning decl's.
    prot fn _ice(self, at: SourceRange, const msg: string) {
        codegen_ice(self._cg->ctx, at, msg)
    }
}
