/// --- The Kairo Project ------------------------------ AST/LangItems.k --- ///
///
/// Names the compiler knows that are not in the user's source.
/// Two kinds, one bucket test:
///
///            could a user declare it in Kairo?
///              yes -> a LANG ITEM: a real decl in the builtins module,
///                     found by lookup, spelled by Speller like any decl.
///              no  -> a LOWER TARGET: a fragment of the C++ name of
///                     something the USER declared (`__kairo_contains` is
///                     the member name of their `op in`), invented here.
///
///   \par Lang items
///     Ordinary decls that arrive through ordinary imports and sit in
///     ordinary tables; sema needs a direct handle for desugaring. Their
///     names are NEVER special-cased in lookup. The primitive value types
///     are not here: `i32` lexes as a keyword token and is a BuiltinType
///     singleton resolved by token kind (CanonicalNodes.k).
///
///     Runtime types and functions a lowering needs (`Optional<T>` for `T?`,
///     `pow` for `^^` on primitives, the panic entry points) are lang items
///     too: declared in builtins, ffi-backed where the body is C++, and the
///     C++ spelling is DERIVED from the declaration. No lowering carries a
///     `::kairo::rt::...` string.
///
///   \par Lower targets
///     Not user-writable: the `__kairo_` prefix is reserved (CxxNameCheck
///     rejects it in user identifiers). One writer per entry, named. The
///     C++ and clang entities the emitted text USES without declaring
///     (`__builtin_trap`, `::std::exception`, `<new>`) are rows here too:
///     no lowering or emitter carries a copy of a C++ name.
///
///   \par Words the user writes
///     A third kind sits between the two: a spelling the USER writes that
///     the compiler gives a meaning by text: the `@copy` attribute
///     (LangAttrs), the `label!` intrinsic (LangIntrinsics), a file-scope
///     `fn main` (entry_point_name). Nothing declares them and nothing
///     invents them; the parser or sema matches them, and every matcher
///     and every message reads the one row.
///
///   Layer: AST leaf. Imports Base and CanonicalNodes only; imported by Sema
///       and Codegen.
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
ffi "c++" import "vector"

import API::LinkABI::{
    CALL_CONV_PRESERVE_ALL,
    CALL_CONV_PRESERVE_MOST,
    CALL_CONV_PRESERVE_NONE,
    abi_note_section_name,
    alloc_set_macro_legacy_name,
    alloc_set_macro_name,
    call_conv_word,
    oom_set_macro_name,
}
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::BuiltinKind
import AST::OperatorFacts::operator_table

/// The lang items. One row per decl a lowering needs a handle to.
pub enum WellKnownType derives u8 {
    Future = 0, ///< spawn foo() desugar type: Future<T>.
    Range, ///< 1..2 | 1..=2 desugar type: Range(a, b, t/f).
    Yield, ///< yield T desugar target: Yield<T>.
    Ordering, ///< <=> builtin value type: Ordering::Less | Equal | Greater.
    Null, ///< T? lowering target: Null<T> (NullableTypeLowering).
    NullT, ///< `null`'s type: null_t, whose constant C++ spells `null`.
    Panic, ///< fn () panic -> T result type: `enum <T, ...E> Panic` (Compiler/Spec/Panic.md#the-result-type).

    String,  ///< ""     library type: string.
    Vector,  ///< [T]    library type: vector.
    Slice,   ///< [T;]   library type: slice.
    Array,   ///< [T; N] library type: array.
    HashMap, ///< {K: V} library type: hashmap.
    HashSet, ///< {T}    library type: hashset.

    ImmBigInt,   ///< 3.0e+100 library type: ImmBigInt.
    ImmBigFloat, ///< 1.2e+100 library type: ImmBigFloat.

    PanicRaise, ///< PanicLowering: raise entry point.
    PanicCatch, ///< PanicLowering: catch entry point.
    AssertFail, ///< PanicLowering: `assert` failure entry point.

    Pow, ///< `^^` on primitives: `fn <B, E> pow(base: B, exp: E) -> B`.

    FmtBuf, ///< f-string: the builder every f-string lowers onto.
    Byte,   ///< `byte`'s C++ spelling: `enum class Byte : unsigned char`.

    RangeFrom, ///< `a..` / `..` as a subscript index: RangeFrom<T>{ begin }.
    RangeTo,   ///< `..b` / `..=b` as a subscript index: RangeTo<T>{ end, inclusive }.

    UnwrapFailed, ///< `unwrap!(x)` on null: `fn unwrap_failed(msg, len) -> !` (CoalesceLowering).
    NicheOf, ///< `__builtin_niche_of<T>()`: EnumLayoutLowering answers each call with niche_of(T).
    TypeIdOf, ///< `__builtin_type_id<T>()`: T's panic type id (Compiler/Spec/Panic.md#canonical-sets), answered like NicheOf.
    PanicSiteOf, ///< `__builtin_panic_site()`: the call's panic site id (Compiler/Spec/Panic.md#site-ids), registered in the TU's site table.
    CChar, ///< `type __builtin_c_char`: the alias TypeResolve gives BuiltinKind::CChar (C's `char`); std spells it std::c_char.
    // Kairo-only type queries: C++ cannot tell these cases apart (a safe and
    // an unsafe pointer are both `T*`; a class, a struct and an ADT are all
    // C++ structs), so EnumLayoutLowering answers each call for a concrete T
    // and a dependent T is an error, as for NicheOf.
    IsSafePointer,   ///< `__builtin_is_safe_pointer<T>()`
    IsUnsafePointer, ///< `__builtin_is_unsafe_pointer<T>()`
    IsNullable,      ///< `__builtin_is_nullable<T>()`
    IsAdtEnum,       ///< `__builtin_is_adt_enum<T>()`
    IsClass,         ///< `__builtin_is_class<T>()`
    IsStruct,        ///< `__builtin_is_struct<T>()` (a tuple is not one)
    IsTuple,         ///< `__builtin_is_tuple<T>()`
    TupleArity,      ///< `__builtin_tuple_arity<T>()`: 0 for a non-tuple.
    /// `__builtin_expect(cond, expected)` (base/intrinsics.k): a call is
    /// clang's own builtin at the call site (FunctionDecl::lowers_to_expect),
    /// where the branch it guards can take the weight; behind a call the
    /// hint lands on the callee's return, and the branch keeps none.
    Expect,
    /// `__builtin_assume(cond)` (base/intrinsics.k), which `@assume(cond)`
    /// parses to: clang's builtin at the call site
    /// (FunctionDecl::lowers_to_assume), where it can inform the optimizer.
    Assume,
    /// `__builtin_unpredictable(cond)` (base/intrinsics.k): clang's builtin
    /// at the call site (FunctionDecl::lowers_to_unpredictable), the only
    /// place it keeps a branch on `cond` a conditional move; behind a call
    /// the hint is gone before the branch is formed.
    Unpredictable,
    /// `__builtin_is_trivially_copyable<T>()` / `..._destructible<T>()`
    /// (base/intrinsics.k): C++ answers them, but ConformanceChecking reads
    /// them as ClassLifecycle's facts to check a member `requires` at a call
    /// on a concrete instance.
    IsTriviallyCopyable,
    IsTriviallyDestructible,
    /// `__builtin_dynamic_size<T>(p)` / `__builtin_dynamic_align<T>(p)`
    /// (base/intrinsics.k): the size / alignment of the object p points at.
    /// EmitIR writes the body (FunctionDecl::dynamic_layout); a T that is
    /// polymorphic with no virtual destructor is ConformanceChecking's error.
    DynamicSize,
    DynamicAlign,
    /// `destroy<T>(p)` (base/alloc.k): what `@destroy` lowers to
    /// (AllocSugarDesugar). Bound from alloc.k's own TU, which the
    /// dependency scan adds to the graph of any file that writes the sugar,
    /// so the sugar needs no import and a user `destroy` in scope cannot
    /// capture it.
    Destroy,
    /// `interface Hash` (base/hash.k): what a `{K: V}` / `{T}` key conforms
    /// to. An imported C++ type meets its `hash` requirement through
    /// `std::hash<T>` with no Kairo code (ConformanceChecking::_native_implementation).
    Hash,
    /// `interface Copyable` (base/copy.k): `fn copy(const self) -> Self`. A
    /// COPY type with no `copy` of its own meets it through its copy
    /// constructor (ConformanceChecking::_is_copyable_slot), and `x.copy()`
    /// on one binds to the requirement (ChainBinding::_copyable_member). A
    /// builtin tree that does not declare it leaves the rule off.
    Copyable,
    /// `type __builtin_c_wchar` / `__builtin_c_char16` / `__builtin_c_char8`
    /// (base/c_char.k): the aliases TypeResolve gives BuiltinKind::CWChar /
    /// CChar16 / CChar8 (C++'s wchar_t / char16_t / char8_t), as CChar for
    /// `char`; std spells them std::c_wchar / c_char16 / c_char8.
    CWChar,
    CChar16,
    CChar8,
    /// `class F256` / `class F512` (num/f256_t.k, num/f512_t.k): what C++
    /// spells `f256` / `f512` (as Byte is `byte`'s spelling). Bound so every
    /// TU that uses the type declares the class (BuiltinType::lang_decl).
    F256,
    F512,
    /// `class F8E4M3` / `class F8E5M2` (num/Float8.k): what C++ spells
    /// `f8e4m3` / `f8e5m2`. Bound only in a TU that spells one, the
    /// file the preprocessor loads for it (_add_wide_floats).
    F8E4M3,
    F8E5M2,
    /// `fn sf_op` (num/softfloat.k): marks the file of the f256 / f512 engine,
    /// whose functions NameResolution makes constant-evaluable.
    SfOp,
    /// `fn crash_with(msg: string = "") -> !` (errors/crash.k): the callee
    /// the parser makes for `crash!`, `todo!` and `unreachable!`, and
    /// `fn __builtin_unreachable() -> !` (base/intrinsics.k), the one it
    /// makes for `unreachable_unchecked!`. Bound by kind
    /// (NamedIdentExpr::lang_head), so a user name in scope cannot capture
    /// the expansion.
    CrashWith,
    Unreachable,
    /// `type long`, `ulong`, `longlong`, `ulonglong` and `longdouble`
    /// (builtin/ctypes.k, re-exported by std::ctypes): the C types whose
    /// Kairo type or spelling follows the target. TypeResolve gives each
    /// alias the target's Kairo type for it (`long` is i32 where C's `long`
    /// is 32 bits), and a bodiless FFI function written with one is declared
    /// with that C type. Bound in builtin's TUs
    /// (NameResolution::fill_lang_items).
    CLong,
    CULong,
    CLongLong,
    CULongLong,
    CLongDouble,
    /// `class <T, ...E> PanicYield` (coro/generator.k): what a generator
    /// that may panic returns and a variable of it holds; the pack is its
    /// panic set (Compiler/Spec/Panic.md#generators).
    PanicYield,
    /// `struct ArraySizeError { have, need }`: what an array built from a
    /// value of another length raises (ArrayConvert).
    ArraySizeError,
    /// `fn <T impl Copyable> copy(x) -> T`: one element copied (ArrayConvert).
    CopyFn,
    /// `struct __builtin_unsafe_t` (module.k): the type of the parameter
    /// the backend form of an unsafe constructor with a safe twin takes
    /// last (FunctionDecl::unsafe_ctor_tag), and of the value every call
    /// of it passes there.
    UnsafeTag,
    /// `interface <T> Step` (base/range.k): what a range over a type that is
    /// not an integer steps through. ControlTyping::type_range takes such a
    /// bound only when it meets `Step<T>`, and the loop over it is the
    /// interface's `==` and `++` (IterLowering::_step).
    Step,
    /// `enum MemoryOrder` (base/intrinsics.k): what a method of an atomic
    /// takes, so `.Relaxed` names its variant there (CallTyping).
    MemoryOrder,
    /// `class <T, D> Atomic` (base/atomics.k): declares the methods an
    /// `atomic T` has (TypeUtil::atomic_view). No value has this type.
    Atomic,
    /// `interface Repr` and `interface ToString` (string.k): what an
    /// f-string hole asks a record for, in that order (FormatRule::conversion).
    Repr,
    ToString,

    COUNT, ///< keep last.
}

/// The lang item's NAME as the builtin root declares it: the ONE spelling.
/// `NameResolution::_bind_lang` looks this up, and every diagnostic that
/// names a missing item quotes it, so the two cannot drift: a message
/// naming an item the tree does not declare is worse than no message.
pub fn to_string(k: WellKnownType) -> string {
    match k {
        case WellKnownType::Future {
            return "Future"
        } case WellKnownType::Range {
            return "Range"
        } case WellKnownType::Yield {
            return "Yield"
        } case WellKnownType::Ordering {
            return "Ordering"
        } case WellKnownType::Null {
            return "Null"
        } case WellKnownType::NullT {
            return "null_t"
        } case WellKnownType::Panic {
            return "Panic"
        } case WellKnownType::String {
            return "string"
        } case WellKnownType::Vector {
            return "Vector"
        } case WellKnownType::Slice {
            return "Slice"
        } case WellKnownType::Array {
            return "Array"
        } case WellKnownType::HashMap {
            return "HashMap"
        } case WellKnownType::HashSet {
            return "HashSet"
        } case WellKnownType::ImmBigInt {
            return "ImmBigInt"
        } case WellKnownType::ImmBigFloat {
            return "ImmBigFloat"
        } case WellKnownType::PanicRaise {
            return "PanicRaise"
        } case WellKnownType::PanicCatch {
            return "PanicCatch"
        } case WellKnownType::AssertFail {
            return "AssertFail"
        } case WellKnownType::Pow {
            return "pow"
        } case WellKnownType::FmtBuf {
            return "FmtBuf"
        } case WellKnownType::Byte {
            return "Byte"
        } case WellKnownType::RangeFrom {
            return "RangeFrom"
        } case WellKnownType::RangeTo {
            return "RangeTo"
        } case WellKnownType::UnwrapFailed {
            return "unwrap_failed"
        } case WellKnownType::NicheOf {
            return "__builtin_niche_of"
        } case WellKnownType::TypeIdOf {
            return "__builtin_type_id"
        } case WellKnownType::PanicSiteOf {
            return "__builtin_panic_site"
        } case WellKnownType::CChar {
            return "__builtin_c_char"
        } case WellKnownType::IsSafePointer {
            return "__builtin_is_safe_pointer"
        } case WellKnownType::IsUnsafePointer {
            return "__builtin_is_unsafe_pointer"
        } case WellKnownType::IsNullable {
            return "__builtin_is_nullable"
        } case WellKnownType::IsAdtEnum {
            return "__builtin_is_adt_enum"
        } case WellKnownType::IsClass {
            return "__builtin_is_class"
        } case WellKnownType::IsStruct {
            return "__builtin_is_struct"
        } case WellKnownType::IsTuple {
            return "__builtin_is_tuple"
        } case WellKnownType::TupleArity {
            return "__builtin_tuple_arity"
        } case WellKnownType::Expect {
            return "__builtin_expect"
        } case WellKnownType::Assume {
            return "__builtin_assume"
        } case WellKnownType::Unpredictable {
            return "__builtin_unpredictable"
        } case WellKnownType::IsTriviallyCopyable {
            return "__builtin_is_trivially_copyable"
        } case WellKnownType::IsTriviallyDestructible {
            return "__builtin_is_trivially_destructible"
        } case WellKnownType::DynamicSize {
            return "__builtin_dynamic_size"
        } case WellKnownType::DynamicAlign {
            return "__builtin_dynamic_align"
        } case WellKnownType::Destroy {
            return "destroy"
        } case WellKnownType::Hash {
            return "Hash"
        } case WellKnownType::Copyable {
            return "Copyable"
        } case WellKnownType::CWChar {
            return "__builtin_c_wchar"
        } case WellKnownType::CChar16 {
            return "__builtin_c_char16"
        } case WellKnownType::CChar8 {
            return "__builtin_c_char8"
        } case WellKnownType::F256 {
            return "F256"
        } case WellKnownType::F512 {
            return "F512"
        } case WellKnownType::F8E4M3 {
            return "F8E4M3"
        } case WellKnownType::F8E5M2 {
            return "F8E5M2"
        } case WellKnownType::SfOp {
            return "sf_op"
        } case WellKnownType::CrashWith {
            return "crash_with"
        } case WellKnownType::Unreachable {
            return "__builtin_unreachable"
        } case WellKnownType::CLong {
            return "long"
        } case WellKnownType::CULong {
            return "ulong"
        } case WellKnownType::CLongLong {
            return "longlong"
        } case WellKnownType::CULongLong {
            return "ulonglong"
        } case WellKnownType::CLongDouble {
            return "longdouble"
        } case WellKnownType::PanicYield {
            return "PanicYield"
        } case WellKnownType::ArraySizeError {
            return "ArraySizeError"
        } case WellKnownType::CopyFn {
            return "copy"
        } case WellKnownType::UnsafeTag {
            return "__builtin_unsafe_t"
        } case WellKnownType::MemoryOrder {
            return "MemoryOrder"
        } case WellKnownType::Atomic {
            return "Atomic"
        } case WellKnownType::Step {
            return "Step"
        } case WellKnownType::Repr {
            return "Repr"
        } case WellKnownType::ToString {
            return "ToString"
        } case WellKnownType::COUNT {
            return "<count>"
        }
    }
}

/// The module roots the driver names, which no source file declares. The
/// builtin root is the prelude every TU imports and where the lang items
/// are bound from; std is NAMED `kairo::std` (its identity, and the C++
/// namespace it emits into, clear of C++'s own `std`) and SPELLED `std` in
/// source; `cxx` is the module ImportResolution mints over a bare ffi
/// import's headers, so C++'s `std` is reached as `cxx::std`. The resource
/// directory's `builtin/` and `std/` subdirectories share these words by
/// design but are layout, not names: the driver spells those itself.
pub fn builtin_root_name() -> string {
    return "builtin"
}

pub fn std_root_name() -> string {
    return "kairo::std"
}

pub fn std_root_spelling() -> string {
    return "std"
}

pub fn cxx_root_name() -> string {
    return "cxx"
}

/// `__builtin_is_declared<P>()`: whether the path P names a declaration in
/// the scope the call is written in. It has no declaration in Lib/builtin:
/// a library function's type argument is resolved before the call is, and
/// this one's may name nothing. Sema recognises the call by this spelling
/// and answers it before names are resolved (Sema/Expand/DeclaredQuery.k).
pub fn declared_query_name() -> string {
    return "__builtin_is_declared"
}

/// C++'s own `std`: the namespace a bare ffi import's headers declare, which
/// ImportResolution keeps out of the bare-name fold and rebinds as the one
/// member of cxx_root_name() (Compiler/Spec/Interop.md#ffi-imports). The same word as
/// std_root_spelling() and a different entity, so a different row.
pub fn cxx_std_name() -> string {
    return "std"
}

/// The program's entry point: a free function by this name at file scope
/// is the program's (Speller::is_main emits it as the global `int main`,
/// StmtTyping and ScriptRules hold it to that shape), and ScriptLowering
/// mints one around a script's top-level statements. The linker's default
/// entry SYMBOL (Config/Linker.k) is the C runtime's word for the same
/// function and is spelled there.
pub fn entry_point_name() -> string {
    return "main"
}

/// The raw entry of a UEFI program (Lib/os/include/uefi_main.c calls main for
/// a program that defines none): where a program that starts there is
/// checked, as one that starts at main is.
pub fn uefi_entry_name() -> string {
    return "efi_main"
}

/// Tuples exist up to this arity. Not a lang item: `(A, B)` is the record
/// `Tuple2<A, B>` that TupleRecords MINTS on first use (one per arity per
/// build, no source file behind it), and a written tuple wider than this
/// is rejected at the type (TypeParse, S055E). --cmax-tuple-arity may only
/// lower the cap: the arity is a u32 in every node that carries one, and
/// 128 is where a C++ struct of that many members stops being a type a
/// backend wants to see.
pub
const TUPLE_MAX_ARITY: usize = 128

/// The ONE spelling of a tuple record and its members, read by TupleRecords
/// when it mints the pattern and by every message or test note naming
/// one. Nothing else writes `Tuple2`, `T0` or `_0` as a literal: the names
/// are a C++-facing ABI (`Tuple2<int, double>` with `._0`), and changing
/// them is a change here and nowhere else.
pub fn tuple_record_name(arity: usize) -> string {
    return f"Tuple{arity}"
}

pub fn tuple_param_name(i: usize) -> string {
    return f"T{i}"
}

pub fn tuple_field_name(i: usize) -> string {
    return f"_{i}"
}

/// Members of lang items that the compiler finds BY NAME in the
/// item's own scope (Lib/builtin), then uses as declarations: a
/// lowering reads a Range's `begin` field or calls a Yield's `next`.
/// Not LowerTargets: those are names the compiler INVENTS; these are
/// declared in Kairo source, and Speller spells the decl it finds.
/// One spelling each, as the tuple names above: a rename in
/// Lib/builtin is a change here and nowhere else. `data` and `len` repeat
/// across string and Slice on purpose: two declarations that
/// happen to share a spelling, so two rows. FmtBuf's `put_*` family
/// is fmt_put_name, below.
pub class LangMembers {
    /// Range<T>, RangeFrom<T>, RangeTo<T> fields (base/range.k): IterLowering
    /// reads them, RangeLowering initializes them by designator.
    pub static fn range_begin() -> string {
        return "begin"
    }

    pub static fn range_end() -> string {
        return "end"
    }

    pub static fn range_inclusive() -> string {
        return "inclusive"
    }

    /// Slice<T> (containers/slice.k): what IterLowering walks a slice by.
    /// The four-word library's are its public fields `data` and `len`. The
    /// two-word library's fields are private, so the loop calls the
    /// record's own `first_()` and `count_()` instead.
    pub static fn slice_data(two_word: bool) -> string {
        if two_word {
            return "first_"
        }

        return "data"
    }

    pub static fn slice_count(two_word: bool) -> string {
        if two_word {
            return "count_"
        }

        return "len"
    }

    /// The members C++ code gets from a record's protocol members
    /// (Compiler/Spec/Interop.md): `begin()` / `end()` and the two iterator
    /// aliases over an iteration `op in`, `data()` over `c_ptr` /
    /// `c_ptr_mutable` beside a `size`. No Kairo declaration names them.
    pub static fn cxx_begin() -> string {
        return "begin"
    }

    pub static fn cxx_end() -> string {
        return "end"
    }

    pub static fn cxx_iterator(is_const: bool) -> string {
        return if (is_const) => ("const_iterator") else => "iterator"
    }

    pub static fn cxx_data() -> string {
        return "data"
    }

    pub static fn c_ptr(is_mutable: bool) -> string {
        return if (is_mutable) => ("c_ptr_mutable") else => "c_ptr"
    }

    pub static fn size() -> string {
        return "size"
    }

    /// `fn fmt_put_(const self, b: *FmtBuf, spec: u64)` on the classes
    /// self_formatting_class names: what an f-string hole of one calls.
    pub static fn fmt_put_self() -> string {
        return "fmt_put_"
    }

    /// string accessors (string.k), not its fields: the fields are private,
    /// and the emitted C++ enforces that even where Kairo's AccessCheck does
    /// not look (synthesized trees). MatchLowering compares a string head's
    /// bytes, LiteralTyping sizes an f-string's buffer, the kcc panic view
    /// reads a message. The two-word library (WellKnownDecls::two_word)
    /// names the pair `data` / `size`; the four-word one `as_ptr` / `length`.
    pub static fn string_data(two_word: bool) -> string {
        if two_word {
            return "data"
        }

        return "as_ptr"
    }

    pub static fn string_size(two_word: bool) -> string {
        if two_word {
            return "size"
        }

        return "length"
    }

    static fn string_codepoints() -> string {
        return "codepoints"
    }

    static fn string_capacity() -> string {
        return "capacity"
    }

    /// Yield<T> methods (coro/generator.k): the generator protocol IterLowering drives.
    /// The two-word library spells the step `resume`: its `next` is
    /// Iterator's, which returns the item.
    pub static fn yield_step(two_word: bool) -> string {
        if two_word {
            return "resume"
        }

        return "next"
    }

    pub static fn yield_current() -> string {
        return "current"
    }

    /// FmtBuf methods (fmt/fmt_buf.k) every f-string lowers onto.
    pub static fn fmtbuf_text() -> string {
        return "text"
    }

    pub static fn fmtbuf_finish() -> string {
        return "finish"
    }

    /// `b.write(f"...")` lowers onto `b`: the call FStringLowering
    /// recognises, and the one reserve it opens with.
    pub static fn fmtbuf_write() -> string {
        return "write"
    }

    pub static fn fmtbuf_reserve() -> string {
        return "reserve"
    }

    /// An f-string passed to a `const string` parameter is built in a
    /// FmtBuf the body keeps, cleared first and read as a view.
    pub static fn fmtbuf_view() -> string {
        return "view"
    }

    pub static fn fmtbuf_clear() -> string {
        return "clear"
    }

    /// `fn <S> fmt_elements_(const self) -> string` on a container of the
    /// builtin library: what an f-string hole prints for one that has no
    /// `repr()` and no `op as` string (OperatorFacts::is_elements_text).
    /// `S` stands for nothing: a method's own parameter, so that only a
    /// call builds the text.
    pub static fn elements_text() -> string {
        return "fmt_elements_"
    }
}

/// Lang-item getters that read their object and write nothing, so a
/// call of one is no effect to order (LowerSynth::pure_read; it still
/// READS state, so it is never moved past a write). Each was read
/// before it was listed:
///
///          string.k   as_ptr / length / codepoints / capacity: `return
///                     self.<field>`, const self.
///          Null       is_null / __value (both): EnumLayoutLowering's
///                     IsNull / ValueRef / ValueCref roles, which
///                     InterfaceEmitter renders as a tag or niche test and a
///                     reference to the payload. `__value()` is unchecked;
///                     the desugars call it only where non-null is proven.
///          ADT layout `__kairo_which()` (AdtRole::Which), EnumLayoutLowering's
///                     on every ADT record: InterfaceEmitter renders it
///                     `const`, returning the tag or the niche tests' answer.
///
///        Matched by declaration, never by spelling: string's are looked up
///        in the String lang item's own scope (these names), Null's by
///        AdtRole (the Null roles only that lang item's record carries). Slice has no
///        getters: its `data` / `len` are fields, a plain read already.
pub class PureAccessors {
    pub static fn string_count() -> usize {
        return 4
    }

    pub static fn string_member(i: usize, two_word: bool) -> string {
        if i == 0 {
            return LangMembers::string_data(two_word)
        }

        if i == 1 {
            return LangMembers::string_size(two_word)
        }

        if i == 2 {
            return LangMembers::string_codepoints()
        }

        return LangMembers::string_capacity()
    }
}

/// Library modules the compiler imports on a program's behalf, by
/// path under a root (builtin_root_name() / std_root_spelling()):
/// the preprocessor adds the import edge for a file whose tokens use
/// what the module declares, and no source file writes the import.
pub class LangModules {
    /// The constant the builtin root (module.k) declares when its string,
    /// Vector, HashMap and HashSet are the move-only two-word records. Its
    /// presence is the whole signal (WellKnownDecls::two_word); the value
    /// is the edition number, for a reader of the library.
    pub static fn library_edition() -> string {
        return "__builtin_library_edition"
    }

    /// `builtin::base::alloc`: what the allocation attributes (`@create`,
    /// `@destroy`, ...) call.
    pub static fn base_dir() -> string {
        return "base"
    }

    pub static fn alloc_file() -> string {
        return "alloc"
    }

    /// `builtin::alloc_raw`: the scope stack and the guard
    /// `@allocator` opens on a function or a block, in every
    /// program, so the root re-exports the guard without alloc.k's thread
    /// globals.
    pub static fn alloc_raw_file() -> string {
        return "alloc_raw"
    }

    /// `builtin::num::f256_t` / `f512_t`: the `f256` / `f512` classes;
    /// `builtin::num::f128_ext`: the methods of `f128`.
    pub static fn num_dir() -> string {
        return "num"
    }

    pub static fn f256_file() -> string {
        return "f256_t"
    }

    pub static fn f512_file() -> string {
        return "f512_t"
    }

    pub static fn f128_ext_file() -> string {
        return "f128_ext"
    }

    pub static fn float8_file() -> string {
        return "Float8"
    }
}

/// Type forms the PARSER owns by name. `ffi::ref<T>` /
/// `ffi::mref<T>`: an imported C++ function's reference return
/// (TypeParse::_parse_ffi_ref_type).
pub class LangTypes {
    pub static fn ffi_ref() -> string {
        return "ref"
    }

    pub static fn ffi_mref() -> string {
        return "mref"
    }

    /// The enclosing type inside its own body, where it is read as a
    /// spelling (the first segment of `Self::N`).
    pub static fn self_type() -> string {
        return "Self"
    }

    /// The element alias a C++ container declares; an imported instance
    /// holds values of that type.
    pub static fn value_type() -> string {
        return "value_type"
    }
}

/// Builtin-library functions the compiler names with no lang item row:
/// the intrinsics Lib/builtin/base/intrinsics.k declares, which a check
/// recognizes BY NAME in the builtin files only (nothing lowers them, a
/// pass only needs to know what a call of one promises). The callees the
/// parser makes for a builtin macro are lang items (WellKnownType::
/// CrashWith, Unreachable): a name would be captured by the user's.
pub class LangBuiltins {
    /// Hints and queries with no effect at run time.
    pub static fn expect() -> string {
        return "__builtin_expect"
    }

    pub static fn expect_prob() -> string {
        return "__builtin_expect_prob"
    }

    pub static fn assume() -> string {
        return "__builtin_assume"
    }

    pub static fn assume_aligned() -> string {
        return "__builtin_assume_aligned"
    }

    pub static fn is_constant_evaluated() -> string {
        return "__builtin_is_constant_evaluated"
    }

    pub static fn target_info() -> string {
        return "__builtin_target_info"
    }

    /// Readers of memory: no write, no synchronization.
    pub static fn compare_mem() -> string {
        return "__builtin_compare_mem"
    }

    pub static fn prefetch() -> string {
        return "__builtin_prefetch"
    }

    /// Type predicates a `requires` clause calls, which conformance folds
    /// for a concrete argument.
    pub static fn is_complete() -> string {
        return "__builtin_is_complete"
    }

    pub static fn is_constructible() -> string {
        return "__builtin_is_constructible"
    }
}

/// WellKnownType -> canonical *Decl. ONE per build, owned by
/// GlobalDisambigTable and filled once from the builtins fid (lang
/// items are bound by fid + path, never by unqualified name). Read
/// by sema through sc->well_known and by codegen through the
/// CodegenContext. A missing entry is an error only at USE, diagnosed
/// by the pass that needs it.
pub class WellKnownDecls {
    priv var _decls: [*Decl?] ///< indexed by WellKnownType; COUNT slots.
    /// The builtin root declares LangModules::library_edition: its string,
    /// Vector, HashMap and HashSet are move-only two-word records with the
    /// member names and literal entry points that go with them. Written
    /// once by the driver, after parse and before any TU's Sema; every hook
    /// that differs between the two libraries asks two_word().
    priv var _two_word: bool = false
    /// AllocFn -> its overloads, ALLOC_FN_OVERLOADS slots each, null past
    /// the last. Written by alloc.k's own TU.
    priv var _alloc: [*Decl?]

    fn WellKnownDecls(self) {
        for var i: usize = 0; i < (WellKnownType::COUNT as u8 as usize); ++i {
            self._decls.push(&null)
        }

        for var i: usize = 0; i < (AllocFn::COUNT as u8 as usize) * ALLOC_FN_OVERLOADS; ++i {
            self._alloc.push(&null)
        }
    }

    pub fn _set_alloc(self, k: AllocFn, i: usize, d: *Decl) {
        if i < ALLOC_FN_OVERLOADS {
            self._alloc[(k as u8 as usize) * ALLOC_FN_OVERLOADS + i] = d
        }
    }

    /// Overload `i` of the alloc.k function `k`, or null: past the last one,
    /// or alloc.k is not in this build (`--no-builtins`, a custom builtins
    /// directory).
    pub fn alloc_fn(self, k: AllocFn, i: usize = 0) -> *Decl? {
        if i >= ALLOC_FN_OVERLOADS {
            return &null
        }

        return self._alloc[(k as u8 as usize) * ALLOC_FN_OVERLOADS + i]
    }

    /// Which alloc.k function `d` is the first overload of; COUNT for any
    /// other declaration.
    pub fn alloc_fn_of(self, d: *Decl?) -> AllocFn {
        if d == &null {
            return AllocFn::COUNT
        }

        for var i: usize = 0; i < (AllocFn::COUNT as u8 as usize); ++i {
            if self._alloc[i * ALLOC_FN_OVERLOADS] == d {
                return ((i as u8) as AllocFn)
            }
        }

        return AllocFn::COUNT
    }

    /// alloc_fn_of for a function the allocation attributes replace: a
    /// program that calls one by name is told the attribute (SC381E). COUNT
    /// for any other declaration.
    pub fn retired_alloc_fn_of(self, d: *Decl?) -> AllocFn {
        var k = self.alloc_fn_of(d)
        if k == AllocFn::Create
            || k == AllocFn::CreateIn
            || k == AllocFn::TryCreate
            || k == AllocFn::TryCreateIn
            || k == AllocFn::CreateSlice
            || k == AllocFn::CreateSliceIn {
            return k
        }

        return AllocFn::COUNT
    }

    pub fn _set(self, k: WellKnownType, d: *Decl?) {
        self._decls[k as u8 as usize] = unwrap!(d)
    }

    /// Canonical decl for the lang item, or null if not (yet) resolved.
    pub fn get(self, k: WellKnownType) -> *Decl? {
        return self._decls[k as u8 as usize]
    }

    pub fn has(self, k: WellKnownType) -> bool {
        return self._decls[k as u8 as usize] != &null
    }

    pub fn set_two_word(self, on: bool) {
        self._two_word = on
    }

    /// Which builtin library this build compiles against, read off the
    /// library itself (its root's edition marker), never off a flag.
    pub fn two_word(self) -> bool {
        return self._two_word
    }
}

/// The compiler's spelling of Lib/builtin/fmt/fmt_buf.k's FormatKind: what X
/// records per f-string hole and FStringLowering mints as a variant
/// USE. The rows are matched to the enum's variants by NAME through
/// the lang item, never by value, so the numbering here is not an
/// ABI, but keep the two lists identical anyway.
pub enum FormatKind derives u8 {
    None = 0, ///< a trailing text segment; no argument.
    Bool,
    Char,
    Byte,
    I8,
    I16,
    I32,
    I64,
    I128,
    I256,
    I512,
    U8,
    U16,
    U32,
    U64,
    U128,
    U256,
    U512,
    ISize,
    USize,
    F8E4M3,
    F8E5M2,
    F16,
    BF16,
    F32,
    F64,
    F80,
    F128,
    F256,
    F512,
    String, ///< a `string` value, converted or written.
    Ptr,    ///< an address as usize: `<aux> @ 0x…`, or `&null` when 0.
    COUNT,
}

pub fn to_string(k: FormatKind) -> string {
    match k {
        case FormatKind::None {
            return "None"
        } case FormatKind::Bool {
            return "Bool"
        } case FormatKind::Char {
            return "Char"
        } case FormatKind::Byte {
            return "Byte"
        } case FormatKind::I8 {
            return "I8"
        } case FormatKind::I16 {
            return "I16"
        } case FormatKind::I32 {
            return "I32"
        } case FormatKind::I64 {
            return "I64"
        } case FormatKind::I128 {
            return "I128"
        } case FormatKind::I256 {
            return "I256"
        } case FormatKind::I512 {
            return "I512"
        } case FormatKind::U8 {
            return "U8"
        } case FormatKind::U16 {
            return "U16"
        } case FormatKind::U32 {
            return "U32"
        } case FormatKind::U64 {
            return "U64"
        } case FormatKind::U128 {
            return "U128"
        } case FormatKind::U256 {
            return "U256"
        } case FormatKind::U512 {
            return "U512"
        } case FormatKind::ISize {
            return "ISize"
        } case FormatKind::USize {
            return "USize"
        } case FormatKind::F8E4M3 {
            return "F8E4M3"
        } case FormatKind::F8E5M2 {
            return "F8E5M2"
        } case FormatKind::F16 {
            return "F16"
        } case FormatKind::BF16 {
            return "BF16"
        } case FormatKind::F32 {
            return "F32"
        } case FormatKind::F64 {
            return "F64"
        } case FormatKind::F80 {
            return "F80"
        } case FormatKind::F128 {
            return "F128"
        } case FormatKind::F256 {
            return "F256"
        } case FormatKind::F512 {
            return "F512"
        } case FormatKind::String {
            return "String"
        } case FormatKind::Ptr {
            return "Ptr"
        } case FormatKind::COUNT {
            return "<count>"
        }
    }
}

/// The primitive's FormatKind row, or COUNT for a kind that is not a value
/// (Void, Never). Every value builtin has a row.
pub fn format_kind_of(b: BuiltinKind) -> FormatKind {
    match b {
        case BuiltinKind::Bool {
            return FormatKind::Bool
        } case BuiltinKind::Char {
            return FormatKind::Char
        } case BuiltinKind::Byte {
            return FormatKind::Byte
        } case BuiltinKind::I8 {
            return FormatKind::I8
        } case BuiltinKind::I16 {
            return FormatKind::I16
        } case BuiltinKind::I32 {
            return FormatKind::I32
        } case BuiltinKind::I64 {
            return FormatKind::I64
        } case BuiltinKind::I128 {
            return FormatKind::I128
        } case BuiltinKind::I256 {
            return FormatKind::I256
        } case BuiltinKind::I512 {
            return FormatKind::I512
        } case BuiltinKind::U8 {
            return FormatKind::U8
        } case BuiltinKind::U16 {
            return FormatKind::U16
        } case BuiltinKind::U32 {
            return FormatKind::U32
        } case BuiltinKind::U64 {
            return FormatKind::U64
        } case BuiltinKind::U128 {
            return FormatKind::U128
        } case BuiltinKind::U256 {
            return FormatKind::U256
        } case BuiltinKind::U512 {
            return FormatKind::U512
        } case BuiltinKind::ISize {
            return FormatKind::ISize
        } case BuiltinKind::USize {
            return FormatKind::USize
        } case BuiltinKind::F8E4M3 {
            return FormatKind::F8E4M3
        } case BuiltinKind::F8E5M2 {
            return FormatKind::F8E5M2
        } case BuiltinKind::F16 {
            return FormatKind::F16
        } case BuiltinKind::BF16 {
            return FormatKind::BF16
        } case BuiltinKind::F32 {
            return FormatKind::F32
        } case BuiltinKind::F64 {
            return FormatKind::F64
        } case BuiltinKind::F80 {
            return FormatKind::F80
        } case BuiltinKind::F128 {
            return FormatKind::F128
        } case BuiltinKind::F256 {
            return FormatKind::F256
        } case BuiltinKind::F512 {
            return FormatKind::F512
        } default {
            return FormatKind::COUNT
        }
    }
}

/// Mirrors fmt_buf.k's FormatAlign, with the same name-matching rule.
pub enum FormatAlign derives u8 { Default = 0, Left, Right, Center }

pub fn to_string(a: FormatAlign) -> string {
    match a {
        case FormatAlign::Default {
            return "Default"
        } case FormatAlign::Left {
            return "Left"
        } case FormatAlign::Right {
            return "Right"
        } case FormatAlign::Center {
            return "Center"
        }
    }
}

/// FormatSeg::flags bits and the "no precision" value, as fmt_buf.k defines
/// them. Two copies on purpose: the AST layer cannot read Lib/builtin, and
/// the runtime cannot read the compiler.
pub
const FMT_SIGN_PLUS: u8 = 1
pub
const FMT_ALT: u8 = 2
pub
const FMT_ZERO: u8 = 4
pub
const FMT_UPPER: u8 = 8
pub
const FMT_DEBUG: u8 = 16

/// The spec word FStringLowering hands every put_* call; Lib/builtin/fmt/fmt_buf.k
/// unpacks it bit for bit. All-defaults is 0.
///   bits  0..15 width (0 = none)     bits 16..31 precision + 1 (0 = none)
///   bits 32..52 fill codepoint (0 = ' ')   bits 53..54 align (FormatAlign)
///   bits 55..56 base (0 = 10, 1 = 16, 2 = 8, 3 = 2; on a float 1 = 'e', 2 = 'f')
///   bits 57..61 FMT_* flags
pub fn fmt_pack_spec(width: u64, prec1: u64, fill: u64, align: u64, base: u64, flags: u64) -> u64 {
    return width | prec1 << FMT_SHIFT_PREC | fill << FMT_SHIFT_FILL | align << FMT_SHIFT_ALIGN | base << FMT_SHIFT_BASE | flags << FMT_SHIFT_FLAGS
}

/// Where each field of the spec word starts (the layout above), and the
/// readers of each: one layout for the packer and every reader
/// (FStringLowering::_max_bytes, LiteralTyping).
pub
const FMT_SHIFT_PREC: u64 = 16
pub
const FMT_SHIFT_FILL: u64 = 32
pub
const FMT_SHIFT_ALIGN: u64 = 53
pub
const FMT_SHIFT_BASE: u64 = 55
pub
const FMT_SHIFT_FLAGS: u64 = 57

pub fn fmt_spec_width(s: u64) -> u64 {
    return s & 0xFFFF
}

pub fn fmt_spec_prec1(s: u64) -> u64 {
    return s >> FMT_SHIFT_PREC & 0xFFFF
}

pub fn fmt_spec_fill(s: u64) -> u64 {
    return s >> FMT_SHIFT_FILL & 0x1FFFFF
}

pub fn fmt_spec_align(s: u64) -> u64 {
    return s >> FMT_SHIFT_ALIGN & 3
}

pub fn fmt_spec_base(s: u64) -> u64 {
    return s >> FMT_SHIFT_BASE & 3
}

pub fn fmt_spec_flags(s: u64) -> u64 {
    return s >> FMT_SHIFT_FLAGS & 0x1F
}

/// The FmtBuf method for a hole of this kind. `i32` is a keyword token, so
/// the methods carry a prefix.
pub fn fmt_put_name(k: FormatKind) -> string {
    if k == FormatKind::String {
        return "put_str"
    }

    if k == FormatKind::Ptr {
        return "put_ptr"
    }

    if k == FormatKind::None {
        return ""
    }

    var s     = to_string(k)
    var lower = ""
    for var i: usize = 0; i < s.size(); ++i {
        var c = s.data()[i] // enum names are ASCII
        if c >= ('A' as u8) && c <= ('Z' as u8) {
            c = c + 32
        }

        lower.push(c)
    }

    return "put_" + lower
}

/// The library class a hole of kind `k` formats through its own put
/// (LangMembers::fmt_put_self): f256, f512, f8e4m3 and f8e5m2 are classes,
/// and a FmtBuf put naming one would load it into every program. COUNT for
/// every other kind, which FmtBuf puts (fmt_put_name). LiteralTyping binds
/// a concrete hole's put from it, NameResolution marks the class for a
/// generic hole's (ClassDecl::formats_self): one list for both.
pub fn self_formatting_class(k: FormatKind) -> WellKnownType {
    if k == FormatKind::F256 {
        return WellKnownType::F256
    }

    if k == FormatKind::F512 {
        return WellKnownType::F512
    }

    if k == FormatKind::F8E4M3 {
        return WellKnownType::F8E4M3
    }

    if k == FormatKind::F8E5M2 {
        return WellKnownType::F8E5M2
    }

    return WellKnownType::COUNT
}

/// `v` as 16 lowercase hex digits: the stable suffix of a minted name
/// keyed by a hash (LowerTargets::type_id_guard, panic_site_record).
pub fn hex64(v: u64) -> string {
    var digits = "0123456789abcdef"
    var out    = ""
    for var i: i32 = 15; i >= 0; --i {
        out.push(digits.data()[(v >> ((i * 4) as u64) & (15 as u64)) as usize])
    }

    return out
}

/// `v` as 8 lowercase hex digits (a panic type id in a message).
pub fn hex32(v: u32) -> string {
    var digits = "0123456789abcdef"
    var out    = ""
    for var i: i32 = 7; i >= 0; --i {
        out.push(digits.data()[(v >> ((i * 4) as u32) & (15 as u32)) as usize])
    }

    return out
}

/// The program hooks a function is bound to by an attribute of its own
/// (LangAttrs::handler_attr): what runs when an infallible allocation fails,
/// when the program crashes, and when it ends itself by a signal. Also the
/// bit of each in PreprocessorOptions::handlers_set.
pub enum HandlerKind derives u8 { Oom = 0, Crash, Signal, COUNT }

/// The `@name` attributes the compiler gives a meaning. Neither a
/// lang item (nothing declares them) nor a lower target (the user
/// writes them): the one spelling the parser stamps from and every
/// diagnostic quotes, so a message cannot name an attribute the
/// parser does not read.
pub class LangAttrs {
    /// `word` as it is written, `@word`, and as a message quotes it,
    /// `'@word'`: a message names an attribute through these so it can only
    /// name one this table spells.
    pub static fn at(const word: string) -> string {
        return "@" + word
    }

    pub static fn quoted(const word: string) -> string {
        return "'@" + word + "'"
    }

    /// `@copy fn T(self, other: Self)`: FunctionDecl::transfer (Parser).
    pub static fn transfer_copy() -> string {
        return "copy"
    }

    /// `@move fn T(self, other: Self)`: FunctionDecl::transfer (Parser).
    pub static fn transfer_move() -> string {
        return "move"
    }

    /// `@open enum E`: a plain enum that may hold any value of its
    /// underlying type, clang's `enum_extensibility(open)`. EnumDecl::is_open
    /// (Parser); no niche, `as` unchecked.
    pub static fn open_enum() -> string {
        return "open"
    }

    /// `@implicit fn op as`: a conversion the compiler may apply unasked.
    /// OperatorFacts::has_implicit_attr reads it; OperatorSignatureCheck
    /// rejects it anywhere but on a member `op as`.
    pub static fn implicit_conversion() -> string {
        return "implicit"
    }

    /// `@unwind` / `@unwind(never)` on a function or a function type, and
    /// `@no_unwind`, the older spelling of `@unwind(never)` on a function:
    /// StmtTyping::_stamp_no_unwind reads them and rejects both at once.
    pub static fn no_unwind() -> string {
        return "no_unwind"
    }

    pub static fn unwind() -> string {
        return "unwind"
    }

    /// The word of `@unwind(never)`.
    pub static fn unwind_never() -> string {
        return "never"
    }

    /// `@inout x: T` / `@move x: T`: a parameter's passing mode
    /// (ASTParse::_peek_mode). `move` is transfer_move's word with another
    /// meaning (a parameter, not a constructor), so it is its own row.
    pub static fn param_inout() -> string {
        return "inout"
    }

    pub static fn param_move() -> string {
        return "move"
    }

    /// `@likely if` / `@unlikely if`: the C++ `[[likely]]` / `[[unlikely]]`
    /// on the then-branch (EmitIR::_if).
    pub static fn likely() -> string {
        return "likely"
    }

    pub static fn unlikely() -> string {
        return "unlikely"
    }

    /// `@unpredictable if c`: the condition is spelled as a call of the
    /// Unpredictable lang item (EmitIR::_if), clang's
    /// `__builtin_unpredictable(c)`.
    pub static fn unpredictable() -> string {
        return "unpredictable"
    }

    /// `@unchecked eval if c { ... }`: the dead branches of the `eval if` have
    /// their imports skipped, not resolved or loaded (PPWalker::_handle_import).
    pub static fn unchecked() -> string {
        return "unchecked"
    }

    /// `@assume(cond)`: a statement of its own, parsed to a call of the
    /// Assume lang item (StmtParse::_try_parse_assume).
    pub static fn assume() -> string {
        return "assume"
    }

    /// `@create T(args)` / `@create T { f: v }`: the construction built in a
    /// block from Lib/builtin/base/alloc.k (AllocSugarDesugar). `@destroy(p)`
    /// / `@destroy p`: a call of alloc.k's `destroy(p)`, which shares the
    /// attribute's word.
    pub static fn create() -> string {
        return "create"
    }

    pub static fn destroy() -> string {
        return "destroy"
    }

    /// The other allocation attributes. Each is one entry point with one
    /// overload per row of Sema::Expand::AllocAttrTable, which names the
    /// alloc.k function the row stands for; AllocSugarDesugar rewrites a
    /// use to that call.
    ///
    ///   `@try_create T(args)`                       raises AllocError instead of the OOM hook
    ///   `@alloc T` / `@alloc(count: n) T`           typed storage, nothing constructed
    ///   `@alloc(size: n, align: a)`                 untyped bytes
    ///   `@alloc_zeroed(size: n, align: a)`          untyped bytes, all zero
    ///   `@free p` / `@free(size: n, align: a) p`    storage back, no destructor
    ///   `@resize(size: o, new_size: n, align: a) p` grow or shrink, may move
    ///   `@resize_in_place(size: o, new_size: n, align: a) p`       in place only; false when it cannot
    pub static fn try_create() -> string {
        return "try_create"
    }

    pub static fn alloc() -> string {
        return "alloc"
    }

    pub static fn alloc_zeroed() -> string {
        return "alloc_zeroed"
    }

    pub static fn free() -> string {
        return "free"
    }

    pub static fn resize() -> string {
        return "resize"
    }

    pub static fn resize_in_place() -> string {
        return "resize_in_place"
    }

    /// The keyword arguments the allocation attributes take. `in: A` names
    /// the allocator and is accepted by every one of them; the others
    /// belong to the rows that list them (AllocAttrTable).
    pub static fn kw_in() -> string {
        return "in"
    }

    pub static fn kw_size() -> string {
        return "size"
    }

    pub static fn kw_align() -> string {
        return "align"
    }

    pub static fn kw_count() -> string {
        return "count"
    }

    pub static fn kw_new_size() -> string {
        return "new_size"
    }

    /// True for an attribute AllocSugarDesugar owns: the parser marks the
    /// file (TranslationUnit::has_alloc_sugar), the dependency scan adds
    /// alloc.k to its graph, and FeatureGateCheck explains a use no row
    /// takes instead of calling it unsupported.
    pub static fn is_alloc_attr(const word: string) -> bool {
        return word == LangAttrs::create()
            || word == LangAttrs::try_create()
            || word == LangAttrs::destroy()
            || word == LangAttrs::alloc()
            || word == LangAttrs::alloc_zeroed()
            || word == LangAttrs::free()
            || word == LangAttrs::resize()
            || word == LangAttrs::resize_in_place()
    }

    /// True when the attribute applies to nothing: `@alloc(size: n, align:
    /// a)` and `@alloc_zeroed(...)` have no operand, and the parser must
    /// know before it would read one. `sized` is true when the argument
    /// list has a `size:` keyword and no `count:`.
    pub static fn alloc_takes_no_operand(const word: string, sized: bool) -> bool {
        return word == LangAttrs::alloc_zeroed() || (word == LangAttrs::alloc() && sized)
    }

    /// `@cxx::new T(args)` / `@cxx::new [T; n]` / `@cxx::delete p` /
    /// `@cxx::delete [] p`: C++'s own new and delete (c-cpp-memory.mdx),
    /// parsed by ExprParse::_parse_cxx_mem_expr into CxxNewExpr / DeleteExpr.
    /// `delete` is a keyword; `new` is not, so it is matched by spelling.
    pub static fn cxx_mem() -> string {
        return "cxx"
    }

    pub static fn cxx_new() -> string {
        return "new"
    }

    /// How a message writes the C++ allocation forms: `@cxx::`, `@cxx::new`,
    /// `@cxx::delete` (`delete` is the keyword, not an attribute row).
    pub static fn cxx_scope_form() -> string {
        return LangAttrs::at(LangAttrs::cxx_mem()) + "::"
    }

    pub static fn cxx_new_form() -> string {
        return LangAttrs::cxx_scope_form() + LangAttrs::cxx_new()
    }

    pub static fn cxx_delete_form() -> string {
        return LangAttrs::cxx_scope_form() + "delete"
    }

    /// Function attributes (FunctionDecl::hot_path / cold_path / is_pure),
    /// stamped by ASTParse::apply_annotations_to_decl.
    pub static fn hot_path() -> string {
        return "hot_path"
    }

    pub static fn cold_path() -> string {
        return "cold_path"
    }

    pub static fn pure_fn() -> string {
        return "pure"
    }

    /// `@no_inline`: never inlined (FunctionDecl::no_inline); a benchmark's
    /// kernel keeps its own symbol and its own instruction count.
    pub static fn no_inline() -> string {
        return "no_inline"
    }

    /// `@always_inline`: every call is inlined (FunctionDecl::always_inline);
    /// a call that could not be is an error (AlwaysInlineCheck).
    pub static fn always_inline() -> string {
        return "always_inline"
    }

    /// `@target("avx2,fma")`: the target features a function is built
    /// with beyond its file's level (AttrFacts::target_text; TargetCheck).
    pub static fn target() -> string {
        return "target"
    }

    /// `@set_file_target("avx2,fma")`: the first line of a file, every
    /// function the file declares built with the features. Not a
    /// declaration attribute: ASTParse takes it as a file-scope item, as
    /// it does `@global_allocator`.
    pub static fn set_file_target() -> string {
        return "set_file_target"
    }

    /// `@line(N)` and `@file("path")`: the line and the file reported for
    /// what follows (SourceManager::reported). Directives, not attributes:
    /// ASTParse::take_line_mark consumes them. Lexer::LineMarks, below this
    /// module, spells the two words itself.
    pub static fn line() -> string {
        return "line"
    }

    pub static fn file() -> string {
        return "file"
    }

    /// The calling conventions (FunctionDecl::call_conv), stamped by
    /// ASTParse::apply_annotations_to_decl; at most one per function. The
    /// words and their codes are the ABI note's (Linker::API::LinkABI),
    /// which kld names in its own messages.
    pub static fn preserve_most() -> string {
        return call_conv_word(CALL_CONV_PRESERVE_MOST)
    }

    pub static fn preserve_all() -> string {
        return call_conv_word(CALL_CONV_PRESERVE_ALL)
    }

    pub static fn preserve_none() -> string {
        return call_conv_word(CALL_CONV_PRESERVE_NONE)
    }

    /// `@global_allocator(A)` on a line of its own at file scope: the
    /// program's Global is A (allocators.mdx). Not a declaration attribute:
    /// ASTParse::_parse_global_allocator takes it before the annotation
    /// buffer sees it, and the buffer refuses it anywhere else.
    pub static fn global_allocator() -> string {
        return "global_allocator"
    }

    /// `@allocator(A)` on a function or a block: a
    /// __builtin_set_scoped_allocator<A> open for the whole body; on a class or struct, an
    /// arena of A per object that every method allocates from
    /// (ScopedAllocatorExpand).
    /// A declaration and statement attribute, never an expression one, so
    /// it is not an is_alloc_attr word; it needs alloc.k all the same
    /// (uses_alloc_module).
    pub static fn allocator() -> string {
        return "allocator"
    }

    /// True for an attribute whose expansion names an alloc.k declaration:
    /// the parser marks the file (TranslationUnit::has_alloc_sugar), and the
    /// dependency scan adds alloc.k to its graph, so the file needs no
    /// import of it.
    pub static fn uses_alloc_module(const word: string) -> bool {
        return LangAttrs::is_alloc_attr(word) || word == LangAttrs::allocator()
    }

    /// The attribute a FunctionDecl::call_conv value is written as, without
    /// the `@`; "" for the default convention. The one place a diagnostic
    /// or the ABI note turns the number back into a name.
    pub static fn call_conv_name(cc: u8) -> string {
        return call_conv_word(cc)
    }

    /// `@packed` / `@align(N)` on a class, struct or union; `@align(N)` on a
    /// field or variable too. AttrFacts reads them for the layout
    /// (EnumLayoutQuery::_plain_record_size) and for the C++ spelling.
    pub static fn packed() -> string {
        return "packed"
    }

    pub static fn align() -> string {
        return "align"
    }

    /// `@pack(N)` on a class, struct or union: every member's alignment is
    /// capped at N, the record's alignment is the largest capped one.
    /// `@pack(1)` is `@packed` (AttrFacts::is_packed); AttrFacts::pack_of
    /// reads N.
    pub static fn pack() -> string {
        return "pack"
    }

    /// `@fieldwidth(N)` on a field of integer, `bool` or plain enum type: the
    /// field takes N bits (AttrFacts::bitfield_of). It has no address.
    pub static fn fieldwidth() -> string {
        return "fieldwidth"
    }

    /// `@overlap` on a field: a zero-sized field shares storage with the
    /// next one. ZstLowering adds it to every field the layout stores so;
    /// the record printer renders it (Speller::field_overlap).
    pub static fn overlap() -> string {
        return "overlap"
    }

    /// `@relocatable` on a class, struct or union: the record is passed and
    /// returned as a trivial type of its size and layout would be, and the
    /// callee destroys a by-value parameter. AttrFacts::record_attr spells
    /// it as clang's `trivial_abi`, and the record carries
    /// LowerTargets::relocatable_marker.
    pub static fn relocatable() -> string {
        return "relocatable"
    }

    /// `@layout(declared)` on a class, a struct or an enum with payloads,
    /// `@layout(c)` on a struct: its fields (an enum's payload fields) are
    /// stored in the order they are declared in. AttrFacts::keeps_declared_order
    /// reads it for the layout (EnumLayoutQuery::field_plan, payload_order).
    pub static fn layout() -> string {
        return "layout"
    }

    /// `@layout(declared)`: declared order, any fields.
    pub static fn layout_declared() -> string {
        return "declared"
    }

    /// `@layout(c)`, on a struct only: declared order and every field
    /// trivial, the layout a C header declaring the struct sees.
    pub static fn layout_c() -> string {
        return "c"
    }

    /// `@deprecated` / `@deprecated(msg)` on any declaration: a warning at
    /// every use (AttributeCheck::run_uses).
    pub static fn deprecated() -> string {
        return "deprecated"
    }

    /// `@no_warn(CODE, ...)` on any declaration: those warnings are dropped
    /// inside it (AttributeCheck::register_suppressions).
    pub static fn no_warn() -> string {
        return "no_warn"
    }

    /// `@export("name")` on a free function: the function is also defined
    /// as the C symbol `name` (and, on wasm, exported from the module under
    /// it). AttrFacts::export_name reads it; AttributeCheck says where it may
    /// stand.
    pub static fn export_fn() -> string {
        return "export"
    }

    /// `@handler(oom)`, `@handler(crash)`, `@handler(signal)` on a free
    /// function: the program's handler of that kind, one each per program.
    /// The function is also defined as LowerTargets::handler_symbol, the C
    /// symbol the builtin library calls in a program one of whose files
    /// writes the attribute (LowerTargets::handler_set_macro).
    /// AttributeCheck holds the signature, HandlerCheck what the body does.
    pub static fn handler_attr() -> string {
        return "handler"
    }

    /// The word `@handler(...)` takes for kind `k`.
    pub static fn handler_word(k: HandlerKind) -> string {
        match k {
            case HandlerKind::Oom {
                return "oom"
            } case HandlerKind::Crash {
                return "crash"
            } case HandlerKind::Signal {
                return "signal"
            } case HandlerKind::COUNT {
                return ""
            }
        }
    }

    /// The kind `word` names inside `@handler(...)`; COUNT for any other word.
    pub static fn handler_from_word(const word: string) -> HandlerKind {
        for var i: u8 = 0; i < (HandlerKind::COUNT as u8); ++i {
            if word == LangAttrs::handler_word(i as HandlerKind) {
                return i as HandlerKind
            }
        }

        return HandlerKind::COUNT
    }

    /// The spelling that replaces the retired attribute `word` (without the
    /// `@`); "" for any other word. AttributeCheck refuses the retired one
    /// and offers the new.
    pub static fn renamed_to(const word: string) -> string {
        if word == "set_scoped_allocator" {
            return LangAttrs::allocator()
        }

        if word == "set_global_allocator" {
            return LangAttrs::global_allocator()
        }

        if word == "bitfield" {
            return LangAttrs::fieldwidth()
        }

        for var i: u8 = 0; i < (HandlerKind::COUNT as u8); ++i {
            var k = i as HandlerKind
            if word == LangAttrs::handler_word(k) + "_handler" {
                return LangAttrs::handler_spelling(k)
            }
        }

        return ""
    }

    /// The attribute of kind `k` as it is written, without the `@`:
    /// `handler(oom)`. What a message names a handler by.
    pub static fn handler_spelling(k: HandlerKind) -> string {
        return LangAttrs::handler_attr() + "(" + LangAttrs::handler_word(k) + ")"
    }

    /// A handler to fill in, as a missing one is offered (HandlerCheck):
    /// the attribute, the signature and a body that halts.
    pub static fn handler_stub(k: HandlerKind) -> string {
        var name = "on_oom"
        if k == HandlerKind::Crash {
            name = "on_crash"
        } else if k == HandlerKind::Signal {
            name = "on_signal"
        }

        return LangAttrs::at(
            LangAttrs::handler_spelling(k),
        ) + "\nfn " + name + LangAttrs::handler_signature(k) + " {\n    while true { }\n}\n\n"
    }

    /// A handler's signature as it is written after `fn name`: the fix-it
    /// of a wrong one, and the stub a missing handler is offered as.
    pub static fn handler_signature(k: HandlerKind) -> string {
        match k {
            case HandlerKind::Oom {
                return "(size: usize, align: usize) -> !"
            } case HandlerKind::Crash {
                return "(msg: *const u8, len: usize, code: i32) -> !"
            } case HandlerKind::Signal {
                return "(msg: *const u8, len: usize, signal: i32) -> !"
            } case HandlerKind::COUNT {
                return ""
            }
        }
    }

    /// `@init_priority(N)` on a global variable: its dynamic initializer
    /// runs at priority N, ahead of every global with a larger N or none
    /// (AttrFacts::init_priority_value; the ranges are
    /// AttrFacts::init_priority_min / max).
    pub static fn init_priority() -> string {
        return "init_priority"
    }

    /// `@link_section("name")` on a free function or a global variable: the
    /// object is placed in the linker section `name` (AttrFacts::
    /// link_section_value reads it; AttributeCheck says where it may stand).
    pub static fn link_section() -> string {
        return "link_section"
    }

    /// `@unavailable("reason")` on a function, an `eval` constant, an enum
    /// variant or a field: every
    /// use is an error that names the reason (AttributeCheck::run_uses). The
    /// error sibling of `@deprecated`; a function may be a bare signature.
    pub static fn unavailable() -> string {
        return "unavailable"
    }

    /// `@must_use` on a function or a method: a call statement that drops
    /// its result warns (Stmt typing, SC268W).
    pub static fn must_use() -> string {
        return "must_use"
    }

    /// Every attribute name above, one per index, then "" past the last.
    /// AttributeCheck's known-name test and its did-you-mean read this, so
    /// an attribute is not "unknown" once its row is listed HERE: a new row
    /// that is not added to this list is rejected as unknown.
    pub static fn known(i: usize) -> string {
        match i {
            case 0 {
                return LangAttrs::transfer_copy()
            } case 1 {
                return LangAttrs::transfer_move()
            } case 2 {
                return LangAttrs::open_enum()
            } case 3 {
                return LangAttrs::implicit_conversion()
            } case 4 {
                return LangAttrs::no_unwind()
            } case 5 {
                return LangAttrs::unwind()
            } case 6 {
                return LangAttrs::param_inout()
            } case 7 {
                return LangAttrs::likely()
            } case 8 {
                return LangAttrs::unlikely()
            } case 9 {
                return LangAttrs::assume()
            } case 10 {
                return LangAttrs::hot_path()
            } case 11 {
                return LangAttrs::cold_path()
            } case 12 {
                return LangAttrs::pure_fn()
            } case 13 {
                return LangAttrs::preserve_most()
            } case 14 {
                return LangAttrs::preserve_all()
            } case 15 {
                return LangAttrs::preserve_none()
            } case 16 {
                return LangAttrs::packed()
            } case 17 {
                return LangAttrs::align()
            } case 18 {
                return LangAttrs::deprecated()
            } case 19 {
                return LangAttrs::no_warn()
            } case 20 {
                return LangAttrs::create()
            } case 21 {
                return LangAttrs::destroy()
            } case 22 {
                return LangAttrs::global_allocator()
            } case 23 {
                return LangAttrs::no_inline()
            } case 24 {
                return LangAttrs::relocatable()
            } case 25 {
                return LangAttrs::unpredictable()
            } case 26 {
                return LangAttrs::try_create()
            } case 27 {
                return LangAttrs::alloc()
            } case 28 {
                return LangAttrs::alloc_zeroed()
            } case 29 {
                return LangAttrs::free()
            } case 30 {
                return LangAttrs::resize()
            } case 31 {
                return LangAttrs::resize_in_place()
            } case 32 {
                return LangAttrs::allocator()
            } case 33 {
                return LangAttrs::export_fn()
            } case 34 {
                return LangAttrs::layout()
            } case 35 {
                return LangAttrs::handler_attr()
            } case 36 {
                return LangAttrs::init_priority()
            } case 37 {
                return LangAttrs::unavailable()
            } case 38 {
                return LangAttrs::always_inline()
            } case 39 {
                return LangAttrs::target()
            } case 40 {
                return LangAttrs::set_file_target()
            } case 41 {
                return LangAttrs::pack()
            } case 42 {
                return LangAttrs::fieldwidth()
            } case 43 {
                return LangAttrs::overlap()
            } case 44 {
                return LangAttrs::line()
            } case 45 {
                return LangAttrs::file()
            } case 46 {
                return LangAttrs::must_use()
            } case 47 {
                return LangAttrs::unchecked()
            } case 48 {
                return LangAttrs::link_section()
            } default {
                return ""
            }
        }
    }

    /// How attribute `word` is written after the `@`, with the arguments
    /// it takes named (`align(N)`); `word` itself for one that takes none
    /// and for a word that is no row. For tooling that offers attributes
    /// (the language server's completion): the list, the form and the
    /// summary are read from here, so it offers what `known` admits.
    pub static fn usage(const word: string) -> string {
        if word == LangAttrs::assume() {
            return "assume(cond)"
        }

        if word == LangAttrs::align() {
            return "align(N)"
        }

        if word == LangAttrs::pack() {
            return "pack(N)"
        }

        if word == LangAttrs::fieldwidth() {
            return "fieldwidth(N)"
        }

        if word == LangAttrs::layout() {
            return "layout(declared)"
        }

        if word == LangAttrs::deprecated() {
            return "deprecated(msg)"
        }

        if word == LangAttrs::no_warn() {
            return "no_warn(CODE)"
        }

        if word == LangAttrs::create() {
            return "create T(args)"
        }

        if word == LangAttrs::destroy() {
            return "destroy p"
        }

        if word == LangAttrs::try_create() {
            return "try_create T(args)"
        }

        if word == LangAttrs::alloc() {
            return "alloc T"
        }

        if word == LangAttrs::alloc_zeroed() {
            return "alloc_zeroed(size: n, align: a)"
        }

        if word == LangAttrs::free() {
            return "free p"
        }

        if word == LangAttrs::resize() {
            return "resize(size: old, new_size: n, align: a) p"
        }

        if word == LangAttrs::resize_in_place() {
            return "resize_in_place(size: old, new_size: n, align: a) p"
        }

        if word == LangAttrs::global_allocator() {
            return "global_allocator(A)"
        }

        if word == LangAttrs::allocator() {
            return "allocator(A)"
        }

        if word == LangAttrs::export_fn() {
            return "export(name)"
        }

        if word == LangAttrs::handler_attr() {
            return "handler(oom | crash | signal)"
        }

        if word == LangAttrs::init_priority() {
            return "init_priority(N)"
        }

        if word == LangAttrs::link_section() {
            return "link_section(name)"
        }

        if word == LangAttrs::unavailable() {
            return "unavailable(reason)"
        }

        if word == LangAttrs::line() {
            return "line(N)"
        }

        if word == LangAttrs::file() {
            return "file(path)"
        }

        return word.copy()
    }

    /// True when `word`'s argument list has a rule of its own in
    /// AttributeCheck (a number, a string, a type, a diagnostic code, a
    /// keyword list). Every other attribute takes no argument list except the
    /// bare words `arg_words` gives it, so `@unwind(banana)` and
    /// `@likely(1)` are errors there (AttributeCheck::_check_arg_forms).
    pub static fn takes_arguments(const word: string) -> bool {
        return word == LangAttrs::assume()
            || word == LangAttrs::align()
            || word == LangAttrs::pack()
            || word == LangAttrs::fieldwidth()
            || word == LangAttrs::layout()
            || word == LangAttrs::deprecated()
            || word == LangAttrs::no_warn()
            || word == LangAttrs::unavailable()
            || word == LangAttrs::export_fn()
            || word == LangAttrs::handler_attr()
            || word == LangAttrs::init_priority()
            || word == LangAttrs::allocator()
            || word == LangAttrs::global_allocator()
            || word == LangAttrs::target()
            || word == LangAttrs::set_file_target()
            || word == LangAttrs::line()
            || word == LangAttrs::file()
            || word == LangAttrs::link_section()
            || LangAttrs::is_alloc_attr(word)
    }

    /// The bare words, space separated, that an attribute not in
    /// `takes_arguments` accepts as its one argument; "" when it accepts
    /// none. A defined word is one row here.
    pub static fn arg_words(const word: string) -> string {
        if word == LangAttrs::unwind() {
            return LangAttrs::unwind_never()
        }

        return ""
    }

    /// What attribute `word` may be written before: words among `fn`,
    /// `type` (a class, struct or union), `enum`, `field`, `var`, `param`,
    /// `stmt` (a statement or a branch), `expr`, `file`, or `any` (every
    /// declaration). "" for a word that is no row.
    pub static fn targets(const word: string) -> string {
        if word == LangAttrs::transfer_copy() {
            return "fn"
        }

        if word == LangAttrs::transfer_move() {
            return "fn param"
        }

        if word == LangAttrs::open_enum() {
            return "enum"
        }

        if word == LangAttrs::implicit_conversion() {
            return "fn"
        }

        if word == LangAttrs::no_unwind() {
            return "fn"
        }

        if word == LangAttrs::unwind() {
            return "fn"
        }

        if word == LangAttrs::must_use() {
            return "fn"
        }

        if word == LangAttrs::param_inout() {
            return "param"
        }

        if word == LangAttrs::likely() {
            return "stmt"
        }

        if word == LangAttrs::unlikely() {
            return "stmt"
        }

        if word == LangAttrs::unpredictable() {
            return "stmt"
        }

        if word == LangAttrs::unchecked() {
            return "stmt"
        }

        if word == LangAttrs::assume() {
            return "stmt"
        }

        if word == LangAttrs::hot_path() {
            return "fn"
        }

        if word == LangAttrs::cold_path() {
            return "fn"
        }

        if word == LangAttrs::pure_fn() {
            return "fn"
        }

        if word == LangAttrs::preserve_most() {
            return "fn"
        }

        if word == LangAttrs::preserve_all() {
            return "fn"
        }

        if word == LangAttrs::preserve_none() {
            return "fn"
        }

        if word == LangAttrs::packed() {
            return "type"
        }

        if word == LangAttrs::relocatable() {
            return "type"
        }

        if word == LangAttrs::align() {
            return "type field var"
        }

        if word == LangAttrs::pack() {
            return "type"
        }

        if word == LangAttrs::fieldwidth() || word == LangAttrs::overlap() {
            return "field"
        }

        if word == LangAttrs::layout() {
            return "type enum"
        }

        if word == LangAttrs::deprecated() {
            return "any"
        }

        if word == LangAttrs::no_warn() {
            return "any"
        }

        if word == LangAttrs::create() {
            return "expr"
        }

        if word == LangAttrs::destroy() {
            return "expr"
        }

        if LangAttrs::is_alloc_attr(word) {
            return "expr"
        }

        if word == LangAttrs::global_allocator() {
            return "file"
        }

        if word == LangAttrs::line() || word == LangAttrs::file() {
            return "file stmt"
        }

        if word == LangAttrs::allocator() {
            return "fn stmt type"
        }

        if word == LangAttrs::no_inline() || word == LangAttrs::always_inline() {
            return "fn"
        }

        if word == LangAttrs::export_fn() {
            return "fn"
        }

        if word == LangAttrs::handler_attr() {
            return "fn"
        }

        if word == LangAttrs::init_priority() {
            return "var"
        }

        if word == LangAttrs::link_section() {
            return "fn var"
        }

        if word == LangAttrs::unavailable() {
            return "fn var"
        }

        return ""
    }

    /// One line on what attribute `word` does (attributes.mdx, Built-in
    /// Attributes); "" for a word that is no row.
    pub static fn summary(const word: string) -> string {
        if word == LangAttrs::transfer_copy() {
            return "The constructor that copies: `@copy fn T(self, other: Self)`"
        }

        if word == LangAttrs::transfer_move() {
            return "The constructor that moves (`@move fn T(self, other: Self)`); on a parameter, `@move x: T` takes the argument by move"
        }

        if word == LangAttrs::open_enum() {
            return "The enum may hold any value of its underlying type: no checked `as`, no niche"
        }

        if word == LangAttrs::implicit_conversion() {
            return "Lets a conversion operator (`fn op as`) apply without `as`"
        }

        if word == LangAttrs::no_unwind() {
            return "The older spelling of `@unwind(never)`"
        }

        if word == LangAttrs::unwind() {
            return "Let a C++ exception pass through; `@unwind(never)` says none leaves, even under `-funwind`"
        }

        if word == LangAttrs::must_use() {
            return "Warn when a call statement drops the function's result; `var _ = f()` keeps it on purpose"
        }

        if word == LangAttrs::param_inout() {
            return "`@inout x: T`: the parameter is the caller's object, written back"
        }

        if word == LangAttrs::likely() {
            return "The condition is expected to be true (before `if`, or before `else`)"
        }

        if word == LangAttrs::unlikely() {
            return "The condition is expected to be false (before `if`, or before `else`)"
        }

        if word == LangAttrs::unpredictable() {
            return "The condition follows no pattern a branch predictor learns (before `if`)"
        }

        if word == LangAttrs::unchecked() {
            return "An import in a branch the target does not take is neither resolved nor loaded (before `eval if`)"
        }

        if word == LangAttrs::assume() {
            return "The optimizer may take `cond` as true from here on (undefined behaviour if it is false)"
        }

        if word == LangAttrs::hot_path() {
            return "The function runs often: optimize it for speed"
        }

        if word == LangAttrs::cold_path() {
            return "The function runs rarely: optimize it for size and keep it out of the way"
        }

        if word == LangAttrs::pure_fn() {
            return "The result depends only on the inputs and memory the function can read; it writes nothing else"
        }

        if word == LangAttrs::preserve_most() {
            return "The callee saves nearly every general-purpose register (`priv` functions)"
        }

        if word == LangAttrs::preserve_all() {
            return "As `@preserve_most`, and the floating-point and vector registers too (`priv` functions)"
        }

        if word == LangAttrs::preserve_none() {
            return "The callee saves nothing: tail-call-heavy dispatch (`priv` functions)"
        }

        if word == LangAttrs::packed() {
            return "Remove padding between members"
        }

        if word == LangAttrs::relocatable() {
            return "Pass and return the record in registers where its layout allows; a by-value parameter is destroyed by the callee"
        }

        if word == LangAttrs::align() {
            return "Set the minimum alignment to N bytes"
        }

        if word == LangAttrs::pack() {
            return "Cap every member's alignment at N bytes; '@pack(1)' is '@packed'"
        }

        if word == LangAttrs::fieldwidth() {
            return "Store an integer, bool or plain enum field in N bits"
        }

        if word == LangAttrs::overlap() {
            return "Mark a zero-sized field that shares storage with the next field"
        }

        if word == LangAttrs::layout() {
            return "Store the fields in the order they are declared in"
        }

        if word == LangAttrs::deprecated() {
            return "Mark a declaration as deprecated: a warning at every use"
        }

        if word == LangAttrs::no_warn() {
            return "Suppress a compiler warning inside the declaration"
        }

        if word == LangAttrs::create() {
            return "Allocate a `T` and construct it in place, as `T(args)` would"
        }

        if word == LangAttrs::destroy() {
            return "Destroy and free what `p` points at: sugar for `destroy(p)`"
        }

        if word == LangAttrs::try_create() {
            return "Allocate and construct a `T`; raises `AllocError` when the allocator fails"
        }

        if word == LangAttrs::alloc() {
            return "Allocate storage for a `T`, or bytes, with nothing constructed"
        }

        if word == LangAttrs::alloc_zeroed() {
            return "Allocate zeroed bytes"
        }

        if word == LangAttrs::free() {
            return "Give storage back without running a destructor"
        }

        if word == LangAttrs::resize() {
            return "Grow or shrink a block of bytes; the block may move"
        }

        if word == LangAttrs::resize_in_place() {
            return "Grow or shrink a block of bytes in place; false when it cannot"
        }

        if word == LangAttrs::line() {
            return "The next line is reported as line N; a line of its own"
        }

        if word == LangAttrs::file() {
            return "The lines after it are reported in this file; a line of its own"
        }

        if word == LangAttrs::global_allocator() {
            return "The program's global allocator is `A`; a line of its own at file scope"
        }

        if word == LangAttrs::allocator() {
            return "Allocations in this function or block, and in everything it calls, come from `A` until it ends; on a class or struct, each object owns an arena of `A` that its methods allocate from"
        }

        if word == LangAttrs::no_inline() {
            return "Never inline the function"
        }

        if word == LangAttrs::always_inline() {
            return "Inline every call of the function; a call that cannot be inlined is an error"
        }

        if word == LangAttrs::export_fn() {
            return "Also define the function as the unmangled C symbol `name`; on wasm, export it from the module under that name"
        }

        if word == LangAttrs::handler_attr() {
            return "The program's handler of one kind: oom is `fn (size: usize, align: usize) -> !`, or `-> bool` where true tries the allocation again; crash is `fn (msg: *const u8, len: usize, code: i32) -> !`, given the message bytes and the exit status; signal is `fn (msg: *const u8, len: usize, signal: i32) -> !`, given the message bytes and the signal number"
        }

        if word == LangAttrs::init_priority() {
            return "Initialize the global ahead of every global with a larger N or none: N from 401 to 65534"
        }

        if word == LangAttrs::unavailable() {
            return "Make every use of the function or eval constant a compile error that names the reason"
        }

        if word == LangAttrs::link_section() {
            return "Place the free function or global variable in the linker section `name`"
        }

        return ""
    }
}

/// The five static functions a `@global_allocator(A)` class
/// provides, in the order the forwarders are written
/// (EmitIR::_global_allocator) and checked (ConformanceChecking).
/// Each is also a C symbol, LowerTargets::global_alloc_symbol: an
/// ABI with Lib/rt/global_alloc.h, which defines all five weakly.
pub enum GlobalAllocFn derives u8 { Alloc = 0, Free, Resize, Realloc, AllocZeroed, COUNT }

/// The process status of a Kairo crash that is not a panic: a failed
/// `assert`, out of memory (the C++ operators' hook, InterfaceEmitter, and
/// Lib/builtin/alloc_raw.k's default_oom both use it). SIGABRT's shell status.
pub
const ABORT_EXIT_CODE: i32 = 134

/// The alloc.k functions (and, last, classes) the allocation attributes
/// stand for: one per row target of Sema::Expand::AllocAttrTable, then what
/// `@allocator` expands to. Bound from alloc.k's own TU
/// (NameResolution::fill_lang_items) into WellKnownDecls, so a use needs no
/// import and a user function of the same name cannot capture it. An entry
/// may hold several overloads (`free_storage` takes a pointer, an
/// Uninitialized<T> or an UninitializedSlice<T>): the call typer chooses
/// among them by the operand's type.
pub enum AllocFn derives u8 {
    Create = 0,
    CreateIn,
    TryCreate,
    TryCreateIn,
    Destroy,
    DestroyWith,
    AllocStorage,
    AllocIn,
    CreateSlice,
    CreateSliceIn,
    FreeStorage,
    FreeStorageWith,
    AllocRaw,
    AllocBytes,
    AllocRawZeroed,
    AllocZeroed,
    FreeRaw,
    FreeBytes,
    ResizeRaw,
    ResizeBytes,
    ResizeRawInPlace,
    ResizeInPlace,
    /// The block `@create` / `@try_create` (and their `in:` forms) build
    /// the object in: the compiler writes the construction itself
    /// (AllocSugarDesugar), so Create .. TryCreateIn are only recognized,
    /// to reject a call by name, as are CreateSlice / CreateSliceIn.
    CreateStorage,
    CreateStorageIn,
    TryCreateStorage,
    TryCreateStorageIn,
    /// The classes `@allocator(A)` stands for: the guard a
    /// function or block opens; on a class or struct, the first and last
    /// fields it gets (the arena and the end of its life), and the guard
    /// each of its methods opens over the first.
    Scope,
    ObjectArena,
    ObjectArenaEnd,
    ObjectArenaScope,
    /// What an allocation that does not report failure calls after
    /// AllocRaw returned null: the program's `@handler(oom)`, then the crash
    /// family, retrying AllocRaw. With AllocRaw and FreeRaw, a runtime
    /// array's heap path (Interop::_rta_helpers).
    AllocRawAfterOom,
    COUNT, ///< keep last.
}

/// How many overloads one AllocFn entry may hold.
pub
const ALLOC_FN_OVERLOADS: usize = 4

/// The function's name as alloc.k declares it.
pub fn alloc_fn_name(k: AllocFn) -> string {
    match k {
        case AllocFn::Create {
            return "create"
        } case AllocFn::CreateIn {
            return "create_in"
        } case AllocFn::TryCreate {
            return "try_create"
        } case AllocFn::TryCreateIn {
            return "try_create_in"
        } case AllocFn::Destroy {
            return "destroy"
        } case AllocFn::DestroyWith {
            return "destroy_with"
        } case AllocFn::AllocStorage {
            return "alloc_storage"
        } case AllocFn::AllocIn {
            return "alloc_in"
        } case AllocFn::CreateSlice {
            return "create_slice"
        } case AllocFn::CreateSliceIn {
            return "create_slice_in"
        } case AllocFn::FreeStorage {
            return "free_storage"
        } case AllocFn::FreeStorageWith {
            return "free_storage_with"
        } case AllocFn::AllocRaw {
            return "alloc_raw"
        } case AllocFn::AllocBytes {
            return "alloc_bytes"
        } case AllocFn::AllocRawZeroed {
            return "alloc_raw_zeroed"
        } case AllocFn::AllocZeroed {
            return "alloc_zeroed"
        } case AllocFn::FreeRaw {
            return "free_raw"
        } case AllocFn::FreeBytes {
            return "free_bytes"
        } case AllocFn::ResizeRaw {
            return "resize_raw"
        } case AllocFn::ResizeBytes {
            return "resize_bytes"
        } case AllocFn::ResizeRawInPlace {
            return "resize_raw_in_place"
        } case AllocFn::ResizeInPlace {
            return "resize_in_place"
        } case AllocFn::CreateStorage {
            return "__builtin_create_storage"
        } case AllocFn::CreateStorageIn {
            return "__builtin_create_storage_in"
        } case AllocFn::TryCreateStorage {
            return "__builtin_try_create_storage"
        } case AllocFn::TryCreateStorageIn {
            return "__builtin_try_create_storage_in"
        } case AllocFn::Scope {
            return "__builtin_set_scoped_allocator"
        } case AllocFn::ObjectArena {
            return "__builtin_set_scoped_allocator_arena"
        } case AllocFn::ObjectArenaEnd {
            return "__builtin_set_scoped_allocator_arena_end"
        } case AllocFn::ObjectArenaScope {
            return "__builtin_set_scoped_allocator_arena_scope"
        } case AllocFn::AllocRawAfterOom {
            return "alloc_raw_after_oom"
        } case AllocFn::COUNT {
            return ""
        }
    }
}

/// Lib/builtin/base/alloc.k's names that the compiler reads.
/// Not lang items (only destroy is, for the
/// sugar: WellKnownType::Destroy): the builtin root re-exports none of
/// alloc.k, so each is matched by spelling AND by the builtin fid of the
/// declaration found, never by spelling alone.
pub class AllocNames {
    /// `static fn op new(...)` / `static fn op delete(...)` on a class: its
    /// own allocator, which Kairo rejects (SC149E). The parser still
    /// declares them under the Allocator interface's member names so the
    /// head hoists; ClassAllocatorCheck reports each.
    pub static fn op_new_word() -> string {
        return "new"
    }

    pub static fn alloc_member() -> string {
        return "alloc"
    }

    pub static fn free_member() -> string {
        return "free"
    }

    /// The global allocator's function `k`, by the name A declares it
    /// under (ConformanceChecking looks each up; the forwarders call it).
    pub static fn global_alloc_member(k: GlobalAllocFn) -> string {
        match k {
            case GlobalAllocFn::Alloc {
                return AllocNames::alloc_member()
            } case GlobalAllocFn::Free {
                return AllocNames::free_member()
            } case GlobalAllocFn::Resize {
                return "resize"
            } case GlobalAllocFn::Realloc {
                return "realloc"
            } case GlobalAllocFn::AllocZeroed {
                return "alloc_zeroed"
            } case GlobalAllocFn::COUNT {
                return ""
            }
        }
    }

    /// How many parameters member `k` takes: `(size, align)`, with the
    /// block in front for `free`, and the block and its old size for
    /// `resize` and `realloc`.
    pub static fn global_alloc_arity(k: GlobalAllocFn) -> usize {
        match k {
            case GlobalAllocFn::Alloc {
                return 2
            } case GlobalAllocFn::Free {
                return 3
            } case GlobalAllocFn::Resize {
                return 4
            } case GlobalAllocFn::Realloc {
                return 4
            } case GlobalAllocFn::AllocZeroed {
                return 2
            } case GlobalAllocFn::COUNT {
                return 0
            }
        }
    }

    /// alloc.k's allocation calls, by spelling.
    pub static fn destroy() -> string {
        return "destroy"
    }

    pub static fn in_suffix() -> string {
        return "_in"
    }

    /// __builtin_set_scoped_allocator_arena's and __builtin_set_scoped_allocator_arena_end's method that takes over another
    /// object's arena: what a `@move` constructor of an `@allocator`
    /// record starts with (ScopedArenaMethods).
    pub static fn arena_take() -> string {
        return "take"
    }

    /// What ScopeEscapeCheck tracks: the scope guard, and the calls whose
    /// result comes from the allocator in effect.
    pub static fn scope_guard() -> string {
        return alloc_fn_name(AllocFn::Scope)
    }

    pub static fn create_slice() -> string {
        return "create_slice"
    }

    pub static fn alloc_raw() -> string {
        return "alloc_raw"
    }

    pub static fn resize_raw() -> string {
        return "resize_raw"
    }

    pub static fn alloc_storage() -> string {
        return alloc_fn_name(AllocFn::AllocStorage)
    }

    pub static fn alloc_raw_zeroed() -> string {
        return alloc_fn_name(AllocFn::AllocRawZeroed)
    }

    /// alloc_raw.k's out-of-memory path: what every allocation that does
    /// not report failure calls when its block is null (`oom_retry`, which
    /// returns for another try), and the form that never returns. A
    /// function that reaches either can run out of memory (HandlerCheck).
    pub static fn oom_retry() -> string {
        return "oom_retry"
    }

    pub static fn oom() -> string {
        return "oom"
    }
}

/// The builtin library's crash entries (base/intrinsics.k), by name: every
/// member of the crash family ends in one of the first two, and a program
/// that ends itself by a signal in the third. Each calls the program's
/// handler of its kind when it has one (HandlerCheck reads a call of one
/// as "can crash" / "raises a signal").
pub class CrashNames {
    pub static fn crash() -> string {
        return "__builtin_crash"
    }

    pub static fn crash_abort() -> string {
        return "__builtin_crash_abort"
    }

    pub static fn signal() -> string {
        return "__builtin_signal"
    }
}

/// The `name!(...)` forms the PARSER owns although they are spelled
/// like macro calls. The preprocessor recognizes them by the same
/// spelling to pass them through raw (Preprocessor::_detect_invocation),
/// and StmtParse / ExprParse match them; two layers, one row each.
pub class LangIntrinsics {
    /// `label!(name)` / `jump!(name)`: StmtParse, lowered by LabelLowering.
    pub static fn label() -> string {
        return "label"
    }

    pub static fn jump() -> string {
        return "jump"
    }

    /// `unwrap!(expr)`: ExprParse; its operand stays an ordinary expression.
    pub static fn unwrap() -> string {
        return "unwrap"
    }

    /// `defined!(NAME)` the preprocessor's table could not answer: ExprParse
    /// asks clang's macros.
    pub static fn defined() -> string {
        return "defined"
    }

    /// The type facts (Compiler/Spec/Eval.md#deferred-conditions): their operand is a TYPE, which only
    /// the parser can tell from a value. TypeTraitKind maps them both ways
    /// (type_trait_of / type_trait_spelling).
    pub static fn is_trivially_copyable() -> string {
        return "is_trivially_copyable"
    }

    pub static fn is_trivially_destructible() -> string {
        return "is_trivially_destructible"
    }

    /// Every intrinsic name above, one per index, then "" past the last
    /// (for tooling that lists them, as LangMacros::known).
    pub static fn known(i: usize) -> string {
        match i {
            case 0 {
                return LangIntrinsics::label()
            } case 1 {
                return LangIntrinsics::jump()
            } case 2 {
                return LangIntrinsics::unwrap()
            } case 3 {
                return LangIntrinsics::defined()
            } case 4 {
                return LangIntrinsics::is_trivially_copyable()
            } case 5 {
                return LangIntrinsics::is_trivially_destructible()
            } default {
                return ""
            }
        }
    }

    /// How intrinsic `word` is written, and one line on what it does.
    pub static fn usage(const word: string) -> string {
        if word == LangIntrinsics::label() {
            return "label!(name)"
        }

        if word == LangIntrinsics::jump() {
            return "jump!(name)"
        }

        if word == LangIntrinsics::unwrap() {
            return "unwrap!(expr)"
        }

        if word == LangIntrinsics::defined() {
            return "defined!(name)"
        }

        if word == LangIntrinsics::is_trivially_copyable() {
            return "is_trivially_copyable!(T)"
        }

        if word == LangIntrinsics::is_trivially_destructible() {
            return "is_trivially_destructible!(T)"
        }

        return ""
    }

    pub static fn summary(const word: string) -> string {
        if word == LangIntrinsics::label() {
            return "Declare a jump target"
        }

        if word == LangIntrinsics::jump() {
            return "Jump to a label"
        }

        if word == LangIntrinsics::unwrap() {
            return "Force-unwrap a nullable; aborts the program on null"
        }

        if word == LangIntrinsics::defined() {
            return "`true` if a macro with the given name exists"
        }

        if word == LangIntrinsics::is_trivially_copyable() {
            return "`true` when a `T` is copied as its bytes"
        }

        if word == LangIntrinsics::is_trivially_destructible() {
            return "`true` when destroying a `T` runs no code"
        }

        return ""
    }
}

/// The preprocessor's builtin `name!(...)` macros. Preprocessor
/// dispatches on these (_try_builtin) AND reserves them against a
/// user definition (_is_builtin_name); both lists read these rows, so
/// a builtin cannot be dispatched without being reserved. `defined!`
/// is LangIntrinsics::defined: the preprocessor answers it when its
/// table can, the parser otherwise.
pub class LangMacros {
    // source location
    pub static fn file() -> string {
        return "file"
    }

    pub static fn line() -> string {
        return "line"
    }

    pub static fn column() -> string {
        return "column"
    }

    pub static fn module_path() -> string {
        return "module_path"
    }

    // argument manipulation
    pub static fn count() -> string {
        return "count"
    }

    pub static fn first() -> string {
        return "first"
    }

    pub static fn last() -> string {
        return "last"
    }

    pub static fn rest() -> string {
        return "rest"
    }

    pub static fn butlast() -> string {
        return "butlast"
    }

    // token manipulation
    pub static fn paste() -> string {
        return "paste"
    }

    pub static fn stringify() -> string {
        return "stringify"
    }

    pub static fn unstringify() -> string {
        return "unstringify"
    }

    // deferred code generation
    pub static fn crash() -> string {
        return "crash"
    }

    pub static fn todo() -> string {
        return "todo"
    }

    pub static fn unreachable() -> string {
        return "unreachable"
    }

    pub static fn unreachable_unchecked() -> string {
        return "unreachable_unchecked"
    }

    pub static fn unique_id() -> string {
        return "unique_id"
    }

    pub static fn include() -> string {
        return "include"
    }

    pub static fn embed_str() -> string {
        return "embed_str"
    }

    pub static fn embed() -> string {
        return "embed"
    }

    // diagnostics
    pub static fn compile_error() -> string {
        return "compile_error"
    }

    pub static fn compile_warn() -> string {
        return "compile_warn"
    }

    pub static fn compile_note() -> string {
        return "compile_note"
    }

    /// Every builtin macro name above, one per index, then "" past the
    /// last. For tooling that lists them (the language server's
    /// completion): a row added above is added here.
    pub static fn known(i: usize) -> string {
        match i {
            case 0 {
                return LangMacros::file()
            } case 1 {
                return LangMacros::line()
            } case 2 {
                return LangMacros::column()
            } case 3 {
                return LangMacros::module_path()
            } case 4 {
                return LangMacros::count()
            } case 5 {
                return LangMacros::first()
            } case 6 {
                return LangMacros::last()
            } case 7 {
                return LangMacros::rest()
            } case 8 {
                return LangMacros::butlast()
            } case 9 {
                return LangMacros::paste()
            } case 10 {
                return LangMacros::stringify()
            } case 11 {
                return LangMacros::unstringify()
            } case 12 {
                return LangMacros::todo()
            } case 13 {
                return LangMacros::unreachable()
            } case 14 {
                return LangMacros::unreachable_unchecked()
            } case 15 {
                return LangMacros::unique_id()
            } case 16 {
                return LangMacros::include()
            } case 17 {
                return LangMacros::embed_str()
            } case 18 {
                return LangMacros::embed()
            } case 19 {
                return LangMacros::compile_error()
            } case 20 {
                return LangMacros::compile_warn()
            } case 21 {
                return LangMacros::compile_note()
            } case 22 {
                return LangMacros::crash()
            } default {
                return ""
            }
        }
    }

    /// `word` is a builtin a macro of the same name may shadow: the PP
    /// expands it only when no macro of that name resolves at the use, and
    /// a definition of that name is no redefinition of a builtin. Every
    /// other row is reserved and dispatched before any user macro.
    pub static fn shadowable(const word: string) -> bool {
        return word == LangMacros::crash()
    }

    /// How builtin macro `word` is invoked, with its parameters named
    /// (macros-builtin.mdx); "" for a word that is no row.
    pub static fn usage(const word: string) -> string {
        if word == LangMacros::file() {
            return "file!"
        }

        if word == LangMacros::line() {
            return "line!"
        }

        if word == LangMacros::column() {
            return "column!"
        }

        if word == LangMacros::module_path() {
            return "module_path!"
        }

        if word == LangMacros::count() {
            return "count!(...args)"
        }

        if word == LangMacros::first() {
            return "first!(...args)"
        }

        if word == LangMacros::last() {
            return "last!(...args)"
        }

        if word == LangMacros::rest() {
            return "rest!(...args)"
        }

        if word == LangMacros::butlast() {
            return "butlast!(...args)"
        }

        if word == LangMacros::paste() {
            return "paste!(a, b)"
        }

        if word == LangMacros::stringify() {
            return "stringify!(a)"
        }

        if word == LangMacros::unstringify() {
            return "unstringify!(s)"
        }

        if word == LangMacros::crash() {
            return "crash!(msg)"
        }

        if word == LangMacros::todo() {
            return "todo!(msg)"
        }

        if word == LangMacros::unreachable() {
            return "unreachable!(msg)"
        }

        if word == LangMacros::unreachable_unchecked() {
            return "unreachable_unchecked!"
        }

        if word == LangMacros::unique_id() {
            return "unique_id!(tag)"
        }

        if word == LangMacros::include() {
            return "include!(path)"
        }

        if word == LangMacros::embed_str() {
            return "embed_str!(path)"
        }

        if word == LangMacros::embed() {
            return "embed!(path)"
        }

        if word == LangMacros::compile_error() {
            return "compile_error!(msg)"
        }

        if word == LangMacros::compile_warn() {
            return "compile_warn!(msg)"
        }

        if word == LangMacros::compile_note() {
            return "compile_note!(msg)"
        }

        return ""
    }

    /// One line on what builtin macro `word` does (macros-builtin.mdx).
    pub static fn summary(const word: string) -> string {
        if word == LangMacros::file() {
            return "The current file's path, a string literal"
        }

        if word == LangMacros::line() {
            return "The current line number, an integer literal"
        }

        if word == LangMacros::column() {
            return "The current column number, an integer literal"
        }

        if word == LangMacros::module_path() {
            return "The current module path, a string literal"
        }

        if word == LangMacros::count() {
            return "The number of arguments"
        }

        if word == LangMacros::first() {
            return "The first argument"
        }

        if word == LangMacros::last() {
            return "The last argument"
        }

        if word == LangMacros::rest() {
            return "Every argument except the first"
        }

        if word == LangMacros::butlast() {
            return "Every argument except the last"
        }

        if word == LangMacros::paste() {
            return "Paste identifier tokens into one identifier"
        }

        if word == LangMacros::stringify() {
            return "Convert a token to a string literal"
        }

        if word == LangMacros::unstringify() {
            return "Convert a string literal back to tokens"
        }

        if word == LangMacros::crash() {
            return "End the process with an optional message; never returns"
        }

        if word == LangMacros::todo() {
            return "A placeholder that crashes at run time, with an optional message"
        }

        if word == LangMacros::unreachable() {
            return "Assert that a code path is unreachable (crashes if reached)"
        }

        if word == LangMacros::unreachable_unchecked() {
            return "Optimizer hint: the path is dead (undefined behaviour if reached)"
        }

        if word == LangMacros::unique_id() {
            return "Generate a unique identifier"
        }

        if word == LangMacros::include() {
            return "Paste a file's contents as tokens"
        }

        if word == LangMacros::embed_str() {
            return "A file's contents as a string literal"
        }

        if word == LangMacros::embed() {
            return "A file's contents as a byte array (`[byte]`)"
        }

        if word == LangMacros::compile_error() {
            return "Emit a compile error with the given message"
        }

        if word == LangMacros::compile_warn() {
            return "Emit a compile warning"
        }

        if word == LangMacros::compile_note() {
            return "Emit a compile note"
        }

        return ""
    }
}

/// The invented C++ name fragments. Nothing else in the compiler
/// carries a copy of any string here.
///
/// \par Where a row stops
///   A helper InterfaceEmitter writes as one piece of text (`__kairo_fn`,
///   `__kairo_slot`, the panic API) keeps its PRIVATE names in that text:
///   its template parameters, locals and the members nothing outside the
///   text names (`__b`, `__ops`, `__f`). They have one writer by
///   construction. The moment another emitter names one (EmitIR calling a
///   slot's `set`), it becomes a row (ctor_slot_set), as every member
///   below did.
/// A runtime-support template a lowering calls by name, with no Kairo
/// declaration behind it (CallExpr::helper_call).
pub enum PreambleHelper derives u8 {
    None,
    /// `__kairo_mv(m)`: a field stored in its member wrapper, as its value
    MemberValue,
    /// `__kairo_zix<T>(i)`: a pointer step of `i`, 0 where T is zero-sized
    Step,
    /// `__builtin_is_nullable<T>()` of a T that depends on a generic
    /// parameter: C++ answers it per instance (LowerTargets::nullable_probe).
    /// Spelled as that requires-expression, not as a call.
    IsNullable,
    /// `__kairo_atomic_load<o>(p)`: the value of the atomic place at `p`.
    /// This one and all to AtomicFetchMin are an atomic place's
    /// (AtomicLowering); is_atomic_helper reads the order. `o` is the memory
    /// order, SeqCst where the argument is left out.
    AtomicLoad,
    /// `__kairo_atomic_store<o>(p, v)`: writes `v` and yields it
    AtomicStore,
    /// `__kairo_atomic_exchange<o>(p, v)`: writes `v` and yields the value it
    /// replaced
    AtomicExchange,
    /// `__kairo_atomic_cas<o>(p, e, v)`: writes `v` if the place holds `*e`,
    /// else sets `*e` to the value found; yields whether it wrote. `o` is
    /// LowerTargets::atomic_orders
    AtomicCas,
    /// AtomicCas that may fail although the values are equal: a loop's
    AtomicCasWeak,
    /// `__kairo_atomic_fetch_add<o>(p, v)`: one update, yields the value before
    /// it; of a pointer, `v` is a count of elements
    AtomicFetchAdd,
    AtomicFetchSub,
    AtomicFetchAnd,
    AtomicFetchOr,
    AtomicFetchXor,
    AtomicFetchMax,
    AtomicFetchMin,
    /// `__kairo_rta_len(e)`: an extent as written, checked and as a usize.
    /// This one and all below are a runtime array's (RuntimeArrayLowering);
    /// is_runtime_array_helper reads the order.
    RtaLen,
    /// `__kairo_rta_total(m, n)`: the elements of `m` rows of `n`, checked
    RtaTotal,
    /// `__kairo_rta_fits<T>(n)`: the frame takes `n` elements
    RtaFits,
    /// `__kairo_rta_room<T>(st, n)`: the frame bytes they need, 0 without `st`
    RtaRoom,
    /// RtaFits for an `n` Sema folded: the cap alone, no room check under it
    RtaFoldFits,
    /// RtaRoom for an `n` Sema folded: a constant, never 0
    RtaFoldRoom,
    /// `__kairo_rta_own<T>(st, sto, n)`: the owner of `n` default-built
    /// elements, in the frame storage `sto` with `st` and on the heap
    /// without; `own<T>(n)` is always on the heap
    RtaOwn,
    /// RtaOwn with no element built: a fill loop or the program builds them
    RtaOwnRaw,
    /// `__kairo_rta_rows<T>(st, sto, m, n, m * n)`, `rows<T>(m, n, m * n)`:
    /// RtaOwn for `m` rows of `n`
    RtaRows,
    RtaRowsRaw,
    /// `__kairo_gra<T>(n)`: the owner a static, thread or global array is
    RtaGlobal,
    /// `__kairo_rta_more(a)`: `a` has an element no one has built yet
    RtaMore,
    /// `__kairo_rta_next(a)`: where that element goes, for a `::new`
    RtaNext,
    /// `__kairo_rta_step(a)`: it is built, and `a` destroys it from here on
    RtaStep,
    /// `__kairo_rta_count(a)`: the length of `a`, an owner, rows or a view
    RtaCount,
    /// `__kairo_rta_size(a)`: the bytes its elements take, every row's
    RtaSize,
    /// `kairo_rt_array_bytes(n, size)`: `n * size`, overflow-checked
    RtaBytes,
    /// `__kairo_rta_checked(a)`: `a` with a `[i]` that checks `i` against
    /// its length; `a` is evaluated once
    RtaChecked,
    /// `__kairo_rta_arg(have, need, text)`: a runtime-array argument has the
    /// length its parameter needs, else the program crashes with `text`
    /// between the two
    RtaArg,
    /// `__kairo_rta_ffi_arg<T>(a, need, text)`: the view of `a`, after
    /// `RtaArg` on its length
    RtaFfiArg,
    /// `__kairo_rta_ffi_data(v)`: the data pointer of view `v`, what an
    /// `ffi "c"` function takes for it
    RtaFfiData,
    /// `__kairo_rta_ffi_view(d, n)`: the view of `n` elements at `d`, the
    /// parameter as the body of an `ffi "c"` function reads it
    RtaFfiView,
}

/// `h`'s text is the atomic block (Helpers::_atomic_block).
pub fn is_atomic_helper(h: PreambleHelper) -> bool {
    return (h as u8) >= (PreambleHelper::AtomicLoad as u8)
        && (h as u8) <= (PreambleHelper::AtomicFetchMin as u8)
}

/// `h`'s text is the runtime-array block (Interop::_rta_helpers).
pub fn is_runtime_array_helper(h: PreambleHelper) -> bool {
    return (h as u8) >= (PreambleHelper::RtaLen as u8)
}

pub class LowerTargets {
    /// # Operators C++ cannot spell (writer: Speller::operator_name)

    /// `fn op in (self, x: T) -> bool`: containment.
    pub static fn op_contains() -> string {
        return "__kairo_contains"
    }

    /// `fn op in (self) -> yield T`: iteration; IterLowering's output calls it.
    pub static fn op_iter()     -> string {
        return "__kairo_iter"
    }

    /// `fn op ^^`: exponentiation; not overloadable in C++.
    pub static fn op_pow()      -> string {
        return "__kairo_pow"
    }

    /// `fn op await`.
    pub static fn op_await()    -> string {
        return "__kairo_await"
    }

    /// `fn op spawn`.
    pub static fn op_spawn()    -> string {
        return "__kairo_spawn"
    }

    /// `fn op thread`.
    pub static fn op_thread()   -> string {
        return "__kairo_thread"
    }

    /// `fn op panic (const self) -> string`: an error's message (Compiler/Spec/Panic.md
    /// §1.5); the C++ view's `what()` calls it.
    pub static fn op_panic()    -> string {
        return "__kairo_op_panic"
    }

    /// Whether `name` is an operator a Kairo type declares, under the name
    /// it is emitted with: one of the rows above, or an extension or
    /// witness operator (`__kairo_op_*`). A user's code, though spelled
    /// with the reserved prefix.
    pub static fn is_operator_name(const name: string) -> bool {
        return name == LowerTargets::op_contains()
            || name == LowerTargets::op_iter()
            || name == LowerTargets::op_pow()
            || name == LowerTargets::op_await()
            || name == LowerTargets::op_spawn()
            || name == LowerTargets::op_thread()
            || name.starts_with(LowerTargets::ext_op_prefix())
    }

    /// # Operator lambdas (writer: Emit/Operators.k)

    /// The parameters and the temporary of the lambda a generic body's
    /// operator is emitted as when the operand's type may define only the
    /// compound form (`a + b` from `op +=`).
    pub static fn op_lambda_lhs() -> string {
        return "__ka"
    }

    pub static fn op_lambda_rhs() -> string {
        return "__kb"
    }

    pub static fn op_lambda_tmp() -> string {
        return "__kt"
    }

    /// An extension operator's receiver in its C++ definition. The static
    /// member takes `X&` (so its forwarder, the C++ operator, has the
    /// class-typed parameter [over.oper]/7 wants), and the body's first
    /// statement binds `self` to its address, so the body is emitted exactly
    /// as any other extension member's.
    pub static fn ext_self() -> string {
        return "__kairo_self"
    }

    /// An extension member's receiver as its C++ body sees it: the
    /// parameter of a non-operator member (InterfaceEmitter declares it,
    /// EmitIR defines it), the local an operator's body binds from
    /// ext_self, and every `self` and `[self]` capture EmitIR writes in
    /// that body. Not `__kairo_`-prefixed: it is Kairo's own keyword, which
    /// C++ does not reserve, so a body's `self` is spelled as written.
    pub static fn ext_receiver_name() -> string {
        return "self"
    }

    /// The `k-th` parameter of an extension operator's namespace-scope C++
    /// `operator<sym>` forwarder (InterfaceEmitter::_forwarder), receiver
    /// included, a postfix `++`/`--` dummy last.
    pub static fn forwarder_arg(k: usize) -> string {
        return f"__kairo_a{k}"
    }

    /// The leading empty pack of a generic function's deducing overload
    /// (InterfaceEmitter::_deducing_overload): a call that names template
    /// arguments fills it and so never picks the overload.
    pub static fn deduce_pack() -> string {
        return "__kairo_dd"
    }

    /// True where a `T` can be copied from a `T&`: the constraint of a
    /// deducing overload that copies (InterfaceEmitter::_value_param_helpers).
    pub static fn copyable_trait() -> string {
        return "__kairo_copyable"
    }

    /// # Witnesses (writer: EmitWitness)

    /// The `k-th` parameter of a witness member whose requirement leaves it
    /// unnamed (`fn op + (self, Self) -> Self`): C++ needs a name to forward.
    pub static fn witness_unnamed_param(k: usize) -> string {
        return f"__kairo_u{k}"
    }

    /// What a witness member names the `k`-th parameter of its requirement,
    /// written `nm` (`named`) at index `index`: EmitWitness declares it so,
    /// and a body built for the member (WitnessBodyLowering) reads it so.
    pub static fn witness_param(const nm: string, named: bool, index: usize, k: usize) -> string {
        if !named {
            return LowerTargets::witness_unnamed_param(k)
        }

        return LowerTargets::param_spelling(nm.copy(), index)
    }

    /// A parameter's spelling `nm` as the backend names it, `k` its
    /// position. A `_` parameter is a discard and binds no name, but
    /// forwarders, guards and default thunks still name the parameter, and
    /// two `_` in one C++ parameter list are a redefinition: it gets
    /// `__kairo_discard<k>`.
    pub static fn param_spelling(nm: string, k: usize) -> string {
        if LowerTargets::is_discard_spelling(nm) {
            return f"__kairo_discard{k}"
        }

        return nm
    }

    /// `nm` is a discard's spelling, `_` (param_spelling).
    pub static fn is_discard_spelling(const nm: string) -> bool {
        return nm == "_"
    }

    /// `<Interface>` + suffix: `Drawable_witness`, and the concept `Drawable_c`.
    pub static fn witness_suffix() -> string {
        return "_witness"
    }

    pub static fn concept_suffix() -> string {
        return "_c"
    }

    /// `<Interface>_witness` + this: the class template an interface's
    /// concept probes a generic associated type through, `template
    /// <template <class...> class> struct Appendable_witness_tt;`. Naming
    /// `Appendable_witness_tt<Appendable_witness<S>::template append>` is
    /// valid exactly when the witness of `S` declares the member template.
    pub static fn witness_probe_suffix() -> string {
        return "_tt"
    }

    /// The primary's and the concept's Self parameter: where a requirement's
    /// bare `Self` is spelled inside the witness (Compiler/Spec/Witnesses.md#the-c-shape).
    pub static fn witness_self() -> string {
        return "__kairo_Self"
    }

    /// The one member of a refused row's witness (ConformanceRow::refused).
    pub static fn witness_refused() -> string {
        return "__kairo_refused"
    }

    /// The extent parameter of the primary's array partial specializations.
    pub static fn witness_extent() -> string {
        return "__kairo_N"
    }

    /// The concept's requires-parameters: requirement `i`'s receiver, and
    /// the `k-th` argument across all requirements.
    pub static fn witness_recv(i: usize) -> string {
        return f"__kairo_r{i}"
    }

    pub static fn witness_arg(k: usize) -> string {
        return f"__kairo_a{k}"
    }

    /// A postfix `++`/`--` member's `int` dummy, forwarded as is.
    pub static fn witness_postfix() -> string {
        return "__kairo_pf"
    }

    /// A witness member's receiver parameter, and the receiver its body and
    /// its requires-gate call through (`self->m(...)`). Kairo's keyword, as
    /// ext_receiver_name.
    pub static fn witness_receiver_name() -> string {
        return "self"
    }

    /// The include guard around a witness definition in a header: every
    /// header that reaches one writes it, as a tuple record's. `key` is the
    /// witness and its Self, already an identifier (Speller::_path_ident).
    pub static fn witness_guard(const key: string) -> string {
        return "__KAIRO_W_" + key
    }

    /// The guard around an interface's concept in a header (tier 0, apart
    /// from the primary's tier-1 definition, so a guard of its own).
    pub static fn concept_guard(const key: string) -> string {
        return "__KAIRO_WC_" + key
    }

    /// # Array prvalues (writer: InterfaceEmitter; reader: EmitIR)

    /// `template <class T, decltype(sizeof(0)) N> using __kairo_array = T[N];`
    /// An alias, so it is never instantiated: `__kairo_array<int, 3>` IS
    /// `int[3]`, given a name a functional cast can use.
    pub static fn array_alias() -> string {
        return "__kairo_array"
    }

    /// The record a fixed array is held in as a template argument or as a
    /// pointee (`[i32; 2]` in `Box<[i32; 2]>`, `*[i32; 2]`):
    /// `__kairo_arr<E, N>`, one member `E v[N]`, same size, alignment and
    /// layout as the array. A C++ template instantiated at a raw array
    /// cannot return or take one by value, which every member of a generic
    /// class is instantiated with. A top-level local, field or parameter
    /// stays a raw array.
    pub static fn array_record() -> string {
        return "__kairo_arr"
    }

    /// `__kairo_arr_raw<E>::t`: E, or the raw array a record E is.
    pub static fn array_record_raw() -> string {
        return "__kairo_arr_raw"
    }

    /// `__kairo_arr_ptr(&a)`: an array's address as a pointer to its record,
    /// from a raw array's address (layout-identical reinterpret) or a
    /// record's (unchanged).
    pub static fn array_record_ptr() -> string {
        return "__kairo_arr_ptr"
    }

    /// `template <class A> struct __kairo_arr_cell { A v; };`: an aggregate
    /// over the raw array A, so `::new (p) __kairo_arr_cell<T[2]>{{x, y}}`
    /// builds each element in its place. The record's constructors take the
    /// elements by reference and would move every one.
    pub static fn array_cell() -> string {
        return "__kairo_arr_cell"
    }

    /// # Lane vectors and masks (writer: InterfaceEmitter; readers: Speller, EmitIR)

    /// `template <class T, int B> using __kairo_lv = T __attribute__((vector_size(B)));`
    /// the lane vector of B bytes of T. An alias: one type per shape, the
    /// GNU vector type C callers see.
    pub static fn lane_vec() -> string {
        return "__kairo_lv"
    }

    /// `template <class T, int B> struct __kairo_lm { __kairo_lv<T, B> v; };`
    /// a mask: a record of one field, so a mask and the integer vector it is
    /// stored as are two types to the backend's overloading.
    pub static fn lane_mask() -> string {
        return "__kairo_lm"
    }

    /// `template <class V, int A> struct [[gnu::packed, gnu::aligned(A)]] __kairo_ua { V v; };`
    /// an imported vector typedef whose alignment A is below the vector's own
    /// (`__m128i_u`): a record, so it and the lane type of the same shape are two
    /// types to the backend's templates, which drop a typedef's alignment.
    pub static fn under_aligned_vec() -> string {
        return "__kairo_ua"
    }

    /// The opaque type spelled `text` is an under-aligned imported vector: its
    /// text is the record's spelling, its only stable mark across modules.
    pub static fn is_under_aligned_vec(const text: string) -> bool {
        return text.starts_with("::" + LowerTargets::under_aligned_vec() + "<")
    }

    /// `using __kairo_lmk = void;` in the mask record: how a generic
    /// f-string hole tells a mask from any other record (fmt_dyn).
    pub static fn lane_mask_tag() -> string {
        return "__kairo_lmk"
    }

    /// `template <class V> struct __kairo_lr { V v; };` what a lane helper
    /// returns, read through `.v`. A helper is a baseline function called
    /// from functions built with `@target` too, and the backend refuses a
    /// vector wider than 128 bits passed or returned by value between a
    /// function with `avx` and one without, even an inlined one: the
    /// helpers take vectors by reference and return them in this record.
    pub static fn lane_ret() -> string {
        return "__kairo_lr"
    }

    /// The lane forms' helpers: `__kairo_l` + splat, any, all, bits, sh
    /// (a shift by a scalar count), shv (by a count vector), fi (float to
    /// integer lanes, saturating), min, max, abs, sqrt, fma, red (the
    /// reductions) and tree ('s order), lookup and its instruction
    /// forms pshufb, tbl and swizzle, q (the lane queries of a type
    /// parameter), the lane float routines (sffma, sfsqrt, sfpack, sfdiv,
    /// sfcmp, sfcvt, sfi2f, sff2i) and the eval forms built on them (fop,
    /// fopa, i2f, fcmp, fcv on scalars; vop, vopa, vcmp, vcv on lanes).
    pub static fn lane_helper(const form: string) -> string {
        return "__kairo_l" + form
    }

    /// The header guard around the lane helpers.
    pub static fn lane_guard() -> string {
        return "__KAIRO_LANES"
    }

    /// The header guard around the lane mask record alone, which a header
    /// that names a mask needs without any helper.
    pub static fn lane_mask_guard() -> string {
        return "__KAIRO_LANE_MASK"
    }

    /// The header guard around the eval float routines (`__kairo_lfop` and
    /// what it runs), which the lane helpers build on.
    pub static fn eval_float_guard() -> string {
        return "__KAIRO_EVAL_FLOAT"
    }

    /// # a generator's push form (writers: InterfaceEmitter, EmitIR)

    /// `template <class T> struct __kairo_each`: the body of a `for` over a
    /// generator, as the generator's push form takes it
    /// (Compiler/Spec/Codegen.md#push-form): a pointer to the body's lambda
    /// and the function that calls it with one yielded `T&`; true means go
    /// on.
    pub static fn gen_each() -> string {
        return "__kairo_each"
    }

    /// The include guard around the two push-form helpers in a header.
    pub static fn gen_each_guard() -> string {
        return "__KAIRO_GEN_EACH"
    }

    /// `template <class G, bool D> struct __kairo_gen_iter`: the input
    /// iterator a record's C++ `begin()` returns over its iteration `op in`,
    /// holding the generator `G`; `D` when the generator yields the
    /// element's address (`-> yield *T`), so `*it` is the element. Written
    /// with the push-form helpers, under their guard.
    pub static fn gen_iter() -> string {
        return "__kairo_gen_iter"
    }

    /// The sentinel `end()` returns: the iterator is at the end once its
    /// generator is done.
    pub static fn gen_end() -> string {
        return "__kairo_gen_end"
    }

    /// What C++ sees of a record's own `begin` / `end` member when an
    /// `op in` gives the record C++'s (OperatorFacts::cxx_range_renamed).
    pub static fn cxx_renamed(const name: string) -> string {
        return "_" + name
    }

    /// `template <class T> struct __kairo_at`: the yielded value's address
    /// under the name of the loop's hidden generator local, so the binders
    /// IterLowering wrote (`*it.current()`) read it unchanged.
    pub static fn gen_at() -> string {
        return "__kairo_at"
    }

    /// The push form's last parameter.
    pub static fn gen_sink() -> string {
        return "__kairo_f"
    }

    /// One push-form loop's body lambda and its parameter, `k` counting the
    /// loops of the function: a nested loop's may not shadow its outer one's.
    pub static fn gen_body(k: u32) -> string {
        return f"__kairo_pb{k}"
    }

    pub static fn gen_cur(k: u32) -> string {
        return f"__kairo_pc{k}"
    }

    /// A `return` out of a push-form loop body: the flag and the value the
    /// code after the loop checks.
    pub static fn gen_ret_flag() -> string {
        return "__kairo_pfr"
    }

    pub static fn gen_ret_val() -> string {
        return "__kairo_pfv"
    }

    /// # eval for / eval generators (writer: EmitIR; helpers: InterfaceEmitter)

    /// `template <class T, T... I> struct __kairo_iseq {}`: the index pack an
    /// `eval for` expands over (`__make_integer_seq<__kairo_iseq, ...>`).
    pub static fn eval_iseq() -> string {
        return "__kairo_iseq"
    }

    /// The include guard around those helpers in a header.
    pub static fn eval_helpers_guard() -> string {
        return "__KAIRO_EVAL_HELPERS"
    }

    /// The constexpr growable buffer an eval generator returns (`push`, `p`,
    /// `n`): transient compile-time allocation, freed before it escapes.
    pub static fn eval_buf() -> string {
        return "__kairo_eval_buf"
    }

    /// `__kairo_eval_arr<T, N>`: an eval generator's values, copied out of
    /// its buffer into a literal type a `static constexpr` can hold.
    pub static fn eval_arr() -> string {
        return "__kairo_eval_arr"
    }

    /// The members of those two EmitIR reads or calls: the buffer's storage,
    /// count and push (a generator's `yield`), the array's values. Plain
    /// names, as fn_value_own: members of a reserved type cannot collide.
    pub static fn eval_buf_data() -> string {
        return "p"
    }

    pub static fn eval_buf_count() -> string {
        return "n"
    }

    pub static fn eval_buf_push() -> string {
        return "push"
    }

    pub static fn eval_arr_values() -> string {
        return "v"
    }

    /// An eval generator's buffer local, which `yield` pushes into.
    pub static fn eval_yield_buf() -> string {
        return "__kairo_y"
    }

    /// One `eval for`'s pack and per-copy index.
    /// `d` is the nesting depth: an inner expansion's template parameters
    /// may not shadow an outer one's.
    pub static fn eval_for_pack(d: u32) -> string {
        return f"__kairo_K{d}"
    }

    pub static fn eval_for_index(d: u32) -> string {
        return f"__kairo_I{d}"
    }

    /// The per-copy constant of an `eval for` that binds no name.
    pub static fn eval_for_unused() -> string {
        return "__kairo_ef_unused"
    }

    /// A `return` out of an `eval for` copy: the flag and the value slot the
    /// code after the expansion checks.
    pub static fn eval_for_ret_flag() -> string {
        return "__kairo_efr"
    }

    pub static fn eval_for_ret_val() -> string {
        return "__kairo_efv"
    }

    /// An eval generator iterable's count and values, `k` counting them in
    /// the function.
    pub static fn eval_for_gen_n(k: usize) -> string {
        return f"__kairo_egn{k}"
    }

    pub static fn eval_for_gen(k: usize) -> string {
        return f"__kairo_eg{k}"
    }

    /// The eval generator IterLowering mints for the `k`th `eval for` of a
    /// file over a range of a Step type that is not an integer.
    pub static fn step_range_gen(k: usize) -> string {
        return f"__kairo_srg{k}"
    }

    /// `template <unsigned char... C> inline constexpr unsigned char
    /// __kairo_estr[] = {C..., 0};`: a string literal's bytes where C++
    /// reads them at compile time (Compiler/Spec/Eval.md#strings-at-compile-time). `"..."` is `const char[]`
    /// and the builtin string holds `const unsigned char*`, so the run-time
    /// spelling needs a `reinterpret_cast`, which is not a constant
    /// expression. Keyed on the bytes, so one literal is one object in every
    /// TU and header that spells it (an eval string's `data` is the same
    /// address everywhere, and a header body naming it is no ODR hazard),
    /// and no array has to be hoisted ahead of the body that names it.
    pub static fn eval_str() -> string {
        return "__kairo_estr"
    }

    /// The most bytes a compile-time literal spells as `__kairo_estr<...>`
    /// (Compiler/Spec/Eval.md#value-nodes, USER: a size switch). One template argument per byte is
    /// fine for names and messages; a multi-kilobyte literal (an
    /// `embed_str!` result, a table) would be a template with thousands of
    /// arguments and a mangled name to match. Above it the literal is one
    /// named array, eval_str_hashed.
    pub static fn eval_str_inline_max() -> usize {
        return 256
    }

    /// `inline constexpr unsigned char __kairo_estrh_<len>_<hash>[len + 1]`:
    /// a long compile-time literal's bytes, named for its content (FNV-1a
    /// over the bytes, eval_str_hash) and length, so the same literal is
    /// the same `inline` entity in every TU and header that writes it (no
    /// ODR hazard, one object after linking) and two different ones never
    /// share a name short of a 64-bit collision at equal length. At global
    /// scope, so `::` reaches it from any namespace.
    pub static fn eval_str_hashed(hash: u64, len: usize) -> string {
        return f"__kairo_estrh_{len}_" + hex64(hash)
    }

    /// `template <N> struct __kairo_slit_t { size_t cp; unsigned char
    /// b[N]; }`: a string literal of the two-word library as one read-only
    /// object, its codepoint count in the word before its bytes and a NUL
    /// after them. The string points at `b`.
    pub static fn lit_str_type() -> string {
        return "__kairo_slit_t"
    }

    pub static fn lit_str_type_guard() -> string {
        return "__KAIRO_SLIT_T"
    }

    /// The key under which InterfaceEmitter::estr_seen records that the
    /// struct template is written: no content hash is expected to be 0.
    pub static fn lit_str_type_key() -> u64 {
        return 0
    }

    /// The bytes member of lit_str_type.
    pub static fn lit_str_bytes() -> string {
        return "b"
    }

    /// `inline constexpr __kairo_slit_t<len + 1> __kairo_slit_<len>_<hash>`:
    /// one literal's object, named for its content as eval_str_hashed is,
    /// so equal literals are one object after linking and the empty one is
    /// shared by every use.
    pub static fn lit_str(hash: u64, len: usize) -> string {
        return f"__kairo_slit_{len}_" + hex64(hash)
    }

    pub static fn lit_str_guard(hash: u64, len: usize) -> string {
        return f"__KAIRO_SLIT_{len}_" + hex64(hash)
    }

    /// A header's guard around one eval_str_hashed definition: two Kairo
    /// headers in one C++ TU may both carry it.
    pub static fn eval_str_hashed_guard(hash: u64, len: usize) -> string {
        return f"__KAIRO_ESTRH_{len}_" + hex64(hash)
    }

    /// FNV-1a, 64 bits, over `n` bytes at `p`: eval_str_hashed's key.
    pub static fn eval_str_hash(p: kairo::std::ConstPtr<u8>, n: usize) -> u64 {
        var h: u64 = (0xcbf29ce484222325)
        for var i: usize = 0; i < n; ++i {
            h = h ^ (p[i] as u64)
            h = h * (0x100000001b3 as u64)
        }

        return h
    }

    /// # Extension scopes (writer: InterfaceEmitter; reader: Speller)

    /// `struct N::__kairo_ext_<X>`: every extension member of X declared in
    /// namespace N is a static member of it (Compiler/Spec/Generics.md#partial-selection).
    pub static fn ext_scope_prefix() -> string {
        return "__kairo_ext_"
    }

    /// A friend template declaration's own parameter names (InterfaceEmitter
    /// ::_friends): inside a generic record the befriended template's names
    /// could redeclare the record's ([temp.local]/6), so they get these.
    pub static fn friend_tparam(i: usize) -> string {
        return f"__kairo_ft{i}"
    }

    /// A namespace-scope variable whose initializer reaches a private
    /// member is initialized by calling this function, which its file's
    /// records befriend: a variable cannot be a friend (EmitIR::_global_var).
    pub static fn global_init_thunk(const name: string) -> string {
        return "__kairo_ginit_" + name
    }

    /// What every ext_op name starts with.
    pub static fn ext_op_prefix() -> string {
        return "__kairo_op_"
    }

    /// An extension operator's static-member name. A static member cannot be
    /// named `operator+`, so it gets a mnemonic, and a namespace-scope
    /// `operator+` forwarder (InterfaceEmitter) gives C++ callers the
    /// operator. `sym` is OperatorFacts' symbol, with `l`/`r` kept on
    /// `++`/`--` (an unmarked one is prefix). The operators with a name
    /// above (`in`, `^^`, `await`, `spawn`, `thread`) keep it and never
    /// reach here. "" for a symbol with no row; the caller ICEs.
    pub static fn ext_op(const sym: string) -> string {
        var p = LowerTargets::ext_op_prefix()
        if sym == "l++" {
            return p + "preinc"
        }

        if sym == "r++" {
            return p + "postinc"
        }

        if sym == "l--" {
            return p + "predec"
        }

        if sym == "r--" {
            return p + "postdec"
        }

        // Every other operator: the row of the symbol it is spelled with.
        var *t = operator_table()
        for var i: usize = 0; i < t->size(); ++i {
            if (*t)[i].ext.size() > 0 && (*t)[i].cxx == sym {
                return p + (*t)[i].ext
            }
        }

        return ""
    }

    /// A witness member's name for an `op []` requirement. A witness member
    /// is static, as an extension member is, but `op []` is member-only
    /// (OperatorSignatureCheck), so ext_op has no row for it: only the
    /// witness ever needs this name, and no forwarder goes with it.
    pub static fn witness_subscript() -> string {
        return "__kairo_op_index"
    }

    /// The witness member for an `op []=` requirement, beside
    /// witness_subscript's.
    pub static fn witness_subscript_set() -> string {
        return "__kairo_op_index_set"
    }

    /// The witness member for a setter requirement (`fn op []= (self, k: K,
    /// v: V)`), beside witness_subscript_set's: the two forms of `op []=`
    /// may both be required, so each has its own name.
    pub static fn witness_subscript_put() -> string {
        return "__kairo_op_index_put"
    }

    /// The C++ member names of a SPLIT subscript's forms (a type that
    /// declares `op []=`): `op []` is `__kairo_op_get`, the place form of
    /// `op []=` is `__kairo_op_set`. Kairo calls each by its own name, so clang never
    /// picks between them; C++ users get `operator[]` forwarders to them
    /// (InterfaceEmitter::_subscript_forwarders). A type with no `op []=`
    /// keeps `operator[]` itself, as before.
    pub static fn subscript_get() -> string {
        return "__kairo_op_get"
    }

    pub static fn subscript_set() -> string {
        return "__kairo_op_set"
    }

    /// The setter form of `op []=` (OperatorFacts::is_subscript_setter):
    /// a member of its own name, called by Kairo for a plain `x[k] = v`.
    /// It takes the value, so it is no `operator[]` and gets no forwarder.
    pub static fn subscript_put() -> string {
        return "__kairo_op_put"
    }

    /// A witness member's name for an `op as` requirement (an interpolation
    /// or a cast through a bound, Compiler/Spec/Generics.md#body-regimes). Like `op []` it has no
    /// extension row. `target` is the requirement's result type as one C++
    /// identifier: two `op as` requirements of one interface (to `string`
    /// and to `i32`) take the same parameters and differ only in what they
    /// return, which a static member (unlike `operator T`) cannot be
    /// overloaded on, so the result is in the name.
    pub static fn witness_conversion(const target: string) -> string {
        return "__kairo_op_as_" + target
    }

    /// `static constexpr unsigned __kairo_spec = k;` in the primary (0) and
    /// each partial specialization (1 + its registration index) of a
    /// template that has a `requires`-selected partial, and the
    /// `static_assert(X<A>::__kairo_spec == k)` beside an instance's explicit
    /// instantiation: Sema predicted k, C++ selected the body (Compiler/Spec/Generics.md#where-groups-on-generic-functions).
    pub static fn spec_tag() -> string {
        return "__kairo_spec"
    }

    /// The member alias a `@relocatable` record carries, naming the record
    /// itself. `__builtin_is_trivially_relocatable<T>()` reads it (Lib/rt
    /// intrinsics.h): C++26 calls no class with a user-provided move
    /// constructor or destructor trivially relocatable, `trivial_abi` or
    /// not, and the Microsoft C++ ABI has no `trivial_abi` record to ask.
    pub static fn relocatable_marker() -> string {
        return "__kairo_relocatable"
    }

    /// The static member function holding a record's `eval assert`s. Never
    /// called: a function body is a complete-class context, so the record's
    /// own `sizeof` is answered there, and an explicit instantiation of a
    /// generic record instantiates it, so each instance is checked.
    pub static fn eval_asserts() -> string {
        return "__kairo_eval_asserts"
    }

    /// # Materialized temporaries (writer: InterfaceEmitter; reader: EmitIR)

    /// `template <class T> constexpr auto __kairo_tmp(T&& t)`: the address of a
    /// prvalue's materialized temporary, valid to the end of the
    /// full-expression. ExtensionLowering's `materialize` `&` spells it.
    pub static fn tmp_addr() -> string {
        return "__kairo_tmp"
    }

    /// `template <class T> constexpr T const& __kairo_ro(T const& t)`: `t` as
    /// a lvalue no `T&` binds, whatever its type is spelled
    /// (EmitIR::_rival_open).
    pub static fn read_only() -> string {
        return "__kairo_ro"
    }

    pub static fn read_only_guard() -> string {
        return "__KAIRO_RO"
    }

    /// `__kairo_later{<closure>}`: a value its taker evaluates, by calling
    /// the closure once where the value is kept
    /// (UnaryOperatorExpr::deferred, a zero-sized field's default).
    pub static fn later() -> string {
        return "__kairo_later"
    }

    /// `__kairo_now(x)`: the value of a `__kairo_later`, built where the
    /// call's result is; any other `x` forwarded as it is.
    pub static fn later_now() -> string {
        return "__kairo_now"
    }

    /// `__kairo_fits<Z, A>`: `Z(__kairo_now(a))` is well-formed for an `a`
    /// of type A. A closure's prvalue fits a Z that cannot be moved.
    pub static fn later_fits() -> string {
        return "__kairo_fits"
    }

    /// `<cap>(<params>) -> T { `, the head of a closure whose call builds
    /// its value in place. noexcept unless -funwind, as every Kairo function
    /// is. always_inline: inlined late, the closure keeps its result in
    /// memory.
    pub static fn closure_head(const cap:    string,
                               const params: string,
                               unwind:       bool,
                               const ty:     string) -> string {
        var nx = if (unwind) => ("") else => "noexcept "
        return cap.copy() + "(" + params + ") " + LowerTargets::attr_always_inline() + nx + "-> " + ty + " { "
    }

    /// `<cap>() -> T { return `, closed by `; }`.
    pub static fn value_closure(const cap: string, unwind: bool, const ty: string) -> string {
        return LowerTargets::closure_head(cap, "", unwind, ty) + "return "
    }

    /// `template <class T> struct __kairo_nd { using type = T; }`: `typename
    /// __kairo_nd<P>::type` is P as a non-deduced context. An extension
    /// operator's C++ forwarder spells its other operands with it, so its
    /// template arguments come from the receiver alone, as Sema binds them.
    pub static fn nondeduced() -> string {
        return "__kairo_nd"
    }

    /// `template <class T, class B> concept __kairo_derives =
    /// __is_base_of(B, T)`: `T derives B` in a template head
    /// (Speller::derives_text). One concept for every head so clang's
    /// atomic constraints are identical across overloads, and `derives B &&
    /// X` subsumes `derives B` ([temp.constr.atomic]/2) as Sema orders it.
    pub static fn derives_concept() -> string {
        return "__kairo_derives"
    }

    /// The header guard around derives_concept.
    pub static fn derives_concept_guard() -> string {
        return "__KAIRO_DERIVES_CONCEPT"
    }

    /// `template <class T> decltype(auto) __kairo_xfer(T& v)`: `v` as an
    /// rvalue when T cannot be copied from it, else as itself. A generic
    /// body's transfer out of storage it does not own (TypeCastExpr::
    /// instance_move) moves at an instance that cannot copy, copies at every
    /// other.
    pub static fn instance_move() -> string {
        return "__kairo_xfer"
    }

    /// `template <class T> using __kairo_bind_t = ...`: `T` when T can be
    /// copied from an lvalue, `const T&` when it cannot. A generic body's
    /// plain binder whose mode its instance decides (VariableDecl::
    /// borrow_inst) is declared with it: a copy at a COPY instance, a
    /// read-only borrow at one that cannot copy. Defined beside
    /// instance_move, under the same guard.
    pub static fn binder_type() -> string {
        return "__kairo_bind_t"
    }

    /// binder_type for a `case var x` binder that takes its payload where its
    /// instance cannot copy it (VariableDecl::borrow_inst, moves_payload):
    /// `T` where it can, `T&&` where it cannot.
    pub static fn take_type() -> string {
        return "__kairo_take_t"
    }

    /// `template <bool B, class T> decltype(auto) __kairo_move_to(T&& v)`:
    /// the argument `move(x)` is to a member whose overload the instance
    /// picks (TypeCastExpr::taker), `x` itself when that member takes a
    /// `T&&` (takes_rvalue), else a temporary `x` is moved into. Defined
    /// beside instance_move, under the same guard.
    pub static fn move_to() -> string {
        return "__kairo_move_to"
    }

    /// `template <class T, ...> void __kairo_takes(R (C::*)(T&&))`, declared
    /// only: `__kairo_takes<T>(&C::m)` is well formed when an overload of
    /// `C::m` takes one `T&&`, which a `T` xvalue always picks over `const
    /// T&`. Not for a member that answers a `T&&`, which may hand its
    /// argument back.
    pub static fn takes_rvalue() -> string {
        return "__kairo_takes"
    }

    /// The header guard around instance_move's definition.
    pub static fn instance_move_guard() -> string {
        return "__KAIRO_XFER"
    }

    /// # Deferred f-string holes (writer: InterfaceEmitter; reader: EmitIR)

    /// `template <class B, class T> void __kairo_fmt_put(B&, T&&, name, len,
    /// spec)`: an f-string hole in a generic body whose value's type only
    /// the instance knows (CallExpr::fmt_dyn). It picks the FmtBuf put the
    /// value's C++ type has, in LiteralTyping's order: a builtin's own row,
    /// a number class's own put (fmt_self_mark), a string, a pointer's
    /// address, then a record's or an enum's `repr()`, its `op as` string, a
    /// container's elements (fmt_elements), a plain enum's variant name
    /// (fmt_enum), else `E(number)`, a struct's fields, a tuple's elements,
    /// a record's address, after the variant's name for an ADT. An instance
    /// whose value is none of these fails there (static_assert), and so does
    /// one whose `repr()` or `op as` wants a mutable `self` on a const value,
    /// as the concrete hole is SC162E. An address print names the instance's
    /// type (fmt_addr), else `name`. Its two-argument overload, `decltype(auto)
    /// __kairo_fmt_put(T&&, S*)`, holds such a value at its hole's turn: a copy
    /// of a non-record or a number class, a string by reference, a record's or
    /// an enum's `repr()` or `op as` string (`S` names the string type), else
    /// the record itself by reference. Each has an overload with an `int` more,
    /// for a hole with `?`: it asks for the repr form, so the rows of an `op
    /// as` are left out.
    /// A `len` of 0 says that `name` is final and ends at its NUL: fmt_addr
    /// then asks for no fmt_name, which one C++ type shares between two of
    /// Kairo's
    pub static fn fmt_dyn() -> string {
        return "__kairo_fmt_put"
    }

    /// `template <class B, class P> void __kairo_fmt_fields(B&, P) const`,
    /// a member of every struct (InterfaceEmitter::_fmt_fields): its fields
    /// as `Name { a: 1, b: x }`, each put through `P`, which is
    /// fmt_field_put. fmt_dyn's row for a struct with no `repr()` and no
    /// `op as` string calls it; a concrete hole reaches that row when
    /// FormatRule::prints_fields holds. Beside a tuple's record it is a
    /// function, `__kairo_fmt_fields(const TupleN<..>&, B&, P)`
    /// (InterfaceEmitter::_fmt_tuple), which fmt_dyn finds by ADL
    pub static fn fmt_fields() -> string {
        return "__kairo_fmt_fields"
    }

    /// `struct __kairo_fmt_fp`, fmt_dyn's helper fmt_fields puts through:
    /// `text(b, t, n, cp)` writes text, `value(b, v, name, len)` puts a
    /// field as a hole would, `tuple(b, v...)` a tuple's elements. Passed in,
    /// so a struct's member needs no declaration of fmt_dyn where the struct
    /// is defined
    pub static fn fmt_field_put() -> string {
        return "__kairo_fmt_fp"
    }

    /// `template <class R> bool __kairo_fmt_enum(E v, R& r)`, beside every
    /// plain enum E, and `bool __kairo_fmt_enum(R& r) const`, a member of
    /// every ADT (InterfaceEmitter::_enum_names): hands `r`, a
    /// fmt_enum_name, the name of the variant `v` holds, and is false when
    /// no variant has its value, with the enum's own name alone. fmt_dyn finds the first by ADL. A template,
    /// so an enum no hole prints leaves no text in the program.
    pub static fn fmt_enum() -> string {
        return "__kairo_fmt_enum"
    }

    /// `struct __kairo_fmt_nm`, what fmt_enum fills: the enum's text `t`,
    /// whose first `k` bytes are `E::` (0 for an ADT, whose name an address
    /// print has), and the `n` bytes of the variant's name from `o`.
    pub static fn fmt_enum_name() -> string {
        return "__kairo_fmt_nm"
    }

    /// `template <class C, class R, class P, class Q> P
    /// __kairo_fmt_arg(R (C::*)(P, Q))`, declared only: fmt_dyn's rows for
    /// a type the target may lack read a FmtBuf put's value type through it
    /// (`decltype(__kairo_fmt_arg(&B::put_f16))`) instead of spelling it.
    pub static fn fmt_dyn_arg() -> string {
        return "__kairo_fmt_arg"
    }

    /// `using __kairo_fmt_self = C;`, a public member of each class
    /// self_formatting_class names (ClassDecl::formats_self): fmt_dyn's row
    /// for such a value calls its LangMembers::fmt_put_self, which a user
    /// record declaring the same method never reaches. The member names
    /// the class itself, so a class derived from one fails the row's
    /// `__is_same` and keeps the record rows.
    pub static fn fmt_self_mark() -> string {
        return "__kairo_fmt_self"
    }

    /// `template <class S> S __kairo_fmt_elements() const`, `S` the string
    /// type, a public member of each container that calls its
    /// LangMembers::elements_text, which is `prot`: fmt_dyn's row for a
    /// container or a class derived from one. A template, so a container
    /// no hole prints builds no text of its elements. Written
    /// only where OperatorFacts::is_elements_text holds, so a program's
    /// method of the library's name is never called. FormatRule::prints_elements
    /// asks the same of a concrete hole.
    pub static fn fmt_elements() -> string {
        return "__kairo_fmt_elements"
    }

    /// `template <class T, class R, int K> struct __kairo_fmt_conv`: an
    /// extension's `repr()` (K 0) or `op as` (K 1) returning R, for the
    /// type T it extends, as fmt_dyn reads it per instance
    /// (`__kairo_fmt_conv<U, S, 0>::get(v)`). A record's own members are
    /// members C++ finds by itself; an extension's live in a scope only
    /// Kairo can name. Declared by fmt_dyn's helper, specialized at global
    /// scope after each extension scope that declares one
    /// (InterfaceEmitter::_scope_traits). Keyed by R, so only a `string`
    /// result matches, and an `op as` to another type is a different row.
    pub static fn fmt_conv_trait() -> string {
        return "__kairo_fmt_conv"
    }

    /// fmt_conv_trait's one member: `template <class V> static auto get(V& v)`,
    /// SFINAE on the call, so a const value whose member wants a mutable
    /// `self` reads as no row, as a body member does; fmt_dyn asks again on
    /// a mutable value and fails the instance.
    pub static fn fmt_conv_get() -> string {
        return "get"
    }

    /// `template <class U, class B> void __kairo_fmt_addr(B&, addr, name,
    /// len, spec, variant)`: fmt_dyn's address print of a value of C++ type
    /// U, `E::V @ 0x...` with a fmt_enum_name `variant`, named
    /// by a final `name` (fmt_dyn), else by the one fmt_name declaration for
    /// U when there is exactly one, else by the body's `name`. Two Kairo
    /// types that are one C++ type (`usize` and `u64` where the target folds
    /// them) make two, and then the body's name prints
    pub static fn fmt_addr() -> string {
        return "__kairo_fmt_addr"
    }

    /// `__kairo_fmt_str<C...> __kairo_fmt_name(__kairo_fmt_tag<X>*,
    /// __kairo_fmt_str<C...>*);`, declared only, never defined: the name an
    /// address print of a value of C++ type X shows, its bytes C as the
    /// return type (TypeUtil::addr_name of an instance's InstanceEntry::
    /// fmt_types). A declaration, so every header and TU may repeat it;
    /// fmt_addr finds it by ADL through the tag.
    pub static fn fmt_name() -> string {
        return "__kairo_fmt_name"
    }

    /// fmt_name's key: `template <class T> struct __kairo_fmt_tag`. The
    /// names of a tuple's elements have a key of their own (`tuple`), which
    /// only fmt_field_put asks: one C++ type can be two of Kairo's (`*i64`,
    /// `*isize`), so a tuple's would change what other prints show
    pub static fn fmt_name_tag(tuple: bool = false) -> string {
        return if (tuple) => ("__kairo_fmt_tuple_tag") else => "__kairo_fmt_tag"
    }

    /// fmt_name's text: `template <unsigned char... C> struct
    /// __kairo_fmt_str`, whose `s` is the bytes and a NUL.
    pub static fn fmt_name_str() -> string {
        return "__kairo_fmt_str"
    }

    /// A header's guard of one declaration of fmt_name.
    pub static fn fmt_name_guard(key: u64) -> string {
        return "__KAIRO_FN_" + hex64(key)
    }

    /// Its include guard in a header (one C++ TU may include several).
    pub static fn fmt_dyn_guard() -> string {
        return "__KAIRO_FMT_DYN"
    }

    /// The temporaries of EmitIR's binding operator forms, by kind (`a` / `b`
    /// a division's operands, `p` a place, `o` a postfix's old value; in a
    /// duck generic's integer arm `T` the operand type, `U` its carrier, `R`
    /// a shift's register width and `S` the signed carrier an arithmetic
    /// `>>` sign-extends to) and nesting depth, so a form inside another
    /// never shadows it.
    pub static fn wrap_tmp(const kind: string, depth: u32) -> string {
        return f"__kairo_{kind}{depth}"
    }

    /// A fixed array's run-time bounds check (EmitIR::_subscript):
    /// `a[::__kairo_ix(i, N)]` is `a[i]` when `i` is in `0..N`, and a crash
    /// naming both otherwise. constexpr, so a constant evaluation that
    /// indexes out of range is a compile error.
    pub static fn index_check() -> string {
        return "__kairo_ix"
    }

    /// Its cold path, `kairo_rt_index_fail(i, neg, n)` (Lib/rt/check_fail.c):
    /// says "index I is out of bounds for length N", the library's own message
    /// for a container, and ends the program. `i` is the index converted to
    /// usize, `neg` whether it was below zero.
    pub static fn index_fail() -> string {
        return "kairo_rt_index_fail"
    }

    /// The header guard around index_check and index_fail.
    pub static fn index_check_guard() -> string {
        return "__KAIRO_INDEX_CHECK"
    }

    /// A runtime array's owner, `__kairo_rta<T>`: `{ T* data; usize len;
    /// usize built; bool heap; }`, a local `[T; n]` (RuntimeArrayLowering).
    pub static fn rta() -> string {
        return "__kairo_rta"
    }

    /// A runtime array of runtime arrays, `__kairo_rta2<T>`: the owner of
    /// all `rows * cols` elements in one block, a row read as the view over
    /// its `cols` elements (`[[T; n]; m]`, RuntimeArrayLowering).
    pub static fn rta_rows() -> string {
        return "__kairo_rta2"
    }

    /// `__kairo_rta_total(rows, cols)`: the element count of rows, crashing
    /// when the product overflows.
    pub static fn rta_total() -> string {
        return "__kairo_rta_total"
    }

    /// `kairo_rt_array_bytes(len, size)` (Lib/rt/check_fail.c): `len * size`,
    /// crashing when the product overflows.
    pub static fn rta_bytes() -> string {
        return "kairo_rt_array_bytes"
    }

    /// `kairo_rt_array_fail(t0, x, neg, t1, y, t2)` (Lib/rt/check_fail.c): ends
    /// the program with "<t0>[-]<x><t1><y><t2>", y only when t1 is not empty.
    pub static fn array_fail() -> string {
        return "kairo_rt_array_fail"
    }

    /// `kairo_rt_assert_fail(at, at_len, msg, msg_len)` (Lib/rt/check_fail.c):
    /// a failed `assert` whose message is known only at run time.
    pub static fn assert_fail() -> string {
        return "kairo_rt_assert_fail"
    }

    /// A runtime array as a parameter or any other non-owning position:
    /// `__kairo_rtav<T>`, pointer and length.
    pub static fn rta_view() -> string {
        return "__kairo_rtav"
    }

    /// The header guard around the runtime-array block (Interop::_rta_helpers).
    pub static fn rta_guard() -> string {
        return "__KAIRO_RTA"
    }

    /// The checked conversion of a run-time extent to usize: a negative
    /// one, or one above usize::MAX, crashes.
    pub static fn rta_len() -> string {
        return "__kairo_rta_len"
    }

    /// The fit check, `__kairo_rta_fits<T>(len)`: the stack takes the array.
    pub static fn rta_fits() -> string {
        return "__kairo_rta_fits"
    }

    /// The fit check's cold path, `__kairo_stack_slow(len, size)`: the
    /// overflow check of `len * size`, the slot's first setting, and both
    /// tests again. rt/stack_limit.c defines it, with the slot and hooks
    /// below.
    pub static fn stack_slow() -> string {
        return "__kairo_stack_slow"
    }

    /// The storage pointer: the byte VLA when it fits, the heap otherwise.
    pub static fn rta_ptr() -> string {
        return "__kairo_rta_ptr"
    }

    /// A global, `static` or `thread` runtime array: the owner with an
    /// inline buffer of 4 KiB worth of elements, which the array uses when
    /// it fits and the heap otherwise. Built by its variable's dynamic or
    /// first-use initializer; zeroed storage before that reads as length 0.
    pub static fn rta_global() -> string {
        return "__kairo_gra"
    }

    /// `__kairo_gra_ptr<T>(buf, n, h)`: `buf` when `n <= h`, else a heap
    /// block of `n` elements, its size overflow-checked.
    pub static fn rta_global_ptr() -> string {
        return "__kairo_gra_ptr"
    }

    /// The owner's construction tags: default-initialise every element, or
    /// leave them to a fill loop that counts `built`.
    pub static fn rta_default_tag() -> string {
        return "__kairo_rta_default"
    }

    pub static fn rta_raw_tag() -> string {
        return "__kairo_rta_raw"
    }

    /// Placement construction through a tag of Kairo's own: the standard
    /// `operator new(size_t, void*)` is <new>'s, and a second definition of
    /// it is an error in a TU that also includes <new>.
    pub static fn placement_tag() -> string {
        return "__kairo_pn"
    }

    /// The callee's length check of a runtime-array parameter.
    pub static fn rta_arg_check() -> string {
        return "__kairo_rta_arg"
    }

    /// `View(a.data, a.len)`: a runtime array viewed as a slice.
    pub static fn rta_as_view() -> string {
        return "__kairo_rta_view"
    }

    /// The thread's lowest address a runtime array may reach, margin
    /// included; all ones when unset, so the fit check's fast test fails.
    pub static fn stack_low() -> string {
        return "__kairo_stack_low"
    }

    /// Hook 1: a weak function rt/stack_limit.c defines returning false; a
    /// strong definition anywhere in the program replaces it.
    pub static fn stack_query() -> string {
        return "__kairo_stack_query"
    }

    /// Hook 2: a symbol a linker script places at the lowest stack address.
    pub static fn stack_floor() -> string {
        return "__kairo_stack_floor"
    }

    /// The slot assignment, for code that switches stacks.
    pub static fn stack_set() -> string {
        return "__kairo_stack_set"
    }

    /// `typename ::__kairo_ma<T>::t`: T under a typedef that carries
    /// `__attribute__((may_alias))`, the pointee an `unsafe *T` is spelled
    /// with (Speller::decl). clang's TBAA reads the attribute through the
    /// typedef sugar of an access's type, so a load or store through the
    /// pointer may alias any object; the canonical type is T, so mangling,
    /// overloading and C++ declarations of the same function are unchanged.
    /// A member typedef: the attribute on an alias template's pattern is not
    /// in the sugar clang reads.
    pub static fn may_alias() -> string {
        return "__kairo_ma"
    }

    /// The header guard around may_alias.
    pub static fn may_alias_guard() -> string {
        return "__KAIRO_MAY_ALIAS"
    }

    /// `::__kairo_atomic<T>`: the place of an `atomic T`, aligned to its size.
    /// It has no converting read, no assignment and no copy, so a read or a
    /// write no helper makes is a C++ error and never a plain access.
    pub static fn atomic_type() -> string {
        return "__kairo_atomic"
    }

    /// `::__kairo_atomic_values(p).v`: the value of the atomic place `p`, or of
    /// an array of them, each loaded once.
    pub static fn atomic_values() -> string {
        return "__kairo_atomic_values"
    }

    /// The header guard around atomic_type and its helpers.
    pub static fn atomic_guard() -> string {
        return "__KAIRO_ATOMIC"
    }

    /// The order argument of PreambleHelper::AtomicCas and AtomicCasWeak: a
    /// helper call carries one template argument, so the two orders of a
    /// compare-exchange (MemoryOrder values, each under 8) share it.
    pub static fn atomic_orders(success: u64, failure: u64) -> u64 {
        return success | (failure << 3)
    }

    /// `::__kairo_nn(p)`: p, told to the optimizer as non-null
    /// (-fnonnull-safe-pointers). Optimized, `__builtin_assume(p != nullptr)`;
    /// unoptimized, a null traps where it is read, as a checked `@assume`
    /// does (EmitOptions::check_assume).
    pub static fn nonnull_ptr() -> string {
        return "__kairo_nn"
    }

    /// The header guard around nonnull_ptr and sized_ptr, whose text
    /// follows the options of the file that writes them.
    pub static fn nonnull_ptr_guard() -> string {
        return "__KAIRO_NONNULL"
    }

    /// `::__kairo_ps(p)`: p, a safe `*T` whose pointee is complete and has a
    /// size, told to the optimizer as aligned for T (optimized builds) and as
    /// dereferenceable for sizeof(T) bytes (-fnonnull-safe-pointers). Both
    /// hold at the point it is written, not for the rest of the call, so a
    /// body that frees what p points at is not lying. A pointee C++ has not
    /// completed, and any constant evaluation, get nothing.
    pub static fn sized_ptr() -> string {
        return "__kairo_ps"
    }

    /// `::__kairo_kn<T>`: C++ has completed T at the first use in the file.
    /// It has not where T is a record of an import cycle and the file only
    /// passes its pointer on. An array record of such an element is answered
    /// from the element: `sizeof` would instantiate the record, which is an
    /// error. An instance of a C++ template has no such answer
    /// (Speller::sized_pointee leaves it out).
    pub static fn is_known() -> string {
        return "__kairo_kn"
    }

    /// The header guard around is_known and param_align, which read the same
    /// under every option.
    pub static fn is_known_guard() -> string {
        return "__KAIRO_KNOWN"
    }

    /// `::__kairo_pa<T>`: T's alignment, or 1 where T is not is_known.
    pub static fn param_align() -> string {
        return "__kairo_pa"
    }

    /// The runtime's division-by-zero crash (Lib/rt/crash.c), declared by the
    /// prelude: noreturn and cold, so the check costs one predicted branch.
    pub static fn div_zero_fn() -> string {
        return "kairo_rt_div_zero"
    }

    /// The parameter of the lambda a saturating float-to-integer `as` is
    /// spelled as (EmitIR::_fp_to_int). Local to that lambda.
    pub static fn fp_to_int_param() -> string {
        return "__kairo_fx"
    }

    /// clang's infinity and quiet NaN for a float, by its builtins' type
    /// tag (`f`, `l`, `f16`, `f128`, "" for double): the primitive limits
    /// `f32::INFINITY` / `f32::NAN` (PrimitiveLimits::float_cxx), which no
    /// literal spells. Both are constant expressions to clang.
    pub static fn float_inf(const tag: string) -> string {
        return "__builtin_inf" + tag
    }

    static fn float_nan(const tag: string) -> string {
        return "__builtin_nan" + tag
    }

    /// The checked downcast's pointer, the parameter of the lambda EmitIR
    /// wraps `dynamic_cast` in to map its null onto the null nullable
    /// (EmitIR::_checked_downcast). Local to that lambda.
    pub static fn checked_downcast_value() -> string {
        return "__kairo_dc"
    }

    /// The two fields `@allocator(A)` adds to a class or struct
    /// (ScopedAllocatorExpand): the object's __builtin_set_scoped_allocator_arena<A>, first, and its
    /// __builtin_set_scoped_allocator_arena_end<A>, last. Nothing finds them by name: every
    /// reference the compiler makes is bound to the FieldDecl.
    pub static fn object_arena_field() -> string {
        return "__kairo_arena"
    }

    pub static fn object_arena_end_field() -> string {
        return "__kairo_arena_end"
    }

    /// The reserved identifier prefix. CxxNameCheck rejects user identifiers
    /// that start with it.
    /// The minted names' common stem, without the separator: what TextSink
    /// tests an emitted line for (`__kairo_Tag`, `__kairo_ext_T`, ...).
    /// reserved_prefix is this and the `_`.
    pub static fn reserved_stem() -> string {
        return "__kairo"
    }

    pub static fn reserved_prefix() -> string {
        return LowerTargets::reserved_stem() + "_"
    }

    /// `name` is a local minted (LowerSynth::fresh) to hold one operand ahead
    /// of the node that takes it, which alone reads it: one bound in the order
    /// written, a value PanicLowering computes ahead of a construction, a map
    /// literal's key and a temporary held to the end of its statement.
    /// A parameter ScopedParamLowering moved into a local is none: the body
    /// reads that one.
    pub static fn holds_operand(const name: string) -> bool {
        var p = LowerTargets::reserved_prefix()
        if !name.starts_with(p) {
            return false
        }

        var end = name.size()
        while end > p.size()
            && name.data()[end - 1] >= ('0' as u8)
            && name.data()[end - 1] <= ('9' as u8) {
            end -= 1
        }

        var hint = name[p.size()..end].copy()
        return hint == "ord"
            || hint == "carg"
            || hint == "arg"
            || hint == "pre"
            || hint == "v"
            || hint == "key"
            || hint == "held"
            || hint == "arm"
    }

    /// The include guard around a tuple record's definition (writer:
    /// InterfaceEmitter). A tuple record is minted from no file, so no
    /// header owns it: every TU and header that reaches `Tuple2` defines
    /// it, and a C++ TU that includes two such headers sees it twice.
    pub static fn tuple_guard(arity: usize) -> string {
        return f"__KAIRO_TUPLE_{arity}"
    }

    /// The include guard around the preamble helpers (`__kairo_array`,
    /// `__kairo_tmp`, `__kairo_adt_variant`, construct/destroy) in a header (writer:
    /// InterfaceEmitter): one C++ TU may include several Kairo headers.
    pub static fn lower_helpers_guard() -> string {
        return "__KAIRO_LOWER_HELPERS"
    }

    /// A Kairo record's C++ `operator new` / `operator delete` (writer:
    /// InterfaceEmitter::_cxx_alloc_ops, C++-facing text only): the null
    /// check every throwing form shares, and the guard around it and the
    /// allocator declarations in a header.
    pub static fn cxx_alloc_got() -> string {
        return "__kairo_cxx_got"
    }

    pub static fn cxx_alloc_guard() -> string {
        return "__KAIRO_CXX_ALLOC"
    }

    /// `template <class T> struct __kairo_cxx_heap { T v; ... }`: what
    /// `@cxx::new` / `@cxx::delete` of a Kairo record T allocate and free
    /// (writer: InterfaceEmitter::_cxx_heap_helpers): T's size and
    /// alignment, with the allocation operators C++ sees on T.
    pub static fn cxx_heap() -> string {
        return "__kairo_cxx_heap"
    }

    /// `__kairo_cxx_as<X>::t`: the type C++'s `delete` is told: X, or T for
    /// a `__kairo_cxx_heap<T>` whose T answers for itself.
    pub static fn cxx_heap_as() -> string {
        return "__kairo_cxx_as"
    }

    /// cxx_heap_pick's key: `template <class T> struct __kairo_cxx_key`.
    pub static fn cxx_heap_key() -> string {
        return "__kairo_cxx_key"
    }

    /// `auto __kairo_cxx_pick(__kairo_cxx_key<T>*, int) -> __kairo_cxx_as<
    /// __kairo_cxx_heap<T>>;`, declared only, never defined: T is a Kairo
    /// record (EmitPlan::heap_records). A declaration, so every TU may
    /// repeat it; cxx_heap_mem finds it by ADL through the key, and any
    /// other type gets the `...` overload.
    pub static fn cxx_heap_pick() -> string {
        return "__kairo_cxx_pick"
    }

    /// `__kairo_cxx_mem<T>`: cxx_heap_as's answer for a T only the
    /// instance knows.
    pub static fn cxx_heap_mem() -> string {
        return "__kairo_cxx_mem"
    }

    /// `__kairo_cxx_ptr(p)`: `p` as a `__kairo_cxx_mem<T>*`.
    pub static fn cxx_heap_ptr() -> string {
        return "__kairo_cxx_ptr"
    }

    pub static fn cxx_heap_guard() -> string {
        return "__KAIRO_CXX_HEAP"
    }

    /// # Default arguments (writer: CallLowering)

    /// `__kairo_default_<fn>_<param>`: the nullary function a parameter's
    /// default becomes. CallLowering appends `_<k>` when the function's name
    /// cell holds more than one entity, k being the entity's 1-based position
    /// in the cell, which is source order and so the same in every TU.
    pub static fn default_thunk(const fn_name: string, const param: string) -> string {
        return "__kairo_default_" + fn_name + "_" + param
    }

    /// `name` is a default_thunk's.
    pub static fn is_default_thunk(const name: string) -> bool {
        return name.starts_with("__kairo_default_")
    }

    /// `__kairo_length_<fn>_<param>`: the length runtime-array parameter
    /// `param` of `ffi "c"` function `fn` has, as a function of the
    /// parameters its extent names (ParamDecl::length_fn, writer:
    /// RuntimeArrayLowering).
    pub static fn length_fn(const fn_name: string, const param: string) -> string {
        return "__kairo_length_" + fn_name + "_" + param
    }

    /// # `where` dispatch (writer: WhereDispatchLowering)

    /// `__kairo_where_<fn>_<k>`: the body of the k-th member, in source
    /// order, of a `where` dispatch group of `fn`; the group's dispatcher
    /// keeps the public name and calls these. Two groups of one name have
    /// different signatures, so their candidates are C++ overloads of each
    /// other, never a collision.
    pub static fn where_candidate(const fn_name: string, k: usize) -> string {
        return "__kairo_where_" + fn_name + f"_{k}"
    }

    /// `__kairo_unsafe`: the name of the trailing unsafe-tag parameter of
    /// a tagged constructor's backend form (FnForward::tag_twin). The other
    /// parameters keep their names, none of which can be this one (SC017E).
    pub static fn unsafe_tag_param() -> string {
        return "__kairo_unsafe"
    }

    /// # Erased `void` parameters (writer: ZstParamLowering)

    /// `__kairo_erased_<fn>_<i>_<j>..`: the twin of `fn` without its `void`
    /// parameters at positions i, j, ... Overloads that differ only in where
    /// their `void` parameters stand get different names; any other two
    /// twins of one name differ in their parameter types, so they are
    /// overloads of each other, never a collision.
    pub static fn erased_twin(const fn_name: string, const positions: [usize]) -> string {
        var s = "__kairo_erased_" + fn_name
        for var i: usize = 0; i < positions.size(); ++i {
            s += f"_{positions[i]}"
        }

        return s
    }

    /// # Field initializers (writer: FieldInitLowering)

    /// `__kairo_init_<field>`: the member function a field's initializer
    /// becomes, called by the field's C++ default member initializer. A
    /// field name is unique in its record, so this name is too.
    pub static fn field_init_thunk(const field: string) -> string {
        return "__kairo_init_" + field
    }

    /// `__kairo_init<i>_<field>`: element `i` of an array field's list
    /// literal (FieldFold::Elems). A digit follows `init`, where the one
    /// above has `_`, so no field's name makes the two collide.
    pub static fn field_init_elem_thunk(const field: string, i: usize) -> string {
        return f"__kairo_init{i}_" + field
    }

    /// `name` is a field_init_thunk's or a field_init_elem_thunk's.
    pub static fn is_field_init_thunk(const name: string) -> bool {
        return name.starts_with("__kairo_init")
    }

    /// # Local declarations (writer: Speller::leaf)

    /// A `fn`, class, struct, union or enum declared in a function body is
    /// emitted at namespace scope (Compiler/Spec/Codegen.md#emitir, Local declarations), so its
    /// C++ name carries where it was written: `__kairo_local_<line>_<col>_<name>`.
    /// Two functions' locals of one name, two in sibling blocks, and an
    /// overload pair in one body each get their own, and the name is a
    /// function of the source alone, the same in every TU that spells it.
    ///
    /// `stem`, of a file that pins its module path (VisibilityFacts::
    /// pin_stem), goes in as `f<size>_<stem>` right after the column: another
    /// file of the module may declare the same name at the same position, and
    /// an untagged name has `_` there.
    pub static fn local_decl(const name: string,
                             line:       u32,
                             col:        u32,
                             const stem: string = "") -> string {
        var tag = if (stem.is_empty()) => ("") else => f"f{stem.size()}_{stem}"
        return f"__kairo_local_{line}_{col}{tag}_{name}"
    }

    /// What a generated name that is not positional ends with in a file that
    /// pins its module path (VisibilityFacts::pin_stem), so two files of one
    /// module never generate one name; "" for an empty `stem`.
    pub static fn in_file(const stem: string) -> string {
        return if (stem.is_empty()) => ("") else => "__in__" + stem
    }

    /// `__kairo_mspec_<line>_<col>_<name>`: an extension member that
    /// specializes a class method (FunctionDecl::member_spec_of, writer:
    /// Speller::leaf), from the position of its own name.
    pub static fn member_spec(const name: string, line: u32, col: u32) -> string {
        return f"__kairo_mspec_{line}_{col}_{name}"
    }

    /// `__kairo_rebind<n>_<name>`: a body local that shadows a visible one
    /// of the same name (VariableDecl::rebind, writer: EmitIR), or the n-th
    /// file-scope `var _` after the first (writer: Speller::leaf), at its
    /// declaration and every use. A digit follows `rebind`, so no user name
    /// makes two of them collide.
    pub static fn rebound_local(const name: string, n: u32) -> string {
        return f"__kairo_rebind{n}_" + name
    }

    /// `__kairo_unsafe_<name>`: an unsafe function the backend must not
    /// rank against the safe ones of its name (DeclFacts::
    /// decl_unsafe_named_apart, writer: Speller::leaf). The backend ranks
    /// a call by parameters alone; Sema already chose across the unsafe
    /// axis, so the two sides never share a backend name.
    pub static fn unsafe_overload(const name: string) -> string {
        return "__kairo_unsafe_" + name
    }

    /// # Source spellings (readers: Codegen/Debug/NameMap.k, Optimize/DebugHide.k)

    /// The digits at `at` in `s` as a number, `at` left after them. False
    /// when there is none there.
    priv static fn _number(const s: string, @inout at: usize, @inout out: u32) -> bool {
        var from = at
        out = 0
        while at < s.size() && s.data()[at] >= ('0' as u8) && s.data()[at] <= ('9' as u8) {
            out = out * 10 + ((s.data()[at] - ('0' as u8)) as u32)
            at += 1
        }

        return at > from
    }

    /// The name the source gave the local spelled `name`: an extension
    /// member's receiver, a union-stored local's storage (which stands
    /// where the local does), or a local source_name reads back. "" for a
    /// name the source did not write (a lowering's temporary).
    pub static fn source_local(const name: string) -> string {
        if name == LowerTargets::ext_self() {
            return LowerTargets::ext_receiver_name()
        }

        var store = LowerTargets::union_local_store("")
        if name.starts_with(store) && name.size() > store.size() {
            var stored = name[store.size()..].copy()
            if stored.starts_with(LowerTargets::reserved_prefix()) {
                return LowerTargets::source_local(stored)
            }

            return stored
        }

        return LowerTargets::source_name(name)
    }

    /// The name the source gave a declaration that unsafe_overload,
    /// local_decl, member_spec or rebound_local spelled `name`, or "" when
    /// none of them did. Each positional candidate is checked by spelling
    /// it again, so this follows the builders above.
    pub static fn source_name(const name: string) -> string {
        var uo = LowerTargets::unsafe_overload("")
        if name.starts_with(uo) && name.size() > uo.size() {
            return name[uo.size()..].copy()
        }

        var probe = LowerTargets::rebound_local("", 0)
        var stem  = probe[0..probe.size() - 2].copy()
        if name.starts_with(stem) {
            var at     = stem.size()
            var n: u32 = 0
            if LowerTargets::_number(name, &at, &n) && at < name.size() {
                var nm = name[at + 1..].copy()
                if LowerTargets::rebound_local(nm, n) == name {
                    return nm
                }
            }
        }

        for var k: usize = 0; k < 2; ++k {
            var head = if (k == 0) => (LowerTargets::local_decl("", 0, 0))
                       else => LowerTargets::member_spec("", 0, 0)
            // `<stem>0_0_`: the stem is what precedes the position.
            stem = head[0..head.size() - 4].copy()
            if !name.starts_with(stem) {
                continue
            }

            var at        = stem.size()
            var line: u32 = 0
            var col:  u32 = 0
            if !LowerTargets::_number(name, &at, &line) || at >= name.size() {
                continue
            }

            at += 1
            if !LowerTargets::_number(name, &at, &col) || at >= name.size() {
                continue
            }

            // a pinned file's tag, `f<size>_<stem>`
            var file        = ""
            var tagged: u32 = 0
            if k == 0 && name.data()[at] == ('f' as u8) {
                at += 1
                if !LowerTargets::_number(name, &at, &tagged)
                    || at + 1 + (tagged as usize) >= name.size() {
                    continue
                }

                file = name[at + 1..at + 1 + (tagged as usize)].copy()
                at += 1 + (tagged as usize)
            }

            var nm = name[at + 1..].copy()
            var back = if (k == 0) => (LowerTargets::local_decl(
                           nm,
                           line,
                           col,
                           file,
                       ))
                       else => LowerTargets::member_spec(nm, line, col)
            if back == name {
                return nm
            }
        }

        return ""
    }

    /// The operator, as Kairo writes it after `op` (`+`, `[]`, `in`), that
    /// a member named `name` implements, or "" when `name` is no operator's
    /// lowered name. Read off the builders: the names above, the
    /// subscript and witness forms, and ext_op's rows.
    pub static fn source_op(const name: string) -> string {
        if name == LowerTargets::op_contains() || name == LowerTargets::op_iter() {
            return "in"
        }

        if name == LowerTargets::op_pow() {
            return "^^"
        }

        if name == LowerTargets::op_await() {
            return "await"
        }

        if name == LowerTargets::op_spawn() {
            return "spawn"
        }

        if name == LowerTargets::op_thread() {
            return "thread"
        }

        if name == LowerTargets::op_panic() {
            return "panic"
        }

        if name == LowerTargets::subscript_get() || name == LowerTargets::witness_subscript() {
            return "[]"
        }

        if name == LowerTargets::subscript_set()
            || name == LowerTargets::subscript_put()
            || name == LowerTargets::witness_subscript_set()
            || name == LowerTargets::witness_subscript_put() {
            return "[]="
        }

        if name.starts_with(LowerTargets::witness_conversion("")) {
            return "as"
        }

        var marked = ["l++", "r++", "l--", "r--"]
        for var i: usize = 0; i < marked.size(); ++i {
            if LowerTargets::ext_op(marked[i]) == name {
                return marked[i][1..3].copy()
            }
        }

        var *t = operator_table()
        for var i: usize = 0; i < t->size(); ++i {
            if (*t)[i].ext.size() > 0 && LowerTargets::ext_op((*t)[i].cxx) == name {
                return (*t)[i].cxx.copy()
            }
        }

        return ""
    }

    /// # finally (writer: FinallyLowering)

    /// `__kairo_FinK` is the record a `finally` becomes, `__kairo_finK` the
    /// local of it, `k` counting finallys in the TU; the owner field holds
    /// the enclosing `self`.
    pub static fn finally_record(k: usize) -> string {
        return f"__kairo_Fin{k}"
    }

    pub static fn finally_local(k: usize) -> string {
        return f"__kairo_fin{k}"
    }

    pub static fn finally_owner()          -> string {
        return "__kairo_owner"
    }

    /// # match (writer: MatchLowering)

    /// Labels are function-scoped in C++; `n` is the match's number within its function.
    pub static fn match_scrutinee(n: usize) -> string {
        return f"__kairo_m{n}_s"
    }

    pub static fn match_column(n: usize, c: usize) -> string {
        return f"__kairo_m{n}_s{c}"
    }

    pub static fn match_arm(n: usize, k: usize) -> string {
        return f"__kairo_m{n}_a{k}"
    }

    pub static fn match_node(n: usize, k: usize) -> string {
        return f"__kairo_m{n}_t{k}"
    }

    pub static fn match_guard(n: usize, k: usize) -> string {
        return f"__kairo_m{n}_g{k}"
    }

    pub static fn match_slot(n: usize, i: usize) -> string {
        return f"__kairo_m{n}_p{i}"
    }

    pub static fn match_kept(n: usize, i: usize) -> string {
        return f"__kairo_m{n}_v{i}"
    }

    pub static fn match_end(n: usize) -> string {
        return f"__kairo_m{n}_end"
    }

    pub static fn match_fail(n: usize) -> string {
        return f"__kairo_m{n}_fail"
    }

    pub static fn match_arm_index(n: usize) -> string {
        return f"__kairo_m{n}_arm"
    }

    pub static fn match_cont(n: usize) -> string {
        return f"__kairo_m{n}_k"
    }

    /// # labeled loops (writer: LabelLowering)

    /// `k` counts labeled loops in the function: a label name can repeat.
    pub static fn loop_break(k: usize, const label: string) -> string {
        return f"__kairo_brk{k}_" + label
    }

    pub static fn loop_continue(k: usize, const label: string) -> string {
        return f"__kairo_cont{k}_" + label
    }

    /// # ADT enums (writer: EnumLayoutLowering)

    pub static fn adt_tag_field() -> string {
        return "__kairo_tag"
    }

    pub static fn adt_tag_type() -> string {
        return "__kairo_Tag"
    }

    /// A name the ADT record declares itself, spelled as C++ sees it: the
    /// tag, its enum, the tag-only member of a prefix layout, the site slot,
    /// the union alignment, a generic ADT's flags, the member functions, the
    /// niche pair and a `bool` niche's byte and its reader. A payload member
    /// must not be one of them.
    pub static fn adt_record_member(const n: string) -> bool {
        return n == LowerTargets::adt_tag_field()
            || n == LowerTargets::adt_tag_type()
            || n == LowerTargets::adt_tag_member()
            || n == LowerTargets::adt_site_field()
            || n == LowerTargets::adt_payload_offset()
            || n == LowerTargets::adt_trivial_dtor()
            || n == LowerTargets::adt_trivial_copy()
            || n == LowerTargets::adt_destructible()
            || n == LowerTargets::adt_copyable()
            || n == LowerTargets::adt_movable()
            || n == LowerTargets::adt_destroy()
            || n == LowerTargets::adt_construct_from()
            || n == LowerTargets::adt_which()
            || n == LowerTargets::niche_count()
            || n == LowerTargets::niche_test()
            || n == LowerTargets::niche_byte()
            || n == LowerTargets::niche_byte_of()
            || n == LowerTargets::fmt_enum()
    }

    /// The payload member of variant `v`, and its type below. A variant
    /// name would collide with another member of the ADT record when
    /// `__kairo_<V>` is one the record declares (adt_record_member: `tag`,
    /// `t`, `destroy`, `Tag`, ...), or when a name ending in `_t` meets the
    /// payload type of the variant it extends (`A_t`'s field is `A`'s type
    /// `__kairo_A_t`). Only those are escaped, to `__kairo_f_<V>` /
    /// `__kairo_p_<V>`, so every other variant keeps the `__kairo_<V>`
    /// spelling generated C++ and tests read. A name starting with `f_` or
    /// `p_` is escaped too, so no escaped name can meet an unescaped one,
    /// and no member the record declares starts with either.
    pub static fn adt_payload_escaped(const v: string) -> bool {
        return v.ends_with("_t")
            || v.starts_with("f_")
            || v.starts_with("p_")
            || LowerTargets::adt_record_member("__kairo_" + v)
    }

    pub static fn adt_payload_field(const v: string) -> string {
        if LowerTargets::adt_payload_escaped(v) {
            return "__kairo_f_" + v
        }

        return "__kairo_" + v
    }

    pub static fn adt_payload_type(const v: string) -> string {
        if LowerTargets::adt_payload_escaped(v) {
            return "__kairo_p_" + v
        }

        return "__kairo_" + v + "_t"
    }

    pub static fn adt_variant_tag() -> string {
        return "__kairo_adt_variant"
    }

    pub static fn adt_destroy() -> string {
        return "__kairo_destroy"
    }

    pub static fn adt_construct_from() -> string {
        return "__kairo_construct_from"
    }

    pub static fn adt_trivial_dtor() -> string {
        return "__kairo_trivial_dtor"
    }

    pub static fn adt_trivial_copy() -> string {
        return "__kairo_trivial_copy"
    }

    pub static fn adt_destructible() -> string {
        return "__kairo_destructible"
    }

    pub static fn adt_copyable() -> string {
        return "__kairo_copyable"
    }

    pub static fn adt_movable() -> string {
        return "__kairo_movable"
    }

    /// A pack-expanded variant (Compiler/Spec/Panic.md#the-result-type): its payload member is a
    /// `__kairo_pu<P<E>...>`, the preamble's recursive union holding one
    /// payload per element, read through `.template __kairo_get<K>()`; its
    /// payload struct is a template over the element, `__kairo_pe`. The
    /// union's own two members are its head and the rest.
    pub static fn adt_pack_union() -> string {
        return "__kairo_pu"
    }

    pub static fn adt_pack_get() -> string {
        return "__kairo_get"
    }

    pub static fn adt_pack_elem() -> string {
        return "__kairo_pe"
    }

    pub static fn adt_pack_head() -> string {
        return "__kairo_h"
    }

    pub static fn adt_pack_rest() -> string {
        return "__kairo_r"
    }

    pub static fn adt_pack_guard() -> string {
        return "__KAIRO_PACK_UNION"
    }

    /// What C++ sees of a `T?`: the Null record has `is_null()` and `__value()`
    /// members and nothing else of Kairo's does. That pair of calls on `v`
    /// through `arrow` (`.` or `->`) is the one text every C++ side test for a
    /// nullable is built from.
    pub static fn nullable_calls(const v: string, const arrow: string) -> string {
        return v.copy() + arrow + LowerTargets::nullable_is_null() + "(); " + v.copy() + arrow + LowerTargets::nullable_value() + "();"
    }

    /// `__builtin_is_nullable<T>()` of a dependent T, as C++ answers it per
    /// instance: true where `T` (`ts`, spelled) has those members.
    pub static fn nullable_probe(const ts: string) -> string {
        return "(requires(__remove_cvref(" + ts + ")* __kairo_p) { " + LowerTargets::nullable_calls(
            "__kairo_p",
            "->",
        ) + " })"
    }

    /// The Null lang item's C++ members and `null_t`'s constant (writer:
    /// EnumLayoutLowering names the roles, InterfaceEmitter spells them).
    /// Not `__kairo_`-prefixed: a C++ host calls them.
    pub static fn nullable_is_null() -> string {
        return "is_null"
    }

    pub static fn nullable_value() -> string {
        return "__value"
    }

    /// What `a = e` of a `T?` and a temporary `T` calls, so `e` moves once.
    pub static fn nullable_assign_temp() -> string {
        return "__kairo_assign_temp"
    }

    pub static fn null_constant() -> string {
        return "null"
    }

    /// The parameter of Null's `null_t` constructor (EnumLayoutLowering
    /// mints the ParamDecl). Unprefixed like the members above: a C++ host
    /// sees it in the declaration.
    pub static fn nullable_null_param() -> string {
        return "n"
    }

    /// The niche machinery (EnumLayoutLowering decides, InterfaceEmitter
    /// writes). `__kairo_niche<T>` is the preamble trait answering a type's
    /// niche in C++: `count` invalid bit patterns, the i-th built by
    /// `pattern(i)` and recognized by `test(v, i)`. An ADT record carries
    /// its own answer as `__kairo_niche_count`, a `(__kairo_np, i)`
    /// constructor and `__kairo_niche_test`; the trait reads those.
    /// `__kairo_which()` is the variant held, in whichever layout C++ chose
    /// for a generic ADT's instance.
    pub static fn niche_trait() -> string {
        return "__kairo_niche"
    }

    pub static fn niche_trait_count() -> string {
        return "count"
    }

    pub static fn niche_trait_pattern() -> string {
        return "pattern"
    }

    pub static fn niche_trait_test() -> string {
        return "test"
    }

    pub static fn niche_ctor_tag() -> string {
        return "__kairo_np"
    }

    pub static fn niche_count() -> string {
        return "__kairo_niche_count"
    }

    pub static fn niche_test() -> string {
        return "__kairo_niche_test"
    }

    /// The preamble's patterns of a `bool`'s byte, the trait's shape for a
    /// niche field no C++ `bool` can hold them in.
    pub static fn bool_niche() -> string {
        return "__kairo_bool_niche"
    }

    /// The byte a niche-filled record over a `bool` shares with its payload,
    /// and the function every test reads it through.
    pub static fn niche_byte() -> string {
        return "__kairo_null_byte"
    }

    pub static fn niche_byte_of() -> string {
        return "__kairo_null_byte_of"
    }

    pub static fn adt_which() -> string {
        return "__kairo_which"
    }

    /// The u32 slot a lang item's layout may ask for between the tag and the
    /// payload union (EnumDecl::adt_site_field; Compiler/Spec/Panic.md#site-ids's call site).
    pub static fn adt_site_field() -> string {
        return "__kairo_site"
    }

    /// The Panic lang item's layout (Compiler/Spec/Panic.md#layout; writer
    /// EnumLayoutLowering's knobs, InterfaceEmitter spells them). The union
    /// is `alignas(__kairo_payload_offset)`, the max of 8 and every payload's
    /// alignment, which is also where every payload starts: the "trait"
    /// §4.6 reads instead of a hardcoded 8. An element's tag is its type id,
    /// `__kairo_type_id<E>`, read off the per-type specialization of the
    /// incomplete trait `__kairo_tid<E>` (an element with none is a compile
    /// error, never a silent 0), each guarded by `__KAIRO_TID_<key>` so a
    /// kcc include chain writes it once. `__kairo_nv<T>` is T, or an empty
    /// struct for `void`: `Panic<void, E...>`'s Ok payload.
    pub static fn adt_payload_offset() -> string {
        return "__kairo_payload_offset"
    }

    pub static fn type_id_trait() -> string {
        return "__kairo_tid"
    }

    pub static fn type_id() -> string {
        return "__kairo_type_id"
    }

    pub static fn type_id_guard(key: u64) -> string {
        return "__KAIRO_TID_" + hex64(key)
    }

    pub static fn void_unit() -> string {
        return "__kairo_nv"
    }

    pub static fn unit_type() -> string {
        return "__kairo_unit"
    }

    /// What the name of a function's void form ends in (Speller::args_of), its
    /// parameters `at`, as bits by index, the unit class.
    pub static fn void_form_suffix(at: u64) -> string {
        return f"__kairo_void{at}"
    }

    pub static fn void_unit_trait() -> string {
        return "__kairo_nv_s"
    }

    /// `max(floor, alignof(P)...)`, the initializer of __kairo_payload_offset.
    pub static fn max_align() -> string {
        return "__kairo_max_align"
    }

    pub static fn panic_helpers_guard() -> string {
        return "__KAIRO_PANIC_HELPERS"
    }

    /// Guards the type id and panic set helpers (_panic_set_helpers), which a
    /// header that defines a generator handle needs without the Panic lang item.
    pub static fn panic_set_guard() -> string {
        return "__KAIRO_PANIC_SET_HELPERS"
    }

    /// PanicLowering's C++ (Compiler/Spec/Panic.md#preamble-helpers, §4.4; writers InterfaceEmitter's
    /// _panic_helpers and EmitIR's PanicOpExpr). `__kairo_fwd<R, A>(s)`
    /// widens the panic result `s` into R: the bytes as they are when the
    /// two layouts agree, else one case per element (`__kairo_fwd_k`), each
    /// built into R's element by `__kairo_pidx<X>` (X's position in R's
    /// set). A = true forwards Ok too. `__kairo_raw<T>` is raw storage for
    /// a T built later: a union over `__kairo_rbox<T>` (which brings its
    /// own placement `new`, so no <new>), read once by `__kairo_take()`,
    /// which moves the value out and destroys the box.
    pub static fn panic_fwd() -> string {
        return "__kairo_fwd"
    }

    pub static fn panic_fwd_step() -> string {
        return "__kairo_fwd_k"
    }

    pub static fn panic_elem_index() -> string {
        return "__kairo_pidx"
    }

    /// A panic set naming a type parameter (a generic body, Compiler/Spec/Panic.md#generic-bodies) is
    /// ordered by C++ at each instance: `__kairo_pset<P, T, E...>` is
    /// `P<T, E'...>` with E' the elements deduplicated and sorted by type id,
    /// the canonical order Sema forms every concrete set in (§1.3), so a
    /// template's result and a concrete caller's are one type. Built by
    /// insertion over a type list (`__kairo_ptl`): `__kairo_pins` places one
    /// element (`__kairo_pins_at` by its id against the list's head),
    /// `__kairo_pcons` prepends, `__kairo_psort` folds the elements in,
    /// `__kairo_papply` makes the record.
    pub static fn panic_set_alias() -> string {
        return "__kairo_pset"
    }

    pub static fn panic_set_list() -> string {
        return "__kairo_ptl"
    }

    pub static fn panic_set_insert() -> string {
        return "__kairo_pins"
    }

    pub static fn panic_set_insert_at() -> string {
        return "__kairo_pins_at"
    }

    pub static fn panic_set_cons() -> string {
        return "__kairo_pcons"
    }

    pub static fn panic_set_sort() -> string {
        return "__kairo_psort"
    }

    pub static fn panic_set_apply() -> string {
        return "__kairo_papply"
    }

    pub static fn raw_slot() -> string {
        return "__kairo_raw"
    }

    pub static fn raw_slot_guard() -> string {
        return "__KAIRO_RAW_SLOT"
    }

    /// Union storage for a local whose destructor a site ends early
    /// (Compiler/Spec/Lowering.md#union-storage-locals): `__kairo_ul<T>` is
    /// the union (an aggregate, so `{init}` is the declaration's own
    /// copy-initialization), `__kairo_ulf<T>` the union beside its `live`
    /// flag, `__kairo_ulh` the cleanup hook and `__kairo_ul_run` the one
    /// non-template function the cleanup attribute names.
    pub static fn union_local() -> string {
        return "__kairo_ul"
    }

    pub static fn union_local_flagged() -> string {
        return "__kairo_ulf"
    }

    pub static fn union_local_hook() -> string {
        return "__kairo_ulh"
    }

    pub static fn union_local_run() -> string {
        return "__kairo_ul_run"
    }

    pub static fn union_local_guard() -> string {
        return "__KAIRO_UNION_LOCAL"
    }

    /// The member names: the object, the flag, the end and drop functions.
    pub static fn union_local_obj() -> string {
        return "v"
    }

    pub static fn union_local_end() -> string {
        return "__end"
    }

    pub static fn union_local_drop() -> string {
        return "__drop"
    }

    /// The union's second member, a `char`: the one a storage that starts
    /// with no object initializes (`{.__none = 0}`), so no constructor of
    /// the object runs.
    pub static fn union_local_none() -> string {
        return "__none"
    }

    /// A flagged storage's member that destroys the object if `live` says
    /// one is there; the placement tag a construction in the storage uses
    /// (its own `operator new`, so no <new>); the destroy that also takes
    /// an array.
    pub static fn union_local_kill() -> string {
        return "__kill"
    }

    pub static fn union_local_place() -> string {
        return "__kairo_ulp"
    }

    pub static fn union_local_destroy() -> string {
        return "__kairo_ul_kill"
    }

    /// A union-stored local's storage and hook names, from its C++ name.
    pub static fn union_local_store(const nm: string) -> string {
        return "__k_s_" + nm
    }

    pub static fn union_local_hook_var(const nm: string) -> string {
        return "__k_h_" + nm
    }

    /// Union storage that starts with no object in it, for a local whose
    /// initializer is built field by field in the order written
    /// (Expressions::raw_ordered): `__kairo_ur<T>` is `__kairo_ul<T>` with a
    /// constructor that builds nothing, `__kairo_urf<T>` the same beside
    /// its `live` flag. Their members are union_local's, so every use of
    /// the local is spelled the same way.
    pub static fn union_local_raw() -> string {
        return "__kairo_ur"
    }

    pub static fn union_local_raw_flagged() -> string {
        return "__kairo_urf"
    }

    /// union_local_raw_flagged for a value that an instance types
    /// (SlotType::Instance): `__kairo_urk<T>` has room for a `T` and
    /// for any value of up to 128 bytes, and ends the one it was given.
    /// shortcut: a wider one that is no `T` is refused; give it storage of its
    /// own if a program needs that
    pub static fn union_local_instance() -> string {
        return "__kairo_urk"
    }

    /// `__kairo_same<T>(new auto(e))` builds `e` in its own type, and is an
    /// error where that is not `T` (SlotType::Same): `new T(e)` would convert it
    /// with no message. The `const` of what a pointer points to is not compared
    pub static fn same_type() -> string {
        return "__kairo_same"
    }

    /// How the errors of a value that has another type at an instance begin
    pub static fn other_type_text() -> string {
        return "a specialization or an overload gives this value "
    }

    /// `__kairo_ret<T>(f, a)` is `f(a)`, and an error where that is not a `T`
    pub static fn same_result() -> string {
        return "__kairo_ret"
    }

    /// union_local_instance's members that take the value just built in it: one
    /// answers the object, the other the object as an rvalue
    pub static fn union_local_kept() -> string {
        return "__kept"
    }

    pub static fn union_local_taken() -> string {
        return "__taken"
    }

    /// The storage of the temporaries of a block that outlive it
    /// (StmtExpr::outlives), as one C++ temporary: `__kairo_uo<A, B>` holds
    /// a `__kairo_urf<A>` in `s`, empty at first, and the rest in `r`. An
    /// argument that is a union_local_instance is held as it is. Its
    /// destructor ends what was built, the last one first.
    pub static fn union_local_outer() -> string {
        return "__kairo_uo"
    }

    /// The parameter that temporary is bound to.
    pub static fn union_local_outer_param() -> string {
        return "__k_o"
    }

    /// Storage for a namespace-scope variable whose initializer is built
    /// field by field: `__kairo_ug<T>`, a union whose constructor runs the
    /// variable's build thunk on its member and whose destructor ends it,
    /// so it is built where the variable's definition stands and destroyed
    /// as any global is; `__k_gs_x`, the storage of variable `x`, which `x`
    /// (a `T&`) is bound to.
    pub static fn union_global() -> string {
        return "__kairo_ug"
    }

    pub static fn union_global_store(const nm: string) -> string {
        return "__k_gs_" + nm
    }

    /// The build thunk's parameter, the object being built: reserved, so
    /// no name the initializer reads resolves to it.
    pub static fn union_global_obj() -> string {
        return "__k_go"
    }

    /// What guards one built part of such a value while the rest is still
    /// being built: `__kairo_urg`, a temporary of the build's
    /// full-expression that destroys the part when it ends with the
    /// part's flag set, `__kairo_ur_drop<T>` the destroy it carries,
    /// `__kairo_ur_zero`, which value-initializes a part no field of the
    /// initializer names, and `__kairo_ur_zero_from`, the same for the
    /// elements an array literal leaves out.
    pub static fn raw_part_guard() -> string {
        return "__kairo_urg"
    }

    pub static fn raw_part_drop() -> string {
        return "__kairo_ur_drop"
    }

    /// A struct with a constructor is built from braces through a hidden
    /// constructor taking every field (InterfaceEmitter::_memberwise_ctor):
    /// this nested tag type is its first parameter, and as a field's
    /// value it means "the field's default".
    pub static fn memberwise_tag() -> string {
        return "__kairo_mw"
    }

    /// The memberwise constructor's value for an array leaf a list literal
    /// leaves out: value-initialized, as a braced list leaves it.
    pub static fn memberwise_zero() -> string {
        return "__kairo_mz"
    }

    /// The memberwise constructor's value for an array field whose length is
    /// a value parameter: `template <class E, size_t N> struct __kairo_mh`,
    /// the elements as one value, since a list of them has no fixed length.
    pub static fn memberwise_elems() -> string {
        return "__kairo_mh"
    }

    /// The index pack such a field's elements are unpacked by.
    pub static fn memberwise_index() -> string {
        return "__kairo_ms"
    }

    /// `__kairo_named{__kairo_fields<3, 0>{}, x, y}`: values for slots 3 and 0
    /// of a memberwise constructor, held by reference. A generic body names
    /// each slot by its field (memberwise_at) and gives this as the one
    /// value, so the class that serves the instance decides where it goes.
    pub static fn memberwise_named() -> string {
        return "__kairo_named"
    }

    /// The slots of such a list, in the order its values are written.
    pub static fn memberwise_fields() -> string {
        return "__kairo_fields"
    }

    /// `__kairo_named_slot<K, D>(&named)`: the value the list has for slot K, a D
    /// when it has none.
    pub static fn memberwise_slot() -> string {
        return "__kairo_named_slot"
    }

    /// `__kairo_named_table{f}`: one value for the slots of an array field, all of
    /// them numbers its type holds in every class that serves: `f(p, i)` is number
    /// `i` in the type `p` points to.
    pub static fn memberwise_table() -> string {
        return "__kairo_named_table"
    }

    /// `__kairo_named_each<V, N>{{...}}`: the N values of an array field as one
    /// value, each a V.
    pub static fn memberwise_each() -> string {
        return "__kairo_named_each"
    }

    /// `__kairo_named_elem<B, K, D>(&named, i)`: memberwise_slot for slot K = B + i
    /// of an array field whose slots start at B, where one of the two above may
    /// stand for all of them.
    pub static fn memberwise_elem() -> string {
        return "__kairo_named_elem"
    }

    /// The pack of the indices of such a field's slots.
    pub static fn memberwise_seq() -> string {
        return "__kairo_named_seq"
    }

    /// The parameter that names function K of the braces it is written in, one that
    /// gives an element used in several places.
    pub static fn repeat_fn(k: u32) -> string {
        return f"__kairo_rep{k}"
    }

    /// One value of the list, its slot in its type.
    pub static fn memberwise_value() -> string {
        return "__kairo_named_value"
    }

    /// Slot K of a list as one part of the aggregate it builds, a D:
    /// `static_cast<typename P::type>(P::of(&named))` is the value itself,
    /// built where the part is.
    pub static fn memberwise_part() -> string {
        return "__kairo_named_part"
    }

    /// `__kairo_named_as<M...>(x)`: a number whose marks M say what it is made
    /// of: an untyped literal by its value (memberwise_int, memberwise_frac),
    /// an arm of an `if` or `match` by its type. A field takes it where
    /// it takes each of them. A memberwise_const is a number whose constants are
    /// not worked out yet.
    pub static fn memberwise_as() -> string {
        return "__kairo_named_as"
    }

    /// The mark of an integer literal: `<negative, high, low>`, its magnitude.
    pub static fn memberwise_int() -> string {
        return "__kairo_named_int"
    }

    /// The mark of a float literal: the bytes of the smallest float whose
    /// range has it (3 for bf16, which has f32's range), and which floats wider
    /// than f64 have a text of it: 1 `long double`, 2 `__float128`, 3 both.
    pub static fn memberwise_frac() -> string {
        return "__kairo_named_frac"
    }

    /// The mark of an operator in a constant: `<true, C>` one only integers
    /// have, C a shift's count, which the type's width is above, `<false, 0>` a
    /// minus sign, which an unsigned type does not have, `<false, C>` a divisor
    /// with C zero low bits, which is 0 in an integer no wider than that. Any
    /// number type has the operators of `<false, 1>`. A type that has not
    /// the operator takes the number of the constant's own type.
    pub static fn memberwise_only() -> string {
        return "__kairo_named_only"
    }

    /// `__kairo_named_const{p, f}`: a constant, or a value that is one of several:
    /// `f` gives constant `p.i` in the type it is asked for. `p` is a
    /// memberwise_choice, or a `__kairo_later` of one.
    pub static fn memberwise_const() -> string {
        return "__kairo_named_const"
    }

    /// `__kairo_named_choice<J>{i, v}`: constant `i` of a memberwise_const, or for
    /// 0 the value `v` of J, the type of the record's own field.
    pub static fn memberwise_choice() -> string {
        return "__kairo_named_choice"
    }

    /// `__kairo_named_frac_at<T>(d, f, l, s, n, q)`: a fraction as a T, from its
    /// text as a `double`, a `float` or a `long double`, from its `n` digits `s`
    /// for an f256 or f512, and as a `__float128` where the target has one.
    pub static fn memberwise_frac_at() -> string {
        return "__kairo_named_frac_at"
    }

    /// `__kairo_named_op<T, K>(a, b)`: an operator on two values of the integer
    /// type T, modulo its width. K: `+ - * / % & | ^`, then unary `-` and `~`
    /// of `a`, then `<< >>`.
    pub static fn memberwise_op() -> string {
        return "__kairo_named_op"
    }

    /// `__kairo_named_when<T, K>::type`: T, once the instance decides K.
    pub static fn memberwise_at_choice() -> string {
        return "__kairo_named_when"
    }

    /// `__kairo_named_to<D>(x)`: `x` for a field of type D, an error where a
    /// number could lose its value there. An unmarked `x` is forwarded, a
    /// marked one is a `__kairo_later` of the field's own number.
    pub static fn memberwise_to() -> string {
        return "__kairo_named_to"
    }

    /// The enum of memberwise_at's enumerators. Every class with named slots
    /// declares one, an empty one too: it hides its base's, so a field the
    /// class does not have is an error and never the base's slot.
    pub static fn memberwise_own() -> string {
        return "__kairo_own"
    }

    /// The enumerator that is the first slot of field `leaf`, an array of
    /// `shape` (Speller::slot_shape). The shape is in the name, so values
    /// written for another one do not reach it.
    pub static fn memberwise_at(const leaf: string, const shape: string) -> string {
        return "__kairo_at" + shape + "_" + leaf
    }

    /// The functor that gives one element of slot `k`, or its default.
    pub static fn memberwise_pick(k: u64) -> string {
        return f"__kairo_mg{k}"
    }

    /// A record that may leave a field unset (DeclFacts::record_keeps_unset)
    /// has no default constructor: Kairo code builds it through a reserved
    /// one whose only parameter is this nested tag type, its default
    /// constructor explicit so that `{}` from C++ does not reach it
    /// (InterfaceEmitter::_unset_ctors).
    pub static fn unset_ctor_tag() -> string {
        return "__kairo_unset"
    }

    pub static fn raw_part_zero() -> string {
        return "__kairo_ur_zero"
    }

    pub static fn raw_part_zero_from() -> string {
        return "__kairo_ur_zero_from"
    }

    /// A part as a place its record's field-default thunk can be called
    /// on: the thunk takes a plain `self`, and a `const` local's part is
    /// const until it is built.
    pub static fn raw_part_mut() -> string {
        return "__kairo_ur_mut"
    }

    /// The flags of one build, one per part: a block of its own holds
    /// them for a local's build, so the name nests.
    pub static fn raw_flags_var() -> string {
        return "__k_b"
    }

    /// A borrowed temporary built in the order written: `__kairo_urh<T>`,
    /// the temporary that holds the built value to the end of the
    /// full-expression and then destroys it, and `__k_rtK` / `__k_rtK_b`,
    /// the storage and the flags declared ahead of the statement (one
    /// counter per TU, so a name never shadows another).
    pub static fn raw_hold() -> string {
        return "__kairo_urh"
    }

    pub static fn raw_temp_store(k: usize) -> string {
        return f"__k_rt{k}"
    }

    pub static fn raw_box() -> string {
        return "__kairo_rbox"
    }

    pub static fn raw_box_member() -> string {
        return "__kairo_b"
    }

    pub static fn raw_box_value() -> string {
        return "__kairo_v"
    }

    pub static fn raw_take() -> string {
        return "__kairo_take"
    }

    /// # a generator that may panic (writers: Speller, EmitIR)

    /// `::builtin::coro::generator::PanicGiven`: what a generator that may
    /// panic suspends on for the last time, holding the address of its error
    /// (Compiler/Spec/Panic.md#generators; coro/generator.k).
    pub static fn gen_panic_given() -> string {
        return "::builtin::coro::generator::PanicGiven"
    }

    /// `__kairo_gaddr(e)`: the address of the error `e`, a temporary of the
    /// `co_yield` that gives it, which lives in the frame until the frame
    /// is destroyed.
    pub static fn gen_panic_addr() -> string {
        return "__kairo_gaddr"
    }

    /// `PanicYield`'s members the loop and `next()` read: the last step
    /// stopped at an error, and the address of that error.
    pub static fn gen_panic_failed() -> string {
        return "failed"
    }

    pub static fn gen_panic_take() -> string {
        return "take_error_address"
    }

    /// A `fn` value whose set widens (EmitIR::_fn_effect_value): its call's
    /// result as the wider panic result, and the wrapper's captured value
    /// and parameter names.
    pub static fn panic_call_as() -> string {
        return "__kairo_pcall"
    }

    pub static fn panic_wrapped() -> string {
        return "__kairo_w"
    }

    pub static fn panic_wrap_arg(i: usize) -> string {
        return f"__kairo_a{i}"
    }

    /// A member call through a `<T: type>` parameter (EmitIR::_call): only
    /// the instance knows the callee, so only C++ can tell it returns a
    /// panic result, which a duck body cannot handle.
    /// `(::__kairo_nopanic(), t.f())`: the tag's `operator,` static_asserts
    /// that the value is no Panic instance (`__kairo_is_panic`) and yields
    /// it; a `void` call takes the builtin comma.
    pub static fn nopanic_call() -> string {
        return "__kairo_nopanic"
    }

    /// The same check on a call or an operator that nothing types: in a
    /// checked generic, one only the instance can bind (`w.get().m()` on a C++
    /// template) where ExtentInstanceCheck could not name the callee; anywhere,
    /// a C++ function whose `auto` is what a Kairo call in its body returned.
    /// A result that is no panic result goes through the builtin comma, as it
    /// came.
    pub static fn nopanic_untyped_call() -> string {
        return "__kairo_nopanic_u"
    }

    pub static fn nopanic_tag() -> string {
        return "__kairo_nopanic_t"
    }

    /// `(::__kairo_nopanic_of<X>(), X(args))`: the same check for a
    /// construction, whose type is known without the value. The check
    /// returns `void`, so the comma is the builtin one and X(args) stays a
    /// prvalue: through `operator,` it would be moved out, which a type
    /// with a deleted move (a RAII guard) cannot be.
    pub static fn nopanic_of() -> string {
        return "__kairo_nopanic_of"
    }

    pub static fn nopanic_trait() -> string {
        return "__kairo_is_panic"
    }

    pub static fn nopanic_guard() -> string {
        return "__KAIRO_NO_PANIC"
    }

    /// A nullable `fn` source's parameter in the null-keeping wrapper.
    pub static fn panic_wrap_src() -> string {
        return "__kairo_h"
    }

    /// The per-TU panic site table (Compiler/Spec/Panic.md#site-ids): one record per site, a
    /// `__kairo_panic_site` named `__kairo_ps_<key>` (key: the 64-bit hash
    /// of the site's path and offset), in the linker-collected section.
    /// Mach-O names a section `segment,section` in at most 16 bytes, hence
    /// its own spelling.
    pub static fn panic_site_type() -> string {
        return "__kairo_panic_site"
    }

    pub static fn panic_site_guard() -> string {
        return "__KAIRO_PANIC_SITE_T"
    }

    pub static fn panic_site_record(key: u64) -> string {
        return "__kairo_ps_" + hex64(key)
    }

    pub static fn panic_sites_section() -> string {
        return "__kairo_panic_sites"
    }

    pub static fn panic_sites_section_macho() -> string {
        return "__DATA,__kairo_psite"
    }

    /// COFF has no linker-defined bounds: the records go in `.kpsite$m`, and
    /// a marker in `.kpsite$a` and one in `.kpsite$z` bracket them (the
    /// linker orders grouped sections by the text after the `$`).
    pub static fn panic_sites_section_coff() -> string {
        return ".kpsite$m"
    }

    pub static fn panic_sites_first_marker() -> string {
        return "__kairo_psites_first"
    }

    pub static fn panic_sites_last_marker() -> string {
        return "__kairo_psites_last"
    }

    /// The table's bounds, which the linker defines: `__start_<section>` /
    /// `__stop_<section>` on ELF (declared weak, so a program with no site
    /// still links), `section$start$__DATA$__kairo_psite` on Mach-O, the
    /// markers on COFF (panic_sites_section_coff).
    pub static fn panic_sites_start() -> string {
        return "__start_" + LowerTargets::panic_sites_section()
    }

    pub static fn panic_sites_stop() -> string {
        return "__stop_" + LowerTargets::panic_sites_section()
    }

    pub static fn panic_sites_start_macho() -> string {
        return "section$start$__DATA$__kairo_psite"
    }

    pub static fn panic_sites_stop_macho() -> string {
        return "section$end$__DATA$__kairo_psite"
    }

    pub static fn panic_sites_begin_sym() -> string {
        return "__kairo_psites_begin"
    }

    pub static fn panic_sites_end_sym() -> string {
        return "__kairo_psites_end"
    }

    /// The bounds are per link unit, so each link unit registers its table
    /// with the runtime (Lib/rt/panic_sites.c) when it is loaded and
    /// unregisters it when it is unloaded; site() and what() ask the runtime,
    /// which is how a C++ host finds the sites of a Kairo shared library. The
    /// table is hidden, one per link unit, and its layout is the runtime's
    /// kairo_rt_site_table.
    pub static fn panic_site_range_type() -> string {
        return "__kairo_panic_site_range"
    }

    /// Not `__kairo_panic_site_own`: objects of older compilers define that
    /// one, with states of its own that the runtime would misread.
    pub static fn panic_site_own_range() -> string {
        return "__kairo_panic_site_table"
    }

    pub static fn rt_sites_register() -> string {
        return "kairo_rt_sites_register"
    }

    pub static fn rt_sites_unregister() -> string {
        return "kairo_rt_sites_unregister"
    }

    /// `(own, id, out) -> bool`: `*out` is left alone when no site has the id.
    pub static fn rt_sites_find() -> string {
        return "kairo_rt_sites_find"
    }

    /// `(own, id, out, cap) -> usize`: the length of the whole text, of which
    /// at most `cap` bytes are written, with no terminator.
    pub static fn rt_sites_text() -> string {
        return "kairo_rt_sites_text"
    }

    pub static fn panic_sites_ctor() -> string {
        return "__kairo_panic_sites_ctor"
    }

    pub static fn panic_sites_dtor() -> string {
        return "__kairo_panic_sites_dtor"
    }

    /// The C++ view of a panic result (Compiler/Spec/Panic.md#the-c-view), for C++ code calling
    /// Kairo: free templates in `::builtin`, beside `::builtin::null`. Each
    /// public name is the documented API (c-cpp-exceptions.mdx); the
    /// `__kairo_` ones are its machinery. `__kairo_tid<E>::name` is E's
    /// Kairo name, what `what()` prints; `__kairo_pmsg<E>::get(e)` is an
    /// `extend`'s `op panic` (a type's own is the member `__kairo_op_panic`).
    pub static fn panic_api_ns() -> string {
        return "builtin"
    }

    pub static fn panic_api_guard() -> string {
        return "__KAIRO_PANIC_API"
    }

    pub static fn panic_api_ok() -> string {
        return "ok"
    }

    pub static fn panic_api_value() -> string {
        return "value"
    }

    pub static fn panic_api_is() -> string {
        return "is"
    }

    pub static fn panic_api_error() -> string {
        return "error"
    }

    pub static fn panic_api_site() -> string {
        return "site"
    }

    pub static fn panic_api_source_site() -> string {
        return "source_site"
    }

    pub static fn panic_api_type_id() -> string {
        return "type_id"
    }

    pub static fn panic_api_set() -> string {
        return "panic_set"
    }

    pub static fn panic_api_types() -> string {
        return "panic_types"
    }

    pub static fn panic_api_error_type() -> string {
        return "panic_error"
    }

    pub static fn panic_api_error_base() -> string {
        return "panic_error_base"
    }

    pub static fn panic_api_value_or_throw() -> string {
        return "value_or_throw"
    }

    pub static fn panic_api_impl() -> string {
        return "__kairo_papi"
    }

    pub static fn panic_api_throw() -> string {
        return "__kairo_pthrow"
    }

    pub static fn panic_api_text() -> string {
        return "__kairo_what"
    }

    pub static fn panic_api_build() -> string {
        return "__kairo_compose"
    }

    pub static fn panic_api_drop() -> string {
        return "__kairo_drop"
    }

    pub static fn type_id_name() -> string {
        return "name"
    }

    pub static fn panic_msg_trait() -> string {
        return "__kairo_pmsg"
    }

    pub static fn panic_msg_get() -> string {
        return "get"
    }

    /// A prefix-tagged ADT's union member holding only the tag, and its type
    /// (EnumDecl::adt_tag_member): the tag is read through it.
    pub static fn adt_tag_member() -> string {
        return "__kairo_t"
    }

    pub static fn adt_tag_only_type() -> string {
        return "__kairo_t_t"
    }

    pub static fn niche_guard() -> string {
        return "__KAIRO_NICHE_HELPERS"
    }

    /// The member wrapper of a zero-sized field (ZeroSized.k,
    /// zst_field_wrapped): `__kairo_zf<Z, I>`, an empty class that holds
    /// no byte and reads its Z at its own address through `.get()`.
    pub static fn zst_field() -> string {
        return "__kairo_zf"
    }

    /// A zero-sized ADT payload's storage (ZeroSized.k,
    /// adt_payloads_zero_sized): `__kairo_zs<P, I>`, an empty class that,
    /// as a union member, builds nothing unless constructed from values.
    pub static fn zst_store() -> string {
        return "__kairo_zs"
    }

    /// A zero-sized enum's tag (ZeroSized.k, adt_zero_sized):
    /// `__kairo_ztag<E>`, an empty class that reads as `E{}`.
    pub static fn zst_tag_store() -> string {
        return "__kairo_ztag"
    }

    /// The member alias of a field a generic argument decides
    /// (ZeroSized.k, zst_field_form Member): `__kairo_m<T, I>`, T itself or
    /// `__kairo_zf<T, I>` in an instance where T is zero-sized.
    pub static fn zst_member() -> string {
        return "__kairo_m"
    }

    /// `__KAIRO_NUA`: `[[msvc::no_unique_address]]` under MSVC's ABI,
    /// `[[no_unique_address]]` elsewhere; a header defines it per compiler.
    pub static fn nua_macro() -> string {
        return "__KAIRO_NUA"
    }

    /// `__kairo_mf<T>`: a `__kairo_m` member's form where T is a class that
    /// is not zero-sized and has tail padding, T held whole so no field
    /// lands in it.
    pub static fn zst_member_whole() -> string {
        return "__kairo_mf"
    }

    /// Reads a `__kairo_m` member as its T: `::__kairo_mv(m)`.
    pub static fn zst_member_value() -> string {
        return "__kairo_mv"
    }

    /// `__kairo_zk(__kairo_zi<I>)`: a record's in-class answer for its
    /// wrapped field I, Kairo's offset minus the backend's
    /// (Speller::field_offsets); the wrapper adds it to its own address.
    pub static fn zst_offset() -> string {
        return "__kairo_zk"
    }

    /// `__kairo_zi<I>`: the field index zst_offset is asked by.
    pub static fn zst_index() -> string {
        return "__kairo_zi"
    }

    /// `__kairo_zd`: the signed byte count of zst_offset.
    pub static fn zst_offset_type() -> string {
        return "__kairo_zd"
    }

    /// `__kairo_zup(e, a)`: `e` rounded up to a multiple of `a`.
    pub static fn zst_align_up() -> string {
        return "__kairo_zup"
    }

    /// `__kairo_is_zst<T>`: T is zero-sized in Kairo's sense.
    pub static fn zst_is() -> string {
        return "__kairo_is_zst"
    }

    /// The name of preamble helper `h` (CallExpr::helper_call).
    pub static fn preamble_helper(h: PreambleHelper) -> string {
        match h {
            case PreambleHelper::None {
                return ""
            } case PreambleHelper::MemberValue {
                return LowerTargets::zst_member_value()
            } case PreambleHelper::Step {
                return LowerTargets::zst_step()
            } case PreambleHelper::IsNullable {
                return "__kairo_is_nullable"
            } case PreambleHelper::AtomicLoad {
                return LowerTargets::atomic_type() + "_load"
            } case PreambleHelper::AtomicStore {
                return LowerTargets::atomic_type() + "_store"
            } case PreambleHelper::AtomicExchange {
                return LowerTargets::atomic_type() + "_exchange"
            } case PreambleHelper::AtomicCas {
                return LowerTargets::atomic_type() + "_cas"
            } case PreambleHelper::AtomicCasWeak {
                return LowerTargets::atomic_type() + "_cas_weak"
            } case PreambleHelper::AtomicFetchAdd {
                return LowerTargets::atomic_type() + "_fetch_add"
            } case PreambleHelper::AtomicFetchSub {
                return LowerTargets::atomic_type() + "_fetch_sub"
            } case PreambleHelper::AtomicFetchAnd {
                return LowerTargets::atomic_type() + "_fetch_and"
            } case PreambleHelper::AtomicFetchOr {
                return LowerTargets::atomic_type() + "_fetch_or"
            } case PreambleHelper::AtomicFetchXor {
                return LowerTargets::atomic_type() + "_fetch_xor"
            } case PreambleHelper::AtomicFetchMax {
                return LowerTargets::atomic_type() + "_fetch_max"
            } case PreambleHelper::AtomicFetchMin {
                return LowerTargets::atomic_type() + "_fetch_min"
            } case PreambleHelper::RtaLen {
                return LowerTargets::rta_len()
            } case PreambleHelper::RtaTotal {
                return LowerTargets::rta_total()
            } case PreambleHelper::RtaFits {
                return LowerTargets::rta_fits()
            } case PreambleHelper::RtaRoom {
                return "__kairo_rta_room"
            } case PreambleHelper::RtaFoldFits {
                return "__kairo_rta_fold_fits"
            } case PreambleHelper::RtaFoldRoom {
                return "__kairo_rta_fold_room"
            } case PreambleHelper::RtaOwn {
                return "__kairo_rta_own"
            } case PreambleHelper::RtaOwnRaw {
                return "__kairo_rta_own_raw"
            } case PreambleHelper::RtaRows {
                return "__kairo_rta_rows"
            } case PreambleHelper::RtaRowsRaw {
                return "__kairo_rta_rows_raw"
            } case PreambleHelper::RtaGlobal {
                return LowerTargets::rta_global()
            } case PreambleHelper::RtaMore {
                return "__kairo_rta_more"
            } case PreambleHelper::RtaNext {
                return "__kairo_rta_next"
            } case PreambleHelper::RtaStep {
                return "__kairo_rta_step"
            } case PreambleHelper::RtaCount {
                return "__kairo_rta_count"
            } case PreambleHelper::RtaSize {
                return "__kairo_rta_size"
            } case PreambleHelper::RtaBytes {
                return LowerTargets::rta_bytes()
            } case PreambleHelper::RtaChecked {
                return "__kairo_rta_checked"
            } case PreambleHelper::RtaArg {
                return LowerTargets::rta_arg_check()
            } case PreambleHelper::RtaFfiArg {
                return "__kairo_rta_ffi_arg"
            } case PreambleHelper::RtaFfiData {
                return "__kairo_rta_ffi_data"
            } case PreambleHelper::RtaFfiView {
                return "__kairo_rta_ffi_view"
            }
        }
    }

    /// A fixed array whose element may be zero-sized (ZeroSized.k,
    /// zst_array_form): `__kairo_za<E, N, raw>`, the empty class
    /// `__kairo_zarray<E, N>` where E is zero-sized, else `raw`.
    pub static fn zst_array() -> string {
        return "__kairo_za"
    }

    /// `[Z; N]` with Z zero-sized: the empty class `__kairo_zarray<Z, N>`.
    pub static fn zst_array_class() -> string {
        return "__kairo_zarray"
    }

    /// The pointer step `__kairo_zix<T>(i)`: 0 where T is zero-sized
    /// (stride 0), else `i`.
    pub static fn zst_step() -> string {
        return "__kairo_zix"
    }

    /// The member alias a Kairo record that may be zero-sized names itself
    /// by where global scope cannot name it: an empty C++ class without it
    /// or zst_mark (an imported one) keeps C++'s size.
    pub static fn zst_tag() -> string {
        return "__kairo_zst_tag"
    }

    pub static fn zst_guard() -> string {
        return "__KAIRO_ZST_HELPERS"
    }

    /// `__kairo_zst_mark<T>`: true for a Kairo type that may be zero-sized,
    /// specialized at global scope after its definition.
    pub static fn zst_mark() -> string {
        return "__kairo_zst_mark"
    }

    /// `sizeof T` / `alignof T` in Kairo's sense: 0 for a zero-sized T.
    pub static fn kairo_sizeof() -> string {
        return "__kairo_sizeof"
    }

    pub static fn kairo_alignof() -> string {
        return "__kairo_alignof"
    }

    pub static fn construct_at() -> string {
        return "__kairo_construct_at"
    }

    pub static fn destroy_at() -> string {
        return "__kairo_destroy_at"
    }

    /// # fn values and closures (writers: InterfaceEmitter, Speller, EmitIR)

    /// `template <class S> class __kairo_fn`: a Kairo `fn(A) -> R` value,
    /// specialized on `R(A...)`. It holds a plain function, a small
    /// closure in place, or a heap-allocated lambda (any other capturing
    /// closure), copies and frees the lambda, and converts back to
    /// `R(*)(A...)` for a C callee (Compiler/Spec/Codegen.md#emitir,
    /// Closures). `own` adopts a `new`ed lambda. The guard is the header's.
    pub static fn fn_value() -> string {
        return "__kairo_fn"
    }

    pub static fn fn_value_own() -> string {
        return "own"
    }

    /// `small` holds a closure in the value's own state word (a trivially
    /// copyable lambda whose call is const).
    pub static fn fn_value_small() -> string {
        return "small"
    }

    /// `struct __kairo_spec {};`: the second argument of the `fn` value
    /// constructor that holds a speculatable function
    /// (FunctionDecl::speculatable) and says so in the value. `is_spec`
    /// reads that back, which is what `__builtin_fn_speculatable` asks
    /// (Lib/rt/intrinsics.h).
    pub static fn fn_value_spec() -> string {
        return "__kairo_spec"
    }

    pub static fn fn_value_is_spec() -> string {
        return "is_spec"
    }

    /// The lambda of a small closure bound to a local that is never
    /// rebound, under a name of its own: a call of the local is a call of
    /// the lambda itself (EmitIR::_direct_closure).
    pub static fn closure_direct(const local: string) -> string {
        return "__kairo_cl_" + local
    }

    /// The include guard around the array record (array_record) in a header.
    pub static fn unit_guard() -> string {
        return "__KAIRO_UNIT"
    }

    pub static fn placement_guard() -> string {
        return "__KAIRO_PN"
    }

    pub static fn later_guard() -> string {
        return "__KAIRO_LATER"
    }

    /// The include guard around the named values (memberwise_named).
    pub static fn named_guard() -> string {
        return "__KAIRO_NAMED"
    }

    pub static fn array_record_guard() -> string {
        return "__KAIRO_ARR_HELPERS"
    }

    pub static fn fn_value_guard() -> string {
        return "__KAIRO_FN_HELPERS"
    }

    /// `template <class S> using __kairo_raw_fn = S*;`: a raw `unsafe fn(A)
    /// -> R` spelled `__kairo_raw_fn<R(A...)>`, the plain `R(*)(A...)` as a
    /// type that reads as one name, so it declares a variable, a parameter
    /// or a function's result with no declarator around the name.
    pub static fn raw_fn() -> string {
        return "__kairo_raw_fn"
    }

    /// `__kairo_raw_call(f)`: the raw function pointer `f` with the other
    /// exception specification, `noexcept` or none, for the calls that go
    /// through that one (EmitIR::_raw_call_open).
    pub static fn raw_call() -> string {
        return "__kairo_raw_call"
    }

    /// The trait raw_call reads the other function type from.
    pub static fn raw_call_type() -> string {
        return "__kairo_raw_nx"
    }

    /// # const fields in a constructor (writers: InterfaceEmitter, EmitIR)

    /// The preamble helpers: `__kairo_slot<T>`, a value S_pre fills that does
    /// not exist until its first assignment, and `__kairo_lref<T>`, `T&` for
    /// any parameter spelling (reference collapsing). Their header guard.
    pub static fn ctor_slot() -> string {
        return "__kairo_slot"
    }

    pub static fn lref() -> string {
        return "__kairo_lref"
    }

    pub static fn ctor_slot_guard() -> string {
        return "__KAIRO_CTOR_SLOT_HELPERS"
    }

    /// `__kairo_slot<T>`'s members EmitIR uses: whether S_pre built the
    /// value, a first assignment, a later one, a read, the hand-off to the
    /// field's initializer (InterfaceEmitter::_ctor_slot_helpers).
    pub static fn ctor_slot_set() -> string {
        return "set"
    }

    pub static fn ctor_slot_init() -> string {
        return "init"
    }

    pub static fn ctor_slot_put() -> string {
        return "put"
    }

    pub static fn ctor_slot_get() -> string {
        return "get"
    }

    pub static fn ctor_slot_take() -> string {
        return "take"
    }

    /// An array slot's element-by-element build: `init_at(k, e)` constructs
    /// element k (CtorInitCheck allows each once), and the slot counts as
    /// built once all N are.
    pub static fn ctor_slot_init_at() -> string {
        return "init_at"
    }

    /// The destructive-move trait (InterfaceEmitter::_dm_trait_helper):
    /// `::__kairo_dm<T>` is true only for a class whose moved-from object
    /// Sema says need not be destroyed (ClassDecl::destructive), false for
    /// every other type. Its header guard; the static member a generic
    /// class whose answer depends on its arguments computes it in; the
    /// temporary that hands a prvalue to a slot's `T&&` without destroying
    /// it after the move (`::__kairo_dmt<T>{{{e}}}.s.b.v`).
    pub static fn dm_trait() -> string {
        return "__kairo_dm"
    }

    pub static fn dm_trait_guard() -> string {
        return "__KAIRO_DM_TRAIT"
    }

    /// The header guard of `::__kairo_dm`'s specializations for the
    /// zero-sized member wrappers: their own, since a header may find the
    /// trait, or the wrappers, written by one that had not both.
    pub static fn zst_dm_guard() -> string {
        return "__KAIRO_ZST_DM"
    }

    /// `::__kairo_vf<T>` is true only for a `@relocatable` record
    /// (AttrFacts::type_is_relocatable): a by-value parameter of it keeps
    /// the by-value form whatever `::__kairo_dm<T>` says.
    pub static fn value_form_trait() -> string {
        return "__kairo_vf"
    }

    pub static fn dm_trait_member() -> string {
        return "__kairo_dm_"
    }

    pub static fn dm_temp() -> string {
        return "__kairo_dmt"
    }

    /// A by-value parameter of a type that may be destructive
    /// (InterfaceEmitter::_value_param_helpers, Compiler/Spec/Ownership.md#by-value-parameters):
    /// `::__kairo_param<T>` is the parameter's C++ type where only an
    /// instance knows `T` (`T&&` where `::__kairo_dm<T>`, `T` elsewhere);
    /// `::__kairo_pass<T>(e)` is an argument handed to a parameter its
    /// callee ends, built in storage nothing destroys where
    /// `::__kairo_dm<T>` and the plain `T(e)` elsewhere; `::__kairo_pc<T>`
    /// is the guard of a parameter its body consumes, declared
    /// `__k_g_<name>` with the flag `live` the body's moves clear.
    pub static fn value_param() -> string {
        return "__kairo_param"
    }

    pub static fn value_pass() -> string {
        return "__kairo_pass"
    }

    pub static fn value_param_guard() -> string {
        return "__kairo_pc"
    }

    /// `::__kairo_fn_of<&f, R(A...)>::get()`: the function `f` as a pointer
    /// of the `fn` type's own function type. `f` itself where its type is
    /// that one; where a by-value parameter of `f` is by value in C++ and
    /// the `fn` type passes it as `T&&` (an instance at a destructive
    /// type), a function of that type that calls `f`.
    pub static fn fn_value_of() -> string {
        return "__kairo_fn_of"
    }

    pub static fn value_param_helpers_guard() -> string {
        return "__KAIRO_VALUE_PARAM"
    }

    /// `constexpr` where a destructor may be one (C++20), nothing before
    /// it: an emitted header is read at its host's language level.
    pub static fn constexpr_dtor() -> string {
        return "__KAIRO_CONSTEXPR_DTOR"
    }

    pub static fn value_param_guard_var(const nm: string) -> string {
        return "__k_g_" + nm
    }

    /// The compiler builtin that makes an index pack (`__make_integer_seq<
    /// Q, usize, N>` is `Q<usize, 0, ..., N-1>`): an array slot builds its
    /// elements from one with no <utility>.
    pub static fn make_index_seq() -> string {
        return "__make_integer_seq"
    }

    /// Per split constructor k of a record (FunctionDecl::ci_index): its slot
    /// record, its pre-function, and the slot record's parameter name in
    /// both. A local carried across is slot `__kairo_l<i>_<name>`, i its
    /// position in ci_slots (two S_pre scopes may reuse a name).
    pub static fn ctor_slots(k: u32) -> string {
        return f"__kairo_ci{k}"
    }

    pub static fn ctor_pre(k: u32) -> string {
        return f"__kairo_ctor_pre{k}"
    }

    pub static fn ctor_slot_arg() -> string {
        return "__kairo_s"
    }

    pub static fn ctor_local_slot(i: usize, const name: string) -> string {
        return f"__kairo_l{i}_" + name
    }

    /// # Exported records (writer: TypeExport)

    /// The `i-th` field of the clang stand-in TypeExport builds for a Kairo
    /// record in phase A's AST, where the real record's field is not public
    /// (a public one keeps its own name: TypeExport::_field_names). No
    /// header can spell it, so a probe of a private field fails as it does
    /// on the real record.
    pub static fn export_field(i: usize) -> string {
        return f"__kairo_f{i}"
    }

    /// # unique_id! (writer: Preprocessor::_builtin_unique_id)

    /// The identifier `unique_id!()` / `unique_id!(tag)` expands to, `k` the
    /// preprocessor's per-file counter. From there on it is an ordinary user
    /// identifier, so it reaches the emitted C++ as whatever the user named
    /// with it.
    pub static fn unique_ident(const tag: string, fid: u32, k: u32) -> string {
        if tag.is_empty() {
            return f"__synth_{fid}_{k}"
        }

        return f"__synth_{tag}_{fid}_{k}"
    }

    /// # Default-argument thunk overloads (writer: CallLowering)

    /// The `_<k>` default_thunk carries when the function's name cell holds
    /// more than one entity; `k` is 1-based, source order.
    pub static fn default_thunk_ordinal(k: usize) -> string {
        return f"_{k}"
    }

    /// # Foreign parameters (writers: DeclImport, BuiltinImport)

    /// The name an unnamed C/C++ parameter is imported under, and every
    /// clang builtin's k-th parameter (BuiltinImport writes these into its
    /// virtual buffer and slices the same text back out as tokens).
    pub static fn foreign_param(k: usize) -> string {
        return f"__arg{k}"
    }

    /// An unnamed C++ template parameter's imported name (DeclImport).
    pub static fn foreign_tparam(k: u32) -> string {
        return f"__P{k}"
    }

    /// # C++ and clang entities the output USES

    /// Not invented: these are clang's or the C++ library's, and the emitted
    /// text calls, includes or derives from them. Each is still spelled once
    /// so that every writer (a lowering that resolves one through
    /// BuiltinImport, an emitter that writes one into a helper) agrees.
    /// make_index_seq (above) is one of these too. Clang's TYPE TRAITS
    /// (`__is_same`, `__is_trivially_copyable`, ...) are not here: clang
    /// lexes them as keywords, as it does `static_cast`, and the helper text
    /// that uses them is C++ grammar, not a name.
    ///
    /// The prefix of every clang builtin function: CxxNameCheck warns on it
    /// in a user identifier, which C++ would read as the implementation's.
    pub static fn clang_builtin_prefix() -> string {
        return "__builtin_"
    }

    pub static fn clang_trap() -> string {
        return "__builtin_trap"
    }

    pub static fn clang_unreachable() -> string {
        return "__builtin_unreachable"
    }

    pub static fn clang_memcmp() -> string {
        return "__builtin_memcmp"
    }

    /// The address of the object `place`, whatever its type: C++'s `&` calls
    /// the `operator&` that the object's class, or a header for every class,
    /// declares, and clang's builtin calls nothing. Speller::address_of is the
    /// form for a type at hand
    pub static fn address_of(const place: string) -> string {
        return LowerTargets::address_open() + place + ")"
    }

    /// address_of up to an operand that is emitted; the caller closes it
    pub static fn address_open() -> string {
        return "__builtin_addressof("
    }

    /// `first`, run before the value that follows it in the same parentheses.
    /// C++'s `,` calls the `operator,` that a class of either operand, or a
    /// header for every class, declares; with a `void` operand it is always
    /// the built-in one
    pub static fn before(const first: string) -> string {
        return first.copy() + ", void(), "
    }

    pub static fn clang_bit_cast() -> string {
        return "__builtin_bit_cast"
    }

    /// What a call of the Expect lang item is spelled as (EmitIR::_call).
    pub static fn clang_expect() -> string {
        return "__builtin_expect"
    }

    /// What a call of the Assume lang item is spelled as (EmitIR::_call).
    pub static fn clang_assume() -> string {
        return "__builtin_assume"
    }

    /// What a call of the Unpredictable lang item, and the condition of an
    /// `@unpredictable if`, is spelled as (EmitIR::_call, EmitIR::_if).
    pub static fn clang_unpredictable() -> string {
        return "__builtin_unpredictable"
    }

    /// The hidden virtual of a class with a virtual destructor, returning
    /// its {size, align} (InterfaceEmitter::_layout_virtual), and the
    /// dynamic-layout intrinsics' body that reads it (EmitIR).
    pub static fn layout_virtual() -> string {
        return "__kairo_layout"
    }

    /// The C++ attributes of `@hot_path`, `@cold_path`, `@pure` and `const fn`
    /// (Speller::fn_attrs), each with its trailing space.
    // GNU spelling, not [[gnu::...]]: a C++11 attribute cannot follow
    // `static` / `virtual` in a member's head, and these lead it.
    pub static fn attr_hot() -> string {
        return "__attribute__((hot)) "
    }

    pub static fn attr_cold() -> string {
        return "__attribute__((cold)) "
    }

    pub static fn attr_noinline() -> string {
        return "__attribute__((noinline)) "
    }

    /// The namespace an `@export` definition sits in. Not the global one:
    /// there the C name would collide with a module namespace of the same
    /// name (`render` exported from render.k). An `extern "C"` function
    /// keeps its plain symbol in any named namespace.
    pub static fn export_ns() -> string {
        return "__kairo_export"
    }

    /// The namespace, inside a carried `ffi "c"` function's own, that its C
    /// symbol is declared in (Speller::c_carried).
    pub static fn c_ns() -> string {
        return "__kairo_c"
    }

    /// `::__kairo_chva<T, E, N>` and `::__kairo_cagg<T>`: the plain structs
    /// that stand for a record T in a signature C shares (Speller::c_carrier).
    pub static fn c_floats() -> string {
        return "__kairo_chva"
    }

    pub static fn c_bytes() -> string {
        return "__kairo_cagg"
    }

    /// The same answer where only an instance of a template knows the record:
    /// `::__kairo_cr<T>` is the type a C signature names for a result T, and
    /// `::__kairo_cp<T, P>` for a by-value parameter T that every other
    /// signature spells P. Both read `__kairo_ct<T>`: a specialization for
    /// T (Speller::c_trait_spec), else what T's own body says (c_mark), else
    /// T and P.
    pub static fn c_trait() -> string {
        return "__kairo_ct"
    }

    pub static fn c_result_trait() -> string {
        return "__kairo_cr"
    }

    pub static fn c_param_trait() -> string {
        return "__kairo_cp"
    }

    /// The member type, `void(T*, E*...)`, by which a record T says that C
    /// passes the struct of its fields unlike C++ passes T: E are the floats
    /// it is made of, or what they are made from, and there is none where it
    /// has another member (Speller::c_mark). It names T, since a derived
    /// record inherits it.
    pub static fn c_mark() -> string {
        return "__kairo_cm"
    }

    pub static fn c_trait_guard(key: u64) -> string {
        return "__KAIRO_CT_" + hex64(key)
    }

    /// `::__kairo_ccast<To>(v)`: a record as its carrier and back, byte for
    /// byte, and the local a forwarder holds a result in to convert it.
    pub static fn c_cast() -> string {
        return "__kairo_ccast"
    }

    pub static fn c_result() -> string {
        return "__kairo_r"
    }

    /// `::__kairo_cfn<K, C>`: a raw pointer C calls by the signature C and
    /// Kairo by K (Speller::c_fn). `at<F>()` points to the C function that
    /// calls the Kairo function `F`, one per function, so its address is the
    /// same wherever it is taken, and to `F` itself where K and C turn out to
    /// be one signature; `of(l)` the pointer to one that calls the
    /// captureless lambda `l`. Built from such a pointer, the value is called
    /// by K.
    pub static fn c_fn() -> string {
        return "__kairo_cfn"
    }

    pub static fn c_fn_at() -> string {
        return "at"
    }

    pub static fn c_fn_of() -> string {
        return "of"
    }

    pub static fn c_pass_guard() -> string {
        return "__KAIRO_C_PASS"
    }

    /// The attributes of an `@export` definition, with a trailing space:
    /// `used` keeps it in an object nothing calls, default visibility makes
    /// it visible outside a shared object, and on wasm `export_name` puts it
    /// in the module's exports.
    pub static fn attr_export(const name: string, wasm: bool) -> string {
        var s = "__attribute__((used, visibility(\"default\")"
        if wasm {
            s += ", export_name(\"" + name + "\")"
        }

        return s + ")) "
    }

    pub static fn attr_pure() -> string {
        return "__attribute__((pure)) "
    }

    pub static fn attr_const() -> string {
        return "__attribute__((const)) "
    }

    /// `@always_inline`, and `__kairo_fn`'s call operator
    /// (InterfaceEmitter::_fn_value_helper).
    pub static fn attr_always_inline() -> string {
        return "__attribute__((always_inline)) "
    }

    /// The calling conventions (FunctionDecl::call_conv), on every C++
    /// declaration of the function (Speller::fn_attrs). The GNU spelling,
    /// not `[[clang::preserve_most]]`: a C++11 attribute may not follow
    /// `static` or `virtual`, which a method's head puts first.
    pub static fn attr_preserve_most() -> string {
        return "__attribute__((preserve_most)) "
    }

    pub static fn attr_preserve_all() -> string {
        return "__attribute__((preserve_all)) "
    }

    pub static fn attr_preserve_none() -> string {
        return "__attribute__((preserve_none)) "
    }

    /// `@link_section(name)` as the attribute the C++ declaration carries,
    /// no spaces: a function's goes before its head (Speller::fn_attrs), a
    /// global's after its declarator (Speller::global_var).
    pub static fn attr_section(const name: string) -> string {
        return "__attribute__((section(\"" + name + "\")))"
    }

    /// A `thread` global's ELF TLS model (Speller::tls_model), trailing
    /// its declarator with a leading space: "local-exec" or "initial-exec".
    pub static fn attr_tls_model(const m: string) -> string {
        return " __attribute__((tls_model(\"" + m + "\")))"
    }

    /// A global's hidden visibility (Speller::data_visibility), trailing its
    /// declarator with a leading space.
    pub static fn attr_hidden() -> string {
        return " __attribute__((visibility(\"hidden\")))"
    }

    /// The object ABI note (EmitIR::_abi_note, read back by Linker::API::
    /// LinkABI): a used, internal byte array in its own section.
    pub static fn abi_note_section() -> string {
        return abi_note_section_name()
    }

    pub static fn abi_note_section_macho() -> string {
        return "__DATA,__kairo_abi"
    }

    pub static fn abi_note_symbol() -> string {
        return "__kairo_abi_note"
    }

    /// `@global_allocator(A)`: the file's private alias for A (the
    /// parser's TypeAliasDecl, so N and T resolve A like any written type),
    /// and the five C symbols the builtin's Global calls. The runtime
    /// defines each weakly as System (Lib/rt/global_alloc.c); the file that
    /// sets the allocator defines each strongly as a forwarder to A
    /// (EmitIR::_global_allocator). The symbol names and signatures are ABI
    /// (Lib/rt/global_alloc.h); the order here is the order they are written.
    /// The alias is spelled with an `@` so no source can name it, and it
    /// never reaches C++ (EmitIR emits no alias; the forwarders spell A).
    pub static fn global_allocator_alias() -> string {
        return "@global_allocator"
    }

    pub static fn global_alloc_symbol_prefix() -> string {
        return "kairo_global_"
    }

    /// The C symbol of the global allocator's function `k`
    /// (`kairo_global_alloc`, ...): the prefix and A's member name.
    pub static fn global_alloc_symbol(k: GlobalAllocFn) -> string {
        return LowerTargets::global_alloc_symbol_prefix() + AllocNames::global_alloc_member(
            k,
        )
    }

    /// The runtime's crash entry (Lib/rt/crash.h: message, its length, the
    /// exit status; never returns): a failed `assert` (EmitIR::_assert) and
    /// the C++ allocation operators' out-of-memory hook call it.
    pub static fn rt_crash_exit() -> string {
        return "kairo_rt_crash_exit"
    }

    /// rt_crash_exit declared as rt/crash.h declares it (the GNU noreturn,
    /// noexcept), so either may come first in a TU. `size_t` is the
    /// target's spelling.
    pub static fn rt_crash_exit_decl(const size_t: string) -> string {
        return "extern \"C\" __attribute__((noreturn)) void " + LowerTargets::rt_crash_exit() + "(const unsigned char* msg, " + size_t + " len, int code) noexcept;"
    }

    /// The entry a compiler-inserted crash calls with the message, its
    /// length and the exit status: the program's `@handler(crash)` when it
    /// has one (`user`), else the runtime's.
    pub static fn crash_exit(user: bool) -> string {
        if user {
            return LowerTargets::handler_symbol(HandlerKind::Crash)
        }

        return LowerTargets::rt_crash_exit()
    }

    /// The program's `@handler(crash)` as a prelude declares it, for the
    /// crashes the compiler inserts itself. C linkage and no `noexcept`: the
    /// builtin library's declaration and the handler's own definition have
    /// none, and the three must agree. `[[noreturn]]`, the spelling the
    /// builtin library's declaration gets: it comes later in the same text,
    /// and clang refuses that attribute on a declaration whose first did
    /// not carry it (the GNU spelling does not count). `size_t` is the
    /// target's spelling.
    pub static fn crash_handler_decl(const size_t: string) -> string {
        return "extern \"C\" [[noreturn]] void " + LowerTargets::handler_symbol(
            HandlerKind::Crash,
        ) + "(const unsigned char* msg, " + size_t + " len, int code);"
    }

    /// The program's `@handler(oom)` as a prelude declares it, for the C++
    /// allocation operators: `bool (size, align)`, true for another try.
    pub static fn oom_handler_decl(const size_t: string) -> string {
        return "extern \"C\" bool " + LowerTargets::handler_symbol(
            HandlerKind::Oom,
        ) + "(" + size_t + " size, " + size_t + " align);"
    }

    /// What a division by zero says (Lib/rt/crash.c's text), for a program
    /// whose `@handler(crash)` is told instead of the runtime.
    pub static fn div_zero_message() -> string {
        return "kairo: division by zero"
    }

    /// What an allocation that cannot be met prints before it exits with
    /// ABORT_EXIT_CODE. Lib/builtin/alloc_raw.k's default_oom spells the
    /// same bytes itself (it sits below the string lang item); the OOM run
    /// test in Tests/codegen/global_allocator compares the two.
    pub static fn oom_message() -> string {
        return "kairo: out of memory"
    }

    /// Defined for every Kairo file of a program some file of which sets
    /// the global allocator (PreprocessorOptions::global_allocator_set); the
    /// builtin's Global tests it with `defined!`.
    pub static fn global_alloc_set_macro() -> string {
        return alloc_set_macro_name()
    }

    /// The old spelling of global_alloc_set_macro, still accepted from a -D.
    pub static fn global_alloc_set_macro_legacy() -> string {
        return alloc_set_macro_legacy_name()
    }

    /// Defined for every Kairo file of a program on a target whose os layer
    /// supplies the runtime (UEFI, x86 with no OS: CompilerInstance::
    /// _os_runtime); the builtin's System is then mimalloc over StaticHeap's
    /// pages (StaticHeap itself in 16-bit code). The os layer's C sources get
    /// it too: their heap half calls StaticHeap, which a --freestanding build
    /// has not.
    pub static fn system_static_heap_macro() -> string {
        return "__KAIRO_SYSTEM_STATIC_HEAP__"
    }

    /// Defined for every Kairo file, and for the runtime's C sources, as the
    /// stack size in bytes the program is built for (LinkerOptions::
    /// stack_budget). Not defined where the image or the firmware gives the
    /// stack and no --stack-size is given.
    pub static fn stack_size_macro() -> string {
        return "__KAIRO_STACK_SIZE__"
    }

    /// Defined for the runtime's C sources as a runtime array's cap and
    /// margin in bytes (LinkerOptions::rta_cap, rta_margin): rt/stack_limit.c's
    /// cold path tests what the fit check the Kairo objects inline tests.
    pub static fn rta_cap_macro() -> string {
        return "__KAIRO_RTA_CAP__"
    }

    pub static fn rta_margin_macro() -> string {
        return "__KAIRO_RTA_MARGIN__"
    }

    /// Defined for the runtime's C sources under --freestanding, which runs
    /// one thread with no TLS: rt/stack_limit.c's slot is a plain global, as
    /// the Kairo objects declare it.
    pub static fn rta_plain_slot_macro() -> string {
        return "__KAIRO_RTA_PLAIN_SLOT__"
    }

    /// An image with no OS (the target's, or --freestanding) and no os layer
    /// links no runtime: with no handler of the program's to tell, a
    /// compiler-inserted crash traps. The bare flags drop the os layer
    /// without --freestanding, so the target's own answer counts too. Code
    /// generation writes the trap in place, and the driver tells
    /// rt/check_fail.c with crash_traps_macro.
    pub static fn crash_traps(freestanding:   bool,
                              no_os:          bool,
                              runtime_linked: bool,
                              crash_handler:  bool) -> bool {
        return (freestanding || no_os) && !runtime_linked && !crash_handler
    }

    pub static fn crash_traps_macro() -> string {
        return "KAIRO_RT_CRASH_TRAPS"
    }

    /// Defined for the runtime's C sources of a program that defines handler
    /// `k`, for the handlers C calls itself: hosted, crash.c routes the fatal
    /// signals the kernel raises (SIGSEGV, SIGBUS, SIGFPE, SIGILL) to the
    /// program's `@handler(signal)`; with no OS the os layer's CPU fault
    /// vectors call it, else its `@handler(crash)` (Lib/os/include/nolibc_rt.c).
    /// "" for a kind no runtime source calls.
    pub static fn handler_rt_macro(k: HandlerKind) -> string {
        match k {
            case HandlerKind::Crash {
                return "KAIRO_RT_CRASH_HANDLER"
            } case HandlerKind::Signal {
                return "KAIRO_RT_SIGNAL_HANDLER"
            } case _ {
                return ""
            }
        }
    }

    /// The C symbol a handler function is also defined as (AttrFacts::
    /// export_name), which the builtin library declares and calls under
    /// handler_set_macro: `bool kairo_oom_handler(size, align)`, and
    /// `kairo_crash_handler` / `kairo_signal_handler`, both
    /// `(msg, len, int) -> !`.
    pub static fn handler_symbol(k: HandlerKind) -> string {
        return "kairo_" + LangAttrs::handler_word(k) + "_handler"
    }

    /// The function an emitted header defines, for nothing to call, when its
    /// library has a `@handler(crash)`. The object of a C++ file that includes
    /// the header has the symbol, and so tells the link whose handler the
    /// checks in it end in (CompilerInstance::_checks_end_in_library).
    pub static fn library_handler_mark() -> string {
        return "kairo_rt_library_handler"
    }

    pub static fn library_handler_guard() -> string {
        return "__KAIRO_LIBRARY_HANDLER"
    }

    /// Defined for every Kairo file of a program that has handler `k`
    /// (PreprocessorOptions::handlers_set says how that is known); the
    /// builtin library tests it with `defined!` and calls handler_symbol.
    pub static fn handler_set_macro(k: HandlerKind) -> string {
        match k {
            case HandlerKind::Oom {
                return oom_set_macro_name()
            } case HandlerKind::Crash {
                return "__KAIRO_CRASH_HANDLER_SET__"
            } case HandlerKind::Signal {
                return "__KAIRO_SIGNAL_HANDLER_SET__"
            } case HandlerKind::COUNT {
                return ""
            }
        }
    }

    /// The ABI note's global-allocator record (EmitIR::_abi_note, LinkABI):
    /// a used byte array beside the conventions record, in the same section.
    pub static fn abi_alloc_note_symbol() -> string {
        return "__kairo_abi_alloc"
    }

    /// The ABI note's number record, in the same section.
    pub static fn abi_number_symbol() -> string {
        return "__kairo_abi_number"
    }

    /// The number record of an emitted header (EmitIR::abi_header_number) and the
    /// macro that lets it in once. `id` is the record's number and facts: a C++
    /// file may include headers of two runs, and a .k beside them.
    pub static fn abi_header_symbol(const id: string) -> string {
        return "__kairo_abi_header_" + id
    }

    pub static fn abi_header_guard(const id: string) -> string {
        return "__KAIRO_ABI_HEADER_" + id
    }

    /// Locals and parameters the emitter mints inside one construct; none
    /// escapes it, so one spelling serves every use.
    ///   yield_value_tmp: a const lvalue `yield`ed from a generator, copied
    ///     so the co_yield sees a value (EmitIR::_yield).
    ///   range_elem: a C++-dependent `for`'s element (EmitIR::_cxx_dependent_for).
    ///   unused_binding: a discarded name in that loop's structured binding.
    ///   forward_param: the lambda parameter of a nameless move (EmitIR::_cast).
    ///   adt_factory_param: the template parameter that makes an ADT's
    ///     factories templates (InterfaceEmitter::_adt_factories).
    pub static fn yield_value_tmp() -> string {
        return "__kairo_yv"
    }

    pub static fn range_elem() -> string {
        return "__kairo_elem"
    }

    pub static fn unused_binding(i: usize) -> string {
        return f"__kairo_unused{i}"
    }

    pub static fn forward_param() -> string {
        return "__kairo_x"
    }

    pub static fn adt_factory_param() -> string {
        return "__kairo_mk"
    }

    /// Records TypeExport declares in the header set's clang AST (never in
    /// emitted text): the blank stand-in for an unknown layout, one opaque
    /// record per size and alignment, and a layout twin's class and its
    /// virtual.
    pub static fn opaque_blank() -> string {
        return "__kairo_opaque_blank"
    }

    pub static fn opaque_record(size: u64, align: u64) -> string {
        return f"__kairo_opaque_s{size}_a{align}"
    }

    pub static fn layout_twin() -> string {
        return "__kairo_layout_twin"
    }

    pub static fn layout_vf() -> string {
        return "__kairo_layout_vf"
    }

    /// C++'s `size_t` without a header: the type of `sizeof`.
    pub static fn cxx_size_t() -> string {
        return "decltype(sizeof(0))"
    }

    /// The library types the C++ allocation operators' signatures name, by
    /// their names in `std` (InterfaceEmitter declares them opaque, so a
    /// header needs no <new>), and the attribute those operators carry.
    pub static fn cxx_align_val_t() -> string {
        return "align_val_t"
    }

    pub static fn cxx_nothrow_t() -> string {
        return "nothrow_t"
    }

    pub static fn attr_exclude_from_instantiation() -> string {
        return "__attribute__((exclude_from_explicit_instantiation)) "
    }

    /// `sp` names a template of C++'s std that keeps its elements behind a
    /// pointer, so an object of it is complete while the element type is only
    /// declared. A template not listed may store one.
    pub static fn cxx_std_points_at(const sp: string) -> bool {
        var lead = cxx_std_name() + "::"
        var name = if (sp.starts_with("::")) => sp[2..].copy() else => sp.copy()
        if !name.starts_with(lead) {
            return false
        }

        name = name[lead.size()..].copy()
        return name == "vector"
            || name == "list"
            || name == "forward_list"
            || name == "map"
            || name == "multimap"
            || name == "set"
            || name == "multiset"
            || name == "unordered_map"
            || name == "unordered_multimap"
            || name == "unordered_set"
            || name == "unordered_multiset"
            || name == "unique_ptr"
            || name == "shared_ptr"
            || name == "weak_ptr"
            || name == "allocator"
    }

    /// The Hash interface's C++ side: `std::hash`, which a primitive's
    /// conformance is and a C++ type's hash is read through (EmitPlan,
    /// EmitWitness). Qualified; is_cxx_std_hash also takes it unqualified,
    /// as an ffi re-declaration may spell it.
    pub static fn cxx_std_hash() -> string {
        return "::" + cxx_std_name() + "::" + LowerTargets::cxx_std_hash_leaf()
    }

    /// Its name inside `namespace std`, where the adapters specialize it.
    /// Hasher members (base/hash.k of the two-word library) the native
    /// Hash witnesses and the `std::hash` adapter call.
    pub static fn hasher_write_usize() -> string {
        return "write_usize"
    }

    pub static fn hasher_finish() -> string {
        return "finish"
    }

    pub static fn cxx_std_hash_leaf() -> string {
        return "hash"
    }

    pub static fn is_cxx_std_hash(const sp: string) -> bool {
        return sp == LowerTargets::cxx_std_hash() || "::" + sp == LowerTargets::cxx_std_hash()
    }

    pub static fn clang_malloc() -> string {
        return "__builtin_malloc"
    }

    pub static fn clang_free() -> string {
        return "__builtin_free"
    }

    pub static fn clang_atomic_fetch_add() -> string {
        return "__atomic_fetch_add"
    }

    pub static fn clang_atomic_sub_fetch() -> string {
        return "__atomic_sub_fetch"
    }

    /// `__type_pack_element<K, T...>`: the K-th type of a pack, clang's
    /// builtin template (the panic helpers index an error set by it).
    pub static fn clang_pack_element() -> string {
        return "__type_pack_element"
    }

    /// The base every C++-view panic exception derives from, so a
    /// plain `catch (const std::exception&)` sees it.
    pub static fn cxx_exception_base() -> string {
        return "::std::exception"
    }

    /// The header that declares the global placement `::new` a rebuilding
    /// `op =` calls (InterfaceEmitter::_needs_new).
    pub static fn cxx_new_header() -> string {
        return "new"
    }

    /// `std::construct_at` without <memory> (writers: InterfaceEmitter's
    /// preamble helpers, Derived's _rebuild): the rebuild of a `constexpr`
    /// `op =`. A target with no C++ library has no <memory>, and C++ before
    /// 2c takes a placement `new` in a constant expression only inside a
    /// function of namespace std.
    pub static fn cx_construct_at() -> string {
        return "__kairo_cx_construct_at"
    }

    /// The C++ range protocol's members / free functions ([stmt.ranged]): a
    /// `for x in r` over a C++ range finds them by this name (StmtTyping).
    /// Not LangMembers::range_begin: that is a Kairo Range's field.
    pub static fn cxx_range_begin() -> string {
        return "begin"
    }

    pub static fn cxx_range_end() -> string {
        return "end"
    }
}
