/// --- The Kairo Project ----------------------- AST/Mixin/FFILinkage.k --- ///
///
///   CRTP mixin for declarations that may carry foreign-language linkage.
///
///   Two populations derive this: Kairo-authored decls the parser stamped
///   from an `ffi "c"/"c++"` prefix (linkage only), and decls IMPORTED from a
///   C++ header by Sema/Foreign (linkage + everything sema needs that has no
///   Kairo spelling). `is_imported()` tells them apart. Every field past the
///   linkage triple is null/zero on a Kairo-authored decl.
///
///   Nothing here is read by name resolution or the typer through a special
///   path: an imported decl is an ordinary Decl with its slots pre-filled.
///   These fields serve EmitIR (spellings), ClassLifecycle and
///   EnumLayoutLowering (an imported record's layout and triviality),
///   ConformanceChecking (concept bounds), OverloadResolution (C varargs,
///   `explicit`) and M2 (the live clang decl).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// -------------------------------------------------------------------- ///

ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import Location::SourceRange::SourceRange
import Token::Token::Token

pub enum LinkageKind derives u8 {
    None = 0, ///< No FFI linkage. Default Kairo linkage.
    C,        ///< ffi "c", no mangling.
    Cpp,      ///< ffi "c++", Itanium/MSVC mangling.
}

/// Layout facts clang computed for a complete, non-dependent record. Filled
/// by DeclImport from ASTContext::getASTRecordLayout; read by
/// ClassLifecycle (polymorphism and triviality of an imported record) and
/// EnumLayoutLowering (its size and alignment).
pub class ForeignLayout {
    pub var known:              bool = false ///< false: dependent or incomplete; nothing below is valid.
    pub var size_bytes:         u64  = 0
    pub var align_bytes:        u64  = 0
    pub var has_vfptr:          bool = false
    pub var polymorphic:        bool = false
    pub var abstract_:          bool = false
    pub var trivially_copyable: bool = false
    /// Every copy, move and assignment of one object from another of its
    /// type is the trivial one, by clang's own overload resolution: a
    /// trivially copyable class may still have a constructor or `operator=`
    /// template that takes an lvalue or an rvalue of it before the trivial
    /// member does. True for a C record; false when no clang Sema could be
    /// asked about a class with such a template.
    pub var plain_transfer:       bool = false
    pub var trivial_dtor:         bool = false
    pub var trivial_default_ctor: bool = false
    /// Certainly not default-constructible: clang's default-constructor
    /// lookup finds none, an ambiguous one, a deleted one or a non-public
    /// one, aggregates included. False when no clang Sema could be asked.
    pub var no_default_ctor: bool = false
    /// `T t = {};` is well-formed: clang's copy-list-initialization from
    /// an empty list. An aggregate copy-list-initializes every member (an
    /// array every element) from `{}`, so a member whose chosen default
    /// constructor is explicit refuses it where `T t;` is fine, and one with
    /// a const number takes it where `T t;` does not. True for a
    /// C record; false when no clang Sema could be asked.
    pub var empty_list_init: bool = false
    /// Not assignable even from a derived class: clang's lookup finds no
    /// copy assignment (`const T&`) and no move assignment that is not
    /// missing, deleted (`std::mutex`, a const or reference member) or
    /// private. A derived class's `op =` may call a protected one. False
    /// when no clang Sema could be asked.
    pub var no_assign: bool = false
    /// Not assignable by `a = b` or as a field: no_assign, or the only
    /// usable copy and move assignments are protected.
    pub var no_public_assign: bool = false
    /// Cannot be copied or moved even from a derived class: clang's copy
    /// (from a const lvalue) or move (from an rvalue, which falls back to
    /// the copy) construction picks none, a deleted one or a private one.
    /// A derived class's transfers may call a protected one. False when no
    /// clang Sema could be asked.
    pub var no_copy: bool = false
    pub var no_move: bool = false
    /// The one picked exists and is not deleted but is private or
    /// protected: callable from no Kairo code that holds the value (a
    /// derived class's may still call a protected one).
    pub var hidden_copy: bool = false
    pub var hidden_move: bool = false
    /// Cannot be destroyed even from a derived class: clang's destructor
    /// lookup finds none, a deleted one (`~T() = delete`, or an implicit
    /// one a member deletes) or a private one. A derived class's
    /// destructor may call a protected one. False when no clang Sema could
    /// be asked.
    pub var no_dtor: bool = false
    /// As hidden_copy, for the destructor.
    pub var hidden_dtor: bool = false
    /// Passed and returned as its bytes under the Itanium C++ ABI: no copy
    /// constructor, move constructor or destructor that is non-trivial for
    /// calls, which a `trivial_abi` record has with a destructor. The same
    /// answer on every target, the Microsoft ABI ones included.
    pub var trivial_for_calls: bool = false
    pub fn ForeignLayout(self) { }
    @move fn ForeignLayout(self, other: Self) = default
}

/// CRTP mixin: Decl nodes derive FFILinkage::<SelfType>. Its strings make
/// every node that mixes it in own heap memory: that node derives
/// HeapOwner itself (Memory/ArenaCleanups.k says why not here).
pub class <T> FFILinkage {
    @move
    fn FFILinkage(self, other: Self) = default
    fn FFILinkage(self) = default
    pub var ffi_linkage:        LinkageKind = LinkageKind::None
    pub var _ffi_linkage_range: SourceRange = SourceRange::invalid()
    pub var _ffi_lang_token:    Token ///< the string literal token ("c"/"c++")

    /// # Imported-from-clang facts (null/zero on Kairo-authored decls)

    /// The clang decl this was imported from, in the owning HeaderSet's
    /// ASTContext. Valid only until HeaderSetCache::release_all, which does
    /// not null it: only Sema and the passes that end before that may read it.
    /// Typed *void: this mixin cannot name clang.
    pub var clang_decl: unsafe *void = &null
    /// Unified Symbol Resolution string. Stable across clang instances: the
    /// phase-B differential check and mangling re-find the decl by this.
    pub var usr: string = ""
    /// Fully qualified C++ spelling of the entity (`::std::vector`), what
    /// EmitIR writes. For a function this is the callee spelling; the
    /// per-parameter spellings live in `cxx_param_spellings`.
    pub var cxx_spelling: string = ""
    /// The HeaderSet that owns `clang_decl`. Typed *void for the same reason.
    pub var origin_set: unsafe *void = &null
    /// Kairo fid of the header this decl was imported from.
    pub var origin_fid: u32 = 0
    /// A header's record whose definition the import found, in whichever
    /// header of the build has it: `class basic_string;` in `<iosfwd>` alone
    /// leaves it false. A template pattern has no layout (`known` is false
    /// for it), so this is the one fact that says the record is more than a
    /// forward declaration. Written by DeclImport's define step.
    pub var ffi_defined: bool = false

    // Functions.
    pub var cxx_param_spellings: FrozenList<string> ///< clang's spelling per param (incl. `self`? no: value params only), for resolved-call casts.
    pub var cxx_return_spelling: string             = ""
    pub var ffi_c_variadic:      bool               = false ///< C `...` after the last declared parameter.
    pub var ffi_explicit:        bool               = false ///< `explicit` ctor / conversion.
    pub var ffi_noexcept:        bool               = false
    /// ForeignInstantiate::decl_c_unspecified as the import found it, for
    /// EmitIR, which runs after `clang_decl` is gone.
    pub var ffi_c_unspecified: bool = false
    /// A Kairo definition of a function a header declares with C linkage and no
    /// exception specification: the header's declaration is nounwind, so the
    /// definition terminates a C++ exception at its own frame (EmitIR) rather
    /// than leave it undefined. Writer: RedeclMerge (an `ffi "c"` fn),
    /// StmtTyping::_stamp_no_unwind (an out-of-line one).
    pub var ffi_header_twin:   bool = false
    pub var ffi_deleted:       bool = false ///< `= delete` as written in the header; a member C++ deleted (a defaulted or implicit one it could not generate) is FnBodyKind::Delete without it.
    pub var ffi_constexpr:     bool = false ///< a `constexpr` / `consteval` function, or a `constexpr` variable: a compile-time value to an eval context, which C++ computes.
    pub var ffi_first_use:     bool = false ///< a `thread_local` whose initializer clang saw and found no constant: its first use in each thread runs code.
    pub var ffi_virtual:       bool = false
    pub var ffi_pure_virtual:  bool = false
    pub var ffi_static_member: bool = false ///< static member function (no receiver).
    pub var ffi_ref_qualifier: u8   = 0 ///< 0 none, 1 `&`, 2 `&&`.
    pub var ffi_conversion_op: bool = false ///< `operator T()`; the target is the return type.
    /// The import found no enable_if attribute. Final: the attribute is part
    /// of a C++ function's signature, so no redeclaration adds one. False
    /// says nothing (ForeignInstantiate::decl_enable_if asks clang).
    pub var ffi_no_enable_if: bool = false
    /// Kairo spells the return as another C type of its width (TypeImport::
    /// spelled_otherwise): `unsigned long long` where u64 is `unsigned long`,
    /// a pointer to one, a function pointer over one. EmitIR casts the result
    /// where a Kairo-spelled pointer is wanted.
    pub var cxx_alias_return: bool = false
    /// The header's type of this variable or field, or of this function's
    /// result, is a pointer to a `noexcept` function (TypeImport::
    /// is_noexcept_fn). Its Kairo type is a plain `unsafe fn`
    pub var cxx_noexcept_value: bool = false

    // Records.
    pub var layout:       ForeignLayout
    pub var ffi_is_union: bool          = false
    pub var ffi_is_final: bool          = false
    /// Declared in an `extern "C"` context: a C header's record, whose function
    /// pointers are C's. Written when the record is made (DeclImport), since
    /// EmitIR reads it after `clang_decl` is gone.
    pub var ffi_c_record: bool = false
    /// `struct` / `class` / `union` / `enum` when this tag's name is HIDDEN
    /// by an ordinary name in its scope (`struct timezone` beside `extern
    /// long timezone`, C++ [basic.scope.hiding]); "" otherwise. C++ then
    /// reaches the type only through an elaborated specifier, so Speller
    /// writes `struct ::timezone` wherever it spells the type. Set by
    /// DeclImport, monotonic across header sets: once any set saw the name
    /// hidden, the elaborated spelling is the only one valid in every TU.
    pub var ffi_tag_keyword: string = ""
    /// On a Kairo-written bodiless `ffi "c" struct timezone` (or class /
    /// union): the imported tag it names, so the forward declaration IS the
    /// header's entity rather than a new Kairo type. NameLookup::
    /// representative answers with it, which makes every canonical type
    /// built from the forward declaration the header's. One writer: I
    /// (ImportResolution::_bind_ffi_forwards). Null when no header tag of
    /// that name is in the TU's ffi closure. Typed *void: this mixin cannot
    /// name Decl (DeclFacts casts).
    pub var ffi_tag_target: unsafe *void = &null

    // Enums.
    pub var ffi_scoped_enum: bool = false

    // Interfaces.
    pub var is_cxx_concept: bool = false ///< an InterfaceDecl standing for a C++ concept: constraint-only bound, no surface.

    /// # Queries

    pub fn has_ffi_linkage(const self) -> bool {
        return self.ffi_linkage != LinkageKind::None
    }

    pub fn is_ffi_c(const self) -> bool {
        return self.ffi_linkage == LinkageKind::C
    }

    pub fn is_ffi_cpp(const self) -> bool {
        return self.ffi_linkage == LinkageKind::Cpp
    }

    pub fn is_imported(const self) -> bool {
        return self.usr.size() > 0
    }

    fn ffi_linkage_range(const self) -> SourceRange {
        return self._ffi_linkage_range
    }

    fn ffi_lang_token(const self) -> Token {
        return self._ffi_lang_token
    }

    /// # Mutation

    pub fn set_ffi_linkage(self, kind: LinkageKind, lang_tok: Token, range: SourceRange) {
        self.ffi_linkage        = kind
        self._ffi_lang_token    = lang_tok
        self._ffi_linkage_range = range
    }

    /// The import stamp. Linkage is always Cpp for an imported decl (a C
    /// header parsed by clang in C++ mode is C++ to us; `extern "C"` is a
    /// mangling fact EmitIR reads off `cxx_spelling`, not a Kairo linkage).
    fn set_imported(self,
                    clang_decl:     unsafe *void,
                    const usr:      string,
                    const spelling: string,
                    origin_set:     unsafe *void,
                    origin_fid:     u32) {
        self.ffi_linkage  = LinkageKind::Cpp
        self.clang_decl   = clang_decl
        self.usr          = usr.copy()
        self.cxx_spelling = spelling.copy()
        self.origin_set   = origin_set
        self.origin_fid   = origin_fid
    }

    fn clear_ffi_linkage(self) {
        self.ffi_linkage        = LinkageKind::None
        self._ffi_linkage_range = SourceRange::invalid()
    }
}
