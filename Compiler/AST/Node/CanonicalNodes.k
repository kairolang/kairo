/// --- The Kairo Project -------------------- AST/Node/CanonicalNodes.k --- ///
///
/// The two type nodes the PARSER never produces: BuiltinType and
/// RecordType. Both exist only as canonical forms, created solely by
/// CanonicalTypeStore.
///
///   \detail
///     Every other TypeKind is a piece of SYNTAX, `*T`, `[T]`, `Foo::Bar<U>`
///     \and the parser builds it from tokens. These two are not syntax:
///
///     BuiltinType    `i32` lexes as the keyword token AtI32, not as an
///                    identifier, so it is in no symbol table and resolves by
///                    token kind rather than by lookup. It is a universal
///                    entity (Clang's IntTy model): one singleton per kind per
///                    build, owned by the store, referenced by every TU.
///
///     RecordType     the canonical form of a nominal type USE. `Foo` and
///                    `ns::Foo` and an imported `Foo` are three different
///                    ChainType nodes naming ONE entity; they all canonicalize
///                    to the same RecordType(canonical decl, canonical args).
///                    Without it a ChainType's canonical could only point at
///                    another ChainType, and type identity would degrade to
///                    "whichever spelling was resolved first".
///
///     QualifiedType  the canonical form of a cv-qualified type. A written
///                    `const` is a TypeQual flag on the SYNTAX node; the
///                    canonical it resolves to is qualified(CONST, inner),
///                    one interned node per (quals, inner). Identity keeps
///                    it: `W<const i32>` and `W<i32>` are two instances,
///                    `g(*const i32)` and `g(*i32)` two overloads. The
///                    top-level cv of a VALUE is stripped by whoever reads
///                    the value (Conversion, the inferred-slot writers,
///                    signature identity), never by the store.
///
///   \par Lifetime
///     Allocated from CanonicalTypeStore's own arena, NOT from any
///     ASTContext::ast_alloc. That is load-bearing: release_from(Parsing)
///     resets a fid's ast_alloc, and a canonical shared with every importer
///     cannot die with the file that first mentioned it.
///
///   \par Not parseable
///     Neither has a create_error(): a recovery node stands for a failed
///     PARSE, and nothing parses into these. TypeResolution signals failure by
///     leaving `canonical` null and poisoning the syntax node instead.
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
ffi "c++" import "Native/Types.hh" // kairo::std::ice_fail

import AST::ASTSupport::FrozenList
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import Token::TokenKind::TokenKind

/// The primitive value types. One singleton Type node per entry, owned
/// by CanonicalTypeStore and shared build-wide.
///
/// \detail
///   Ordering is arbitrary and is NOT an ABI: the store indexes an array by
///   it, nothing else depends on the numbers. Insert anywhere, keep COUNT
///   last.
///
///   These are not names. A builtin never enters a SymbolTable, never rides
///   the import overlay, and can never be shadowed, `i32` lexes as the
///   keyword token AtI32 and TypeResolution asks `builtin_for_token()` before
///   it asks any table anything. That is why `var i32 = 3` cannot break
///   `var x: i32`, and why none of these have a `WellKnownType` row.
///
/// \par WIDTH IS NOT IDENTITY
///   Three widths carry more than one entry, and this is the invariant
///   most likely to be violated by accident:
///
///     8 bits   `F8E4M3`, `F8E5M2`, `I8`, `U8`, `Byte`, `CChar`, `CChar8`
///     16 bits  `F16`, `BF16`, `I16`, `U16`, `CChar16`
///     32 bits  `F32`, `I32`, `U32`, `Char` (and `CWChar`, 16 on Windows)
///
///   builtin_info()->bits answers "how wide", never "which type". A float
///   comparison keyed on width alone silently conflates F16 with BF16 and
///   F8E4M3 with F8E5M2, neither pair is interconvertible without
///   rounding, and neither is the other's canonical. Ask
///   builtin_info()->fp instead. Same for Byte vs U8 and Char vs U32:
///   same width, distinct types, distinct rules.
///
/// \par Codegen is not uniform, and the enum does not hide it
///   Four different lowering strategies appear below. The type-level view is
///   uniform, every entry is a BuiltinType singleton with real size_bits
///   and itself as canonical, but the emitted C++ is not, and the
///   difference is documented per entry rather than inferred from the name:
///
///     native      a C++/LLVM type exists; emit it and stop.
///     legalized   LLVM has the type and splits it; free multi-word codegen.
///     libcall     LLVM has the type and calls compiler-rt; correct, slow.
///     corelib     LLVM has NO type; kairo::rt struct, arithmetic in f32/f64.
pub enum BuiltinKind derives u8 {
    /// The empty type. Not a value type: no storage, no literals, legal only
    /// as a return type and as the pointee of an untyped pointer.
    Void = 0,

    /// The type of an expression that does not produce a value because
    /// control never reaches its end: a `-> !` call, `return`, `break`.
    /// Not spellable in type position, `-> !` is recorded on the
    /// declaration as is_noreturn and mapped here, so `builtin_for_token()`
    /// has no row for it. Convertible TO everything (a diverging arm joins
    /// with any other arm) and FROM nothing.
    Never,

    /// One byte in memory, not one bit, addressability. Valid values are
    /// exactly {0, 1}; bool->integer is ALWAYS zext, never sext. `true` and
    /// `false` are keyword tokens lexed to literal nodes, not shadowable
    /// identifiers, so there is no library enum and no underlying type to
    /// configure. Match exhaustiveness knows it has exactly two inhabitants.
    Bool,

    /// # Integers
    ///
    /// I8..I64 / U8..U64 are native: one register, one instruction.
    ///
    /// I128..I512 / U128..U512 are LEGALIZED. LLVM supports arbitrary-width
    /// integers, so codegen emits `iN` and legalization breaks it into
    /// multi-word carry chains using the target's native width, SIMD where
    /// profitable, all for free, on every architecture. No corelib code
    /// exists for these and none is needed. The cost is instruction count,
    /// not calls: roughly 2-4x at 128 bits, 8-16x at 256, 20-40x at 512
    /// versus i64. Document that in the language docs; it is real, and it is
    /// still faster than any heap-limb bignum an ecosystem crate would give.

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

    /// Pointer-width integers. Their size is TARGET-dependent, so unlike the
    /// fixed-width entries above their `size_bits` is filled from the target
    /// triple at store construction, not from the name. `builtin_info()->bits`
    /// returns 0 for these two on purpose, 0 means "ask the store".
    USize,
    ISize,

    /// # 8-bit floats
    ///
    /// OCP 8-bit Floating Point Specification. Two formats, and the split is
    /// not arbitrary: `E4M3` spends its bits on precision (weights and
    /// activations), `E5M2` spends them on range and mirrors F16's exponent
    /// field exactly, which makes `F16`<->`E5M2` conversion a shift rather than a
    /// renormalization (gradients). Neither dominates; both ship.
    ///
    /// NO IR TYPE EXISTS. Verified against this tree: llvm/IR/Type.h's TypeID
    /// enum runs Half, BFloat, Float, Double, X86_FP80, FP128, PPC_FP128 and
    /// stops. There is no Float8*TyID. So:
    ///
    ///   *storage*    num/Float8.k's `F8E4M3` / `F8E5M2` classes, each
    ///                wrapping its byte, loaded into the files that spell the
    ///                type, as f256's class is).
    ///   *arithmetic* in f32, the result rounded once to the format (the
    ///                classes' operators).
    ///   *literals*   APFloat HAS the semantics even though IR does not
    ///                (`semFloat8E4M3FN`, `semFloat8E5M2`): EmitIR emits a
    ///                literal as its encoding (kairo::f8_literal_bits).
    ///
    /// The classes and APFloat MUST agree on all 256 bit patterns in
    /// both directions. They are two implementations of one format, and a
    /// disagreement is a miscompile that appears only when a value crosses
    /// between compile time and run time. Test it exhaustively; 512 cases.
    //
    /// NOT INCLUDED, deliberately:
    ///   *Float8E4M3*    the true-IEEE `E4M3` with infinities, max finite 240.
    ///                   Nothing ships it. `F8E4M3` below binds to the FN form.
    ///   *FNUZ variants* AMD `MI300` (bias 8 / 16) and `Graphcore` (bias 11).
    ///                   Each is one vendor's ABI. A Kairo program spelling
    ///                   `f8e4m3` must denote the same format on every target
    ///                   it compiles for; these belong behind FFI, not here.
    ///   *Float8E8M0FNU* 8 exponent bits, no sign, no mantissa. A scale factor
    ///                   for `MXFP4/MXFP8` blocks, not a value type: it has no
    ///                   arithmetic and CANNOT REPRESENT ZERO, which would
    ///                   break zero-initialization outright. APFloat
    ///                   special-cases it out of `hasZero()` for the same
    ///                   reason.

    /// `f8e4m3`. OCP E4M3 in its FINITE-ONLY form: 1 sign / 4 exponent /
    /// 3 mantissa, bias 7, max finite 448, no infinities, NaN is the
    /// all-ones significand alone. Binds to APFloat's `semFloat8E4M3FN`
    /// NOT `semFloat8E4M3`, which is the IEEE variant with infinities and a
    /// max finite of 240. The names differ by two characters and the
    /// results differ from every ML toolchain in existence.
    F8E4M3,

    /// `f8e5m2`. OCP E5M2: 1/5/2, bias 15, IEEE-shaped, infinities and
    /// NaN both present. Exponent field is identical to F16's.
    /// APFloat: semFloat8E5M2.
    F8E5M2,

    /// # 16-bit floats
    //
    /// Two DIFFERENT formats at one width. Both are native IR types in this
    /// tree (`HalfTyID`, `BFloatTyID`); neither converts to the other without
    /// rounding; neither is the other's canonical.

    /// `f16`. IEEE 754 binary16: 1/5/10, bias 15. A FULL ARITHMETIC TYPE,
    /// not storage-only, `T + T` must mean addition for every T a generic
    /// accepts, and a storage-only float poisons that. Emit LLVM `half` and
    /// let legalization promote to f32 on targets without native ALU
    /// support (pre-Sapphire-Rapids x86, pre-ARMv8.2). Same policy already
    /// accepted for F128's libcalls: correctness at the type level, cost
    /// disclosed in the docs. C++: `_Float16`.
    F16,

    /// `bf16`. bfloat16: 1/8/7, bias 127, f32's exponent range with the
    /// mantissa truncated, so f32->bf16 is a truncation and bf16->f32 is
    /// exact. Native hardware on AVX512-BF16 and ARM BF16; native IR type
    /// (BFloatTyID). The one new float here that costs nothing.
    /// C++: __bf16. APFloat: semBFloat.
    ///
    /// Breaks the f<width> naming scheme on purpose. `bf16` is what every
    /// ML toolchain, every paper and every hardware manual calls it;
    /// a scheme-pure invention would be unrecognizable for no gain.
    BF16,

    /// # 32/64-bit floats

    /// `f32`. IEEE binary32. C++: float. APFloat: semIEEEsingle.
    F32,

    /// `f64`. IEEE binary64. The DEFAULT for float literals.
    /// C++: double. APFloat: semIEEEdouble.
    F64,

    /// `f80`. x87 80-bit extended: 1/15/64 with an EXPLICIT integer bit,
    /// which no IEEE interchange format has, it is not "binary80" and
    /// calling it that will eventually mislead someone writing codegen.
    ///
    /// TARGET GATED. f80 lowers to C++ `long double`, so it exists exactly
    /// where the target ABI's `long double` is x87 extended. That is an ABI fact,
    /// not an ISA one: x86_64-windows-msvc has x87 hardware and a binary64
    /// `long double`, x86_64-linux-android a binary128 one, and off x86 it
    /// is binary64, binary128 or IBM double-double depending on the target.
    /// TypeResolution emits a HARD ERROR naming the target triple and what
    /// `long double` actually is there, rather than silently widening to
    /// F128 or narrowing to F64, a quiet precision change is worse than a
    /// failed build.
    ///
    /// Retained despite being the one non-portable entry because the
    /// compiler's own Immediate::FloatData stores literal values in it.
    /// C++: long double (where x87). APFloat: semX87DoubleExtended.
    F80,

    /// `f128`. IEEE binary128 (quadruple): 1/15/112. LLVM has the type
    /// (FP128TyID) but NO mainstream CPU has the instructions, so every
    /// operation lowers to a compiler-rt `LIBCALL`, `__addtf3`, `__multf3`,
    /// `__divtf3`. Roughly 10-50x f64 depending on the operation. Correct
    /// everywhere, fast nowhere.
    ///
    /// Do not confuse with `PPC_FP128TyID`, LLVM's OTHER 128-bit float: a
    /// double-double pair (two f64s, 106 bits, no single exponent). Kairo's `f128` is always `FP128TyID`; a PowerPC `long double`
    /// arriving through FFI is a different type and the FFI mapping table
    /// must say so.
    /// C++: `__float128`. `APFloat: semIEEEquad`.
    F128,

    /// # Extended-width floats
    //
    /// LLVM HAS NO TYPE AT THESE WIDTHS. Unlike the integers above, there is
    /// nothing to legalize and nothing to call: these are the only entries in
    /// this enum that need Kairo implementation code. Each is a builtin
    /// library class over a u256 / u512 encoding, every operation a call
    /// into Lib/builtin/num/softfloat.k (one IEEE engine for every width,
    /// correctly rounded). The formats are IEEE binary256 and the
    /// interchange-format rule carried to 512 bits (f512_t.k says how).

    /// `f256`. IEEE binary256: 1/19/236, bias 262143.
    /// C++: `::builtin::num::f256_t::F256`.
    F256,

    /// `f512`. "binary512": 1/23/488, bias 4194303 (IEEE 754 3.6's rule at
    /// k = 512; the standard stops at its formula). C++:
    /// `::builtin::num::f512_t::F512`.
    F512,

    /// # Non-numeric scalars

    /// `byte`. A raw octet. Same width as U8 and NOT THE SAME TYPE: bitwise
    /// operators only, arithmetic is a diagnostic. This is the distinction
    /// C++ never made, char, unsigned char and uint8_t are one type there,
    /// so "storage" and "small number" are indistinguishable to the type
    /// system. Here they are not. C++: `std::byte`.
    Byte,

    /// `char`. A decoded Unicode scalar value, 4 bytes. Same width as U32
    /// and NOT THE SAME TYPE. Strings are UTF-8 backed by u8; `char` appears
    /// when a single codepoint is wanted, s[i] yields one, `for ch in s`
    /// yields them. A [char; N] is 4x the UTF-8 size, bought for O(1)
    /// codepoint indexing. C++: `char32_t`.
    Char,

    /// `std::c_char`. C and C++'s plain `char`: neither `signed char` (I8)
    /// nor `unsigned char` (U8): a third type in C++, whose signedness is
    /// the target's (signed on x86, unsigned on AArch64 Linux), so a C
    /// string is `*const std::c_char` and spells `const char*` exactly.
    /// Like Byte it is a character, not a number: `as` to and from the
    /// integers, no arithmetic, and only a literal in 0..=127 (where the two
    /// signednesses agree) takes it implicitly. It has NO keyword: Kairo
    /// spells it through the lang alias `__builtin_c_char` (Lib/builtin),
    /// which std re-exports as `std::c_char`; TypeResolve gives that alias
    /// this type, and TypeImport maps a C `char` here. C++: `char`.
    CChar,

    /// `std::c_wchar`, `std::c_char16`, `std::c_char8`: C++'s `wchar_t`,
    /// `char16_t` and `char8_t`. Each is its own C++ type, distinct from
    /// every integer of its width, so importing them as integers made
    /// `f(wchar_t)` and `f(int)` one overload, and `allocator<wchar_t>` and
    /// `allocator<u32>` one registry shell. They follow CChar exactly: no
    /// keyword, a lang alias each (`__builtin_c_wchar`, ...) that std
    /// re-exports, `as` to and from the integers, no arithmetic, and a
    /// literal only where it fits on every target (see literal_fits_int).
    /// CWChar's width is the target's (32 bits, 16 on Windows): BF_TARGET_WIDTH,
    /// filled by the store like usize.
    CWChar,
    CChar16,
    CChar8,

    COUNT, ///< keep last.
}

pub
const TOTAL_BUILTINS_COUNT: u8 = (BuiltinKind::COUNT as u8)

/// How a float type's operations are implemented. ORTHOGONAL to bit
/// layout: f16 is IEEE-shaped and Native, f128 is IEEE-shaped and
/// Libcall. Callers that want to know "will this be fast" ask this;
/// callers that want to know "what does a bit pattern mean" ask
/// FloatLayout's fields.
pub enum FloatImpl derives u8 {
    None,    ///< not a float.
    Native,  ///< an LLVM IR type exists; emit it and stop.
    Libcall, ///< IR type exists, every op lowers to compiler-rt. f128 only.
    Corelib, ///< no IR type at all; kairo::rt struct, arithmetic in f32/f64.
}

/// APFloat semantics selector.
///
/// \detail
///   The one part of a float's identity that MUST be a tag. It names an
///   external object and cannot be reconstructed from field widths:
///   semFloat8E4M3FN and semFloat8E4M3 have identical exponent and mantissa
///   widths and differ only on whether infinities exist. Anything derivable
///   from the layout lives in FloatLayout's numeric fields instead, so that
///   adding a format does not mean adding a switch arm somewhere.
///
///   Binary256/512 are not APFloat semantics: APFloat has no format past
///   binary128, so the constant evaluator has nothing to hand for them and
///   must route through the library (Lib/builtin/num/softfloat.k).
pub enum FloatSem derives u8 {
    None = 0,

    Float8E4M3FN,      ///< semFloat8E4M3FN. NOT semFloat8E4M3.
    Float8E5M2,        ///< semFloat8E5M2.
    IEEEHalf,          ///< semIEEEhalf.
    BFloat,            ///< semBFloat.
    IEEESingle,        ///< semIEEEsingle.
    IEEEDouble,        ///< semIEEEdouble.
    X87DoubleExtended, ///< semX87DoubleExtended.
    IEEEQuad,          ///< semIEEEquad.

    Binary256, ///< IEEE binary256. No APFloat equivalent.
    Binary512, ///< binary512 (see BuiltinKind::F512). No APFloat equivalent.
}

/// The shape of a float, in fields rather than in a name.
///
/// \detail
///   Exists so that conversion rank, exactness and diagnostics are COMPUTED
///   rather than table-matched pair by pair. See float_widens_exactly().
///
///   The fields are wide enough for every format, f512's 488-bit fraction
///   and 4194303 bias included. `exp == 0` means "not a float".
pub struct FloatLayout {
    var sem:   FloatSem
    var fimpl: FloatImpl

    var exp:  u8  ///< exponent bits; 0 for non-floats.
    var mant: u16 ///< STORED mantissa bits, excluding any implicit bit (488 for f512).
    var bias: i32 ///< f512's is 4194303; signed, as FNUZ biases arriving through FFI may be.

    var has_inf:          bool = false ///< false for E4M3FN, whose all-ones exponent is NaN.
    var explicit_int_bit: bool = false ///< x87 only. Not an IEEE interchange format.
}

pub eval fn float_layout_none() -> FloatLayout {
    return FloatLayout {
        sem:              FloatSem::None,
        fimpl:            FloatImpl::None,
        exp:              0,
        mant:             0,
        bias:             0,
        has_inf:          false,
        explicit_int_bit: false,
    }
}

/// True when every value of `from` is exactly representable in `to`.
///
/// \detail
///   Width is NOT the answer and the 16-bit pair is the proof: bf16 -> f16
///   loses range, f16 -> bf16 loses precision, both are 16 bits, neither is
///   exact. Comparing the two fields separately gets all of these right with
///   no pair table:
///
///     `bf16` -> `f32`    `true`    (8/23 covers 8/7)
///     `bf16` -> `f16`    `false`   (5 exponent bits cannot hold 8)
///     `f16`  -> `bf16`   `false`   (7 mantissa bits cannot hold 10)
///     `f16`  -> `f32`    `true`
///
///   A row with no layout (exp 0) returns false rather than comparing
///   against a zeroed field: conservative refusal is the correct failure
///   mode here.
pub fn float_widens_exactly(from: *FloatLayout, to: *FloatLayout) -> bool {
    if from->sem == FloatSem::None || to->sem == FloatSem::None {
        return false
    }

    if from->exp == 0 || to->exp == 0 {
        return false
    }

    if from->has_inf && !to->has_inf {
        return false
    }

    return to->exp >= from->exp && to->mant >= from->mant
}

/// The precision of `f` in bits: the stored mantissa and the
/// implicit leading bit (x87 stores its leading bit, so its 64 are
/// the precision already). 0 for a row with no layout.
///
/// An integer of at most this many bits converts into `f` exactly.
pub fn float_precision(f: *FloatLayout) -> usize {
    if f->sem == FloatSem::None || f->exp == 0 {
        return 0
    }

    if f->explicit_int_bit {
        return f->mant as usize
    }

    return (f->mant as usize) + 1
}

/// Category bits for BuiltinInfo::flags. The predicates below read these
/// instead of comparing enum values, which is what makes BuiltinKind's
/// ordering genuinely arbitrary the way its doc comment claims.
pub
const BF_INTEGER: u8 = 1
pub
const BF_SIGNED: u8 = 2
pub
const BF_FLOAT: u8 = 4
pub
const BF_TARGET_WIDTH: u8 = 8 ///< bits == 0; store fills from the triple.
pub
const BF_TARGET_GATED: u8 = 16 ///< availability decided from TargetInfo; TypeResolution hard-errors when absent.
pub
const BF_TARGET_CXX: u8 = 32 ///< cxx == ""; store fills from the triple.

/// One row per BuiltinKind.
///
/// \detail
///   `kind` is redundant with the row index and is present ONLY so
///   verify_builtin_table() can catch a misordered insert. That check is the
///   entire justification for this being a table instead of a switch: a
///   switch cannot be wrong about which arm it is in, a table can, so the
///   table has to prove itself (make_builtin_table runs the check as it
///   builds the table) or it is strictly worse.
///
///   Per-entry semantics stay on BuiltinKind's doc comments. A row holds data;
///   it does not hold the reasoning, and nothing here should be read as
///   replacing it.
pub class BuiltinInfo {
    pub var kind:     BuiltinKind
    pub var tk:       TokenKind ///< TokenKind::COUNT for the rows with no type-position token.
    pub var spelling: string ///< source spelling, for diagnostics and dumps.
    pub var cxx:      string ///< C++ emission. "" only on a BF_TARGET_CXX row before the store's init; a codegen bug anywhere else.
    pub var bits:     usize ///< 0 for Void/Never and for the target-width pair.
    pub var flags:    u8
    pub var fp:       FloatLayout

    fn BuiltinInfo(self,
                   kind:     BuiltinKind,
                   tk:       TokenKind,
                   spelling: string,
                   cxx_v:    string,
                   bits:     usize,
                   flags:    u8,
                   fp:       FloatLayout) {
        self.kind     = kind
        self.tk       = tk
        self.spelling = spelling.copy()
        self.cxx      = cxx_v.copy()
        self.bits     = bits
        self.flags    = flags
        self.fp       = fp
    }

    pub fn is_integer(self) -> bool {
        return (self.flags & BF_INTEGER) != 0
    }

    pub fn is_signed(self) -> bool {
        return (self.flags & BF_SIGNED) != 0
    }

    pub fn is_float(self) -> bool {
        return (self.flags & BF_FLOAT) != 0
    }

    /// A float the backend has an arithmetic type for (f16 to f128): not
    /// the library classes f8e4m3, f8e5m2, f256, f512.
    pub fn is_backend_float(self) -> bool {
        return self.fp.fimpl == FloatImpl::Native || self.fp.fimpl == FloatImpl::Libcall
    }

    fn is_target_gated(self) -> bool {
        return (self.flags & BF_TARGET_GATED) != 0
    }
}

/// Static description of every builtin, indexed by BuiltinKind. One row
/// per enumerator, TOTAL_BUILTINS_COUNT rows, order matches the enum.
///
/// \detail
///   The table is the single source of truth for the four facts a builtin
///   carries: the keyword token it lexes as, the Kairo spelling, the C++ type
///   EmitPlan writes, and the width/flags/float layout TypeResolution checks.
///   Adding a builtin is one row here plus one enumerator; nothing else keys
///   off the ordering.
///
/// \par Rows that do not mean what the columns suggest
///      `Never` lists `"void"` as its C++ type and `TokenKind::OpExclaim` as its
///      token. A noreturn function still has a C++ return type; divergence rides
///      on `[[noreturn]]`, which EmitPlan attaches from is_noreturn. `!` is not
///      spellable in type position, so nothing resolves through that token.
///
///      `USize`/`ISize` carry bits == 0 with BF_TARGET_WIDTH. Zero means "ask the
///      store", which fills the real width from the target triple. Never read
///      the literal 0 as a width.
///
///      `I64`/`U64` carry cxx == "" with BF_TARGET_CXX. `int64_t` is `long`
///      only on some LP64 targets; on LLP64 (Windows) and every 32-bit target
///      `long` is 32 bits, and Darwin is LP64 but still says `long long`. A
///      hardcoded `long` makes every i64 a 32-bit type on the first two and
///      mangles every i64 parameter differently from the header's int64_t on
///      Darwin, so the store writes the spelling clang gives for the target,
///      as it does the width of the pair above. `signed int` / `signed short` are
///      int32_t / int16_t on every target Kairo sees, so those rows stay fixed.
///
///      `F256`/`F512` carry their real IEEE layout (19/236/262143,
///      23/488/4194303): PrimitiveLimits computes their constants from it
///      like every other float's.
///
///      `bits` is VALUE width, never storage. F80 is 80 value bits stored in
///      96 or 128 depending on the triple; CanonicalTypeStore lays it out from
///      the target's sizeof(long double), never from this column.
///
///      `F80` is BF_TARGET_GATED. It exists only where the target's C++
///      `long double` IS x87 extended, which the driver reads from
///      TargetInfo::getLongDoubleFormat(). Not "x86": x86_64-windows-msvc
///      makes long double binary64, x86_64-linux-android makes it binary128,
///      and -mlong-double-* changes it on any x86. Emitting `long double`
///      for f80 on those is a silent precision change, so TypeResolution
///      rejects f80 there instead.
///
/// \par Float layout carries the identity, not the width
///      F8E4M3 differs from semFloat8E4M3 only in has_inf == false, and that
///      field is what float_widens_exactly() reads to refuse f16 -> f8e4m3.
///      Width alone conflates F16 with BF16 and the two f8 formats; read
///      FloatLayout.
///
/// \par Codegen strategy per row
///     *native*     `_Float16`, `__bf16`, `float`, `double`, `long double`.
///     *legalized*  `_BitInt(N)`: C23, adopted by Clang for C++ as an
///                  extension; lowered to LLVM iN, legalization emits the
///                  carry chains.
///     *libcall*    `__float128`: LLVM has the type, calls compiler-rt.
///     *corelib*    `::kairo::rt::*` (f8): no LLVM type, arithmetic in f32;
///                  `::builtin::num::f256_t::F256` / `f512_t::F512`: no LLVM
///                  type, arithmetic in Lib/builtin/num/softfloat.k.
///
/// \par Non-numeric scalars
///      `Byte` maps to `::builtin::base::byte_t::Byte`, the Byte lang item (Lib/builtin/base/byte_t.k): a scoped
///      enum over u8, std::byte's shape without <cstddef>, which an emitted
///      TU has no way to include. BuiltinType_decl carries the decl so
///      EmitPlan declares it wherever `types::byte` appears.
///      `Char` maps to `char32_t`, distinct from U32 despite equal width.
///      `CChar` maps to `char`, distinct from I8 and U8 (C++ has three
///      character types at 8 bits). `CWChar`, `CChar16` and `CChar8` map to
///      `wchar_t`, `char16_t` and `char8_t`, as distinct from the integers.
///      These four are the rows with no keyword (`TkUnknown`): each is
///      reached only through its lang alias.
/// Builds BuiltinTable's rows, in BuiltinKind order. Called once, by
/// builtin_info().
pub fn make_builtin_table() -> [BuiltinInfo] {
    var rows: [BuiltinInfo]
    rows.reserve(TOTAL_BUILTINS_COUNT as usize)
    rows.push(
        BuiltinInfo(
            BuiltinKind::Void,
            TokenKind::AtVoid,
            "void",
            "void",
            0,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::Never,
            TokenKind::OpExclaim,
            "!",
            "void",
            0,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::Bool,
            TokenKind::AtBool,
            "bool",
            "bool",
            8,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I8,
            TokenKind::AtI8,
            "i8",
            "signed char",
            8,
            BF_INTEGER | BF_SIGNED,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I16,
            TokenKind::AtI16,
            "i16",
            "signed short",
            16,
            BF_INTEGER | BF_SIGNED,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I32,
            TokenKind::AtI32,
            "i32",
            "signed int",
            32,
            BF_INTEGER | BF_SIGNED,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I64,
            TokenKind::AtI64,
            "i64",
            "",
            64,
            BF_INTEGER | BF_SIGNED | BF_TARGET_CXX,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I128,
            TokenKind::AtI128,
            "i128",
            "__int128",
            128,
            BF_INTEGER | BF_SIGNED,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I256,
            TokenKind::AtI256,
            "i256",
            "_BitInt(256)",
            256,
            BF_INTEGER | BF_SIGNED,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::I512,
            TokenKind::AtI512,
            "i512",
            "_BitInt(512)",
            512,
            BF_INTEGER | BF_SIGNED,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U8,
            TokenKind::AtU8,
            "u8",
            "unsigned char",
            8,
            BF_INTEGER,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U16,
            TokenKind::AtU16,
            "u16",
            "unsigned short",
            16,
            BF_INTEGER,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U32,
            TokenKind::AtU32,
            "u32",
            "unsigned int",
            32,
            BF_INTEGER,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U64,
            TokenKind::AtU64,
            "u64",
            "",
            64,
            BF_INTEGER | BF_TARGET_CXX,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U128,
            TokenKind::AtU128,
            "u128",
            "unsigned __int128",
            128,
            BF_INTEGER,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U256,
            TokenKind::AtU256,
            "u256",
            "unsigned _BitInt(256)",
            256,
            BF_INTEGER,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::U512,
            TokenKind::AtU512,
            "u512",
            "unsigned _BitInt(512)",
            512,
            BF_INTEGER,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::USize,
            TokenKind::AtUsize,
            "usize",
            "decltype(sizeof(0))",
            0,
            BF_INTEGER | BF_TARGET_WIDTH,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::ISize,
            TokenKind::AtIsize,
            "isize",
            "decltype(static_cast<int*>(nullptr)-static_cast<int*>(nullptr))",
            0,
            BF_INTEGER | BF_SIGNED | BF_TARGET_WIDTH,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F8E4M3,
            TokenKind::AtF8E4M3,
            "f8e4m3",
            "::builtin::num::Float8::F8E4M3",
            8,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::Float8E4M3FN,
                fimpl:            FloatImpl::Corelib,
                exp:              4,
                mant:             3,
                bias:             7,
                has_inf:          false,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F8E5M2,
            TokenKind::AtF8E5M2,
            "f8e5m2",
            "::builtin::num::Float8::F8E5M2",
            8,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::Float8E5M2,
                fimpl:            FloatImpl::Corelib,
                exp:              5,
                mant:             2,
                bias:             15,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F16,
            TokenKind::AtF16,
            "f16",
            "_Float16",
            16,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::IEEEHalf,
                fimpl:            FloatImpl::Native,
                exp:              5,
                mant:             10,
                bias:             15,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::BF16,
            TokenKind::AtBf16,
            "bf16",
            "__bf16",
            16,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::BFloat,
                fimpl:            FloatImpl::Native,
                exp:              8,
                mant:             7,
                bias:             127,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F32,
            TokenKind::AtF32,
            "f32",
            "float",
            32,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::IEEESingle,
                fimpl:            FloatImpl::Native,
                exp:              8,
                mant:             23,
                bias:             127,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F64,
            TokenKind::AtF64,
            "f64",
            "double",
            64,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::IEEEDouble,
                fimpl:            FloatImpl::Native,
                exp:              11,
                mant:             52,
                bias:             1023,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F80,
            TokenKind::AtF80,
            "f80",
            "long double",
            80,
            BF_FLOAT | BF_TARGET_GATED,
            FloatLayout {
                sem:              FloatSem::X87DoubleExtended,
                fimpl:            FloatImpl::Native,
                exp:              15,
                mant:             64,
                bias:             16383,
                has_inf:          true,
                explicit_int_bit: true,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F128,
            TokenKind::AtF128,
            "f128",
            "__float128",
            128,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::IEEEQuad,
                fimpl:            FloatImpl::Libcall,
                exp:              15,
                mant:             112,
                bias:             16383,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F256,
            TokenKind::AtF256,
            "f256",
            "::builtin::num::f256_t::F256",
            256,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::Binary256,
                fimpl:            FloatImpl::Corelib,
                exp:              19,
                mant:             236,
                bias:             262143,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::F512,
            TokenKind::AtF512,
            "f512",
            "::builtin::num::f512_t::F512",
            512,
            BF_FLOAT,
            FloatLayout {
                sem:              FloatSem::Binary512,
                fimpl:            FloatImpl::Corelib,
                exp:              23,
                mant:             488,
                bias:             4194303,
                has_inf:          true,
                explicit_int_bit: false,
            },
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::Byte,
            TokenKind::AtByte,
            "byte",
            "::builtin::base::byte_t::Byte",
            8,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::Char,
            TokenKind::AtChar,
            "char",
            "char32_t",
            32,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::CChar,
            TokenKind::TkUnknown,
            "c_char",
            "char",
            8,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::CWChar,
            TokenKind::TkUnknown,
            "c_wchar",
            "wchar_t",
            0,
            BF_TARGET_WIDTH,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::CChar16,
            TokenKind::TkUnknown,
            "c_char16",
            "char16_t",
            16,
            0,
            float_layout_none(),
        ),
    )

    rows.push(
        BuiltinInfo(
            BuiltinKind::CChar8,
            TokenKind::TkUnknown,
            "c_char8",
            "char8_t",
            8,
            0,
            float_layout_none(),
        ),
    )

    // The table is built at run time (a function-local static), so it is
    // checked here, once, the first time anything asks for a row: a wrong
    // insert fails every compile, not a test.
    if !verify_builtin_table(rows) {
        kairo::std::ice_fail(
            "BuiltinTable row is out of order, incomplete, or duplicates a FloatSem",
        )
    }

    return rows
}

/// THE builtin accessor. Every per-builtin fact (spelling, C++
/// emission, width, category, float layout) is a field or predicate
/// on the returned row; there are deliberately no per-field wrappers.
///
/// \detail `bits` answers "how wide", never "which type": three widths carry
///         more than one entry (see BuiltinKind's WIDTH IS NOT IDENTITY note),
///         so read `fp` when the question is about a format. `bits == 0` on a
///         BF_TARGET_WIDTH row means "ask the store", never a width.
///
/// \detail The table is a function-local static: built on first use (C++
///         guarantees that once, thread-safe) and one object program-wide,
///         however many TUs import this module. It is not const:
///         CanonicalTypeStore::init writes the target's I64/U64 spellings
///         into it, and every reader must see that write. The vec is never
///         resized after it is built, so row pointers stay valid.
pub fn builtin_info(b: BuiltinKind) -> *BuiltinInfo {
    static builtin_table: [BuiltinInfo] = make_builtin_table()
    return &builtin_table[(b as u8) as usize]
}

/// The builtin whose C++ spelling is `cxx` (builtin_info's `cxx`, as clang
/// prints the type), or COUNT. The pointer-width pair is skipped in the
/// table: where it is not a C++ type of its own, the fixed-width kind of the
/// same spelling is the one name every unit can agree on. Where it is
/// (Target::size_type_cxx / ptrdiff_type_cxx, "" otherwise), that name is
/// the pair's and nothing else's.
pub fn builtin_for_cxx(const cxx:         string,
                       const size_cxx:    string,
                       const ptrdiff_cxx: string) -> BuiltinKind {
    if !size_cxx.is_empty() && cxx == size_cxx {
        return BuiltinKind::USize
    }

    if !ptrdiff_cxx.is_empty() && cxx == ptrdiff_cxx {
        return BuiltinKind::ISize
    }

    var n = (BuiltinKind::COUNT as u8 as usize)
    for var i: usize = 0; i < n; ++i {
        var k = ((i as u8) as BuiltinKind)
        if k == BuiltinKind::USize || k == BuiltinKind::ISize || k == BuiltinKind::Never {
            continue
        }

        // The table says `signed int` where a mangled name, the debug info
        // and clang's diagnostics say `int`; `signed char` is a type of its
        // own.
        var c = builtin_info(k)->cxx.copy()
        if c.starts_with("signed ") && c != "signed char" {
            c = c[7..c.size()].copy()
        }

        if c == cxx {
            return k
        }
    }

    return BuiltinKind::COUNT
}

/// The Kairo integer of `bits` bits and that signedness, or COUNT for a
/// width Kairo has no integer for. A C integer type maps by width alone:
/// `long` and `long long` are both i64 where both are 64 bits.
pub fn builtin_int_of(bits: u64, is_signed: bool) -> BuiltinKind {
    if bits == 8 {
        return if (is_signed) => (BuiltinKind::I8) else => BuiltinKind::U8
    }

    if bits == 16 {
        return if (is_signed) => (BuiltinKind::I16) else => BuiltinKind::U16
    }

    if bits == 32 {
        return if (is_signed) => (BuiltinKind::I32) else => BuiltinKind::U32
    }

    if bits == 64 {
        return if (is_signed) => (BuiltinKind::I64) else => BuiltinKind::U64
    }

    if bits == 128 {
        return if (is_signed) => (BuiltinKind::I128) else => BuiltinKind::U128
    }

    return BuiltinKind::COUNT
}

/// Map a type-position token kind to its builtin, or COUNT when the
/// token does not name one.
///
/// This is the WHOLE of builtin "lookup". `i32` is not a name: it
/// never enters a SymbolTable, never rides the import overlay, and is
/// never shadowable. TypeResolution asks this question of a
/// ChainType's first segment before it asks the symbol tables
/// anything, which is also why `var i32 = 3` cannot break `var x: i32`.
///
///          Deliberately NOT a scan of BuiltinTable. This runs on every
///          type-position token in every parse; a switch is a jump table and a
///          scan is 30 comparisons. verify_builtin_table() round-trips every
///          row through it, so the two cannot drift apart.
pub fn builtin_for_token(k: TokenKind) -> BuiltinKind {
    match k {
        case TokenKind::AtVoid {
            return BuiltinKind::Void
        } case TokenKind::OpExclaim {
            return BuiltinKind::Never
        } case TokenKind::AtBool {
            return BuiltinKind::Bool
        } case TokenKind::AtByte {
            return BuiltinKind::Byte
        } case TokenKind::AtChar {
            return BuiltinKind::Char
        } case TokenKind::AtI8 {
            return BuiltinKind::I8
        } case TokenKind::AtI16 {
            return BuiltinKind::I16
        } case TokenKind::AtI32 {
            return BuiltinKind::I32
        } case TokenKind::AtI64 {
            return BuiltinKind::I64
        } case TokenKind::AtI128 {
            return BuiltinKind::I128
        } case TokenKind::AtI256 {
            return BuiltinKind::I256
        } case TokenKind::AtI512 {
            return BuiltinKind::I512
        } case TokenKind::AtU8 {
            return BuiltinKind::U8
        } case TokenKind::AtU16 {
            return BuiltinKind::U16
        } case TokenKind::AtU32 {
            return BuiltinKind::U32
        } case TokenKind::AtU64 {
            return BuiltinKind::U64
        } case TokenKind::AtU128 {
            return BuiltinKind::U128
        } case TokenKind::AtU256 {
            return BuiltinKind::U256
        } case TokenKind::AtU512 {
            return BuiltinKind::U512
        } case TokenKind::AtUsize {
            return BuiltinKind::USize
        } case TokenKind::AtIsize {
            return BuiltinKind::ISize
        } case TokenKind::AtBf16 {
            return BuiltinKind::BF16
        } case TokenKind::AtF16 {
            return BuiltinKind::F16
        } case TokenKind::AtF32 {
            return BuiltinKind::F32
        } case TokenKind::AtF64 {
            return BuiltinKind::F64
        } case TokenKind::AtF80 {
            return BuiltinKind::F80
        } case TokenKind::AtF128 {
            return BuiltinKind::F128
        } case TokenKind::AtF256 {
            return BuiltinKind::F256
        } case TokenKind::AtF512 {
            return BuiltinKind::F512
        } case TokenKind::AtF8E4M3 {
            return BuiltinKind::F8E4M3
        } case TokenKind::AtF8E5M2 {
            return BuiltinKind::F8E5M2
        } default {
            return BuiltinKind::COUNT
        }
    }
}

/// The builtin a C typedef imports as when its width is the target's
/// pointer width, or COUNT for any other name: `size_t` and
/// `uintptr_t` are `usize`, `ptrdiff_t`, `intptr_t` and `ssize_t` are
/// `isize` (TypeImport::_pointer_sized walks a typedef chain asking
/// this). The names are C's, so they are spelled here beside the
/// C++ spellings of the rows they map to.
pub fn builtin_for_c_typedef(const name: string) -> BuiltinKind {
    if name == "size_t" || name == "uintptr_t" {
        return BuiltinKind::USize
    }

    if name == "ptrdiff_t" || name == "intptr_t" || name == "ssize_t" {
        return BuiltinKind::ISize
    }

    return BuiltinKind::COUNT
}

/// Whether `b` is one of C++'s character types that Kairo has no keyword
/// for (`char`, `wchar_t`, `char16_t`, `char8_t`): characters, not
/// numbers, so `as` converts them to and from the integers, they compare
/// and order, and they do no arithmetic. Kairo's own `char` (char32_t) is
/// not one: its conversions are its own (Conversion::_char_to_int).
pub fn is_c_character(b: BuiltinKind) -> bool {
    return b == BuiltinKind::CChar
        || b == BuiltinKind::CWChar
        || b == BuiltinKind::CChar16
        || b == BuiltinKind::CChar8
}

/// Every row lands at the index its `kind` names, carries a spelling
/// and a C++ emission, round-trips through builtin_for_token(), and
/// no two float rows claim the same APFloat semantics.
///
/// \detail
///   A table is only safer than a switch if a wrong insert fails the build.
///   This is that check, and the distinct-sem clause is the one that matters
///   most: two rows sharing FloatSem::IEEEHalf is the f16/bf16 conflation the
///   enum spends three paragraphs warning about, and it should break the
///   build rather than a test.
pub fn verify_builtin_table(const rows: [BuiltinInfo]) -> bool {
    if rows.size() != ((BuiltinKind::COUNT as u8) as usize) {
        return false
    }

    var seen_sem: [bool; 16] = [
        false, false, false, false, false, false, false, false,
        false, false, false, false, false, false, false, false,
    ]

    for var i = 0; i < (BuiltinKind::COUNT as u8); ++i {
        var *row = &(rows)[(i as usize)]

        if (row->kind as u8) != i {
            return false
        }

        if row->spelling == "" {
            return false
        }

        var is_float  = (row->flags & BF_FLOAT) != 0
        var is_int    = (row->flags & BF_INTEGER) != 0
        var is_target = (row->flags & BF_TARGET_WIDTH) != 0
        var is_tcxx   = (row->flags & BF_TARGET_CXX) != 0
        var is_gated  = (row->flags & BF_TARGET_GATED) != 0

        // cxx == "" must mean "ask the store", and only for the rows that say so.
        if !is_tcxx && row->cxx == "" {
            return false
        }

        if is_float && is_int {
            return false
        }

        // The gate is only implemented for a float whose representation the
        // target may lack; on any other row it would be a silent no-op.
        if is_gated && !is_float {
            return false
        }

        if is_float {
            if row->fp.sem == FloatSem::None {
                return false
            }

            if row->fp.fimpl == FloatImpl::None {
                return false
            }

            var s = (row->fp.sem as u8)
            if seen_sem[s] { // two rows, one APFloat semantics.
                return false
            }

            seen_sem[s] = true
        } else {
            if row->fp.sem != FloatSem::None {
                return false
            }

            if row->fp.fimpl != FloatImpl::None {
                return false
            }
        }

        // bits == 0 must mean "ask the store", and only for the rows that say so.
        if is_target && row->bits != 0 {
            return false
        }

        if (!is_target
            && row->bits == 0
            && row->kind != BuiltinKind::Void
            && row->kind != BuiltinKind::Never) {
            return false
        }

        // Every row round-trips through the switch above. No sentinel rows,
        // except the C character types, which have no keyword to round-trip through.
        if is_c_character(row->kind) {
            if row->tk != TokenKind::TkUnknown {
                return false
            }

            continue
        }

        if builtin_for_token(row->tk) != row->kind {
            return false
        }
    }

    return true
}


// FIXME: REFACTOR into separate files.

///
///  QualifiedType
///  const T | volatile T | atomic T | const volatile T | const atomic T
///
///  `inner` is canonical and never itself a QualifiedType (the store folds);
///  `quals` is never 0 (the store returns `inner` for that). Layout is the
///  inner's, but for the alignment of an atomic (EnumLayoutQuery).
///
pub class QualifiedType derives Type {
    pub var inner: *Type? = null
    pub var quals: u8     = 0    ///< QUAL_CONST | QUAL_VOLATILE | QUAL_ATOMIC; the key.

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::QualifiedType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::QualifiedType
    }
}

///
///  BuiltinType
///  i32 | bool | f64 | void | usize ...
///
///  A singleton. `canonical` points at ITSELF: a builtin is already fully
///  desugared, and self-canonicality is what lets the identity test
///  (a->canonical == b->canonical) work uniformly without a builtin special
///  case at every comparison site.
///
pub class BuiltinType derives Type {
    pub var builtin: BuiltinKind = BuiltinKind::Void
    /// The declaration this builtin's C++ spelling names, or null: `byte`
    /// (the Byte lang item), `f256` and `f512` (F256, F512); EmitPlan
    /// admits it wherever the builtin appears, so the spelling always has a
    /// declaration behind it.
    pub var lang_decl: *Decl? = null

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::BuiltinType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::BuiltinType
    }

    pub fn info(self) -> *BuiltinInfo {
        return builtin_info(self.builtin)
    }

    pub fn spelling(self) -> string {
        return self.info()->spelling.copy()
    }

    pub fn cxx_emission(self) -> string {
        return self.info()->cxx.copy()
    }

    fn is_integer(self) -> bool {
        return self.info()->is_integer()
    }

    fn is_signed(self) -> bool {
        return self.info()->is_signed()
    }

    fn is_float(self) -> bool {
        return self.info()->is_float()
    }
}

///
///  RecordType
///  The canonical form of a nominal type use: Foo | Foo<i32> | ns::Inner
///
///  `decl` is the CANONICAL link of the entity's redecl chain (the definition
///  once N(a) retargeted it), never whichever forward declaration a particular
///  spelling happened to bind. That is what collapses `class Foo;` and
///  `class Foo { }` to one type.
///
///  `args` holds CANONICAL generic arguments, empty for a non-generic type.
///  Uniquing is on (decl, args...), so Vec<i32> and Vec<u8> are distinct
///  entities while two spellings of Vec<i32> are one.
///
pub class RecordType derives Type {
    pub var decl: *Decl?            = null ///< canonical Class/Struct/Union/Interface/EnumDecl.
    pub var args: FrozenList<*Type>        ///< canonical generic args; empty if non-generic.
    /// The enclosing record AS SEEN through an instance, for a record
    /// nested in a generic one and named through it (`L<i32>::P`: outer is
    /// `L<i32>`, decl the pattern's P, args P's own). Null for every other
    /// record, and for the nested record named as its owner's current
    /// instantiation (`P` inside L's body; TypeFlags::InGenericOwner). Part
    /// of the identity: `L<i32>::P` and `L<f64>::P` are two types. Never a
    /// registry entry: C++ instantiates a member class with its enclosing
    /// instance, so `L<i32>`'s explicit instantiation covers it.
    pub var outer: *Type? = null

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::RecordType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::RecordType
    }

    fn is_generic_instance(self) -> bool {
        return self.args.size() > 0
    }
}

/// Whether an AssocType's `bounds` cache is filled. The values are the
/// encoding of AssocType::bounds_state. There is no "in progress": that is
/// per file and lives in Sema, not on the shared node.
pub enum BoundsState derives u8 {
    NotComputed = 0,
    Done        = 2, ///< published under a release fence.
}

///
///  AssocType
///  `T::Node` through a bound, `Self::Node` inside the interface.
///
///  `base` is what the associated type belongs to: a GenericParamType, or
///  the interface's own Self record (`record(Graph)`, `Container<V>` over
///  its own parameters) while inside the interface. `iface` is the
///  interface INSTANCE it was named through: the bound (`Container<i32>`),
///  or the interface whose Self `base` is. Codegen spells the
///  witness with. `assoc` is the requirement, the interface's associated
///  TypeAliasDecl (its redecl representative), which may be declared in a
///  base interface of `iface`. Uniqued on all three.
///
///  `T::Item::Inner` is an AssocType whose base is another AssocType: a
///  name reached through a dependent type is one rule however deep.
///
///  Always dependent: nothing about it is known until `base` is a conformer,
///  and then it is not an AssocType at all but the conformer's alias
///  (Substitution::assoc_witness).
///
pub class AssocType derives Type {
    pub var base:  *Type? = null
    pub var iface: *Type? = null
    pub var assoc: *Decl? = null
    /// A GENERIC associated type's arguments (`T::Map<K>` of `type <K>
    /// Map`), in its own parameter order; empty for every other. Part of
    /// the identity, as a record's arguments are.
    pub var args: FrozenList<*Type>
    /// The interfaces a value of this type may be used through: its
    /// requirement's own `impl` bounds read with Self := `base`, the
    /// declaring interface's parameters := `iface`'s arguments and its own
    /// parameters := `args`. NOT identity: a cache of a pure function of
    /// the three, filled by Substitution::bound_ifaces (the one place that
    /// computes it) once the requirement's clause is resolved, so that
    /// codegen can read the bound a member type is spelled through.
    /// `bounds_state` (a BoundsState as u8): 0 not computed, 2 done (published under a release
    /// fence). There is no 1: "being computed" is per TU and lives in
    /// SemaContext::assoc_busy, not on this shared node.
    pub var bounds:       FrozenList<*Type>
    pub var bounds_state: u8                = 0

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::AssocType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::AssocType
    }
}

///
///  LaneVectorType
///  __builtin_f32x4 | __builtin_u8x16 | __builtin_m32x4 ...
///
///  The 30 lane vector types and the 12 mask types: one kind keyed by
///  (lane, lanes, is_mask), one singleton per shape, made only by the store.
///  A mask's `lane` is the signed integer of its lane width (its storage),
///  its lanes read as `bool`. Self-canonical like a builtin, and a
///  copyable value that is not a record.
///
pub class LaneVectorType derives Type {
    pub var lane:    BuiltinKind = BuiltinKind::Void
    pub var lanes:   u32         = 0
    pub var is_mask: bool        = false

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::LaneVectorType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::LaneVectorType
    }

    pub fn lane_bits(self) -> u32 {
        return (builtin_info(self.lane)->bits as u32)
    }

    pub fn width_bits(self) -> u32 {
        return self.lane_bits() * self.lanes
    }

    pub fn spelling(self) -> string {
        return lane_vector_spelling(self.lane, self.lanes, self.is_mask)
    }

    pub fn is_float_lanes(self) -> bool {
        return !self.is_mask && builtin_info(self.lane)->is_float()
    }

    pub fn is_int_lanes(self) -> bool {
        return !self.is_mask && builtin_info(self.lane)->is_integer()
    }

    pub fn is_signed_lanes(self) -> bool {
        return self.is_int_lanes() && builtin_info(self.lane)->is_signed()
    }
}

///
///  LaneQueryType
///  __builtin_simd_lane<V> | __builtin_simd_mask<V>
///
///  The lane type or the mask of a type parameter's lane vector:
///  an opaque type in the generic body, equal only to itself, one singleton
///  per (base, is_mask), made only by the store. Substitution reads it at
///  each instance.
///
pub class LaneQueryType derives Type {
    pub var base:    *Type? = null
    pub var is_mask: bool   = false

    /* OVERRIDE */
    static fn classof(ptr: *const Type) -> bool {
        return ptr->kind == TypeKind::LaneQueryType
    }

    /* OVERRIDE */
    static fn type_kind() -> TypeKind {
        return TypeKind::LaneQueryType
    }
}

/// What an identifier says as a lane vector spelling.
/// `reserved`: it has the shape `__builtin_(i|u|f|m)<digits>x<digits>`;
/// `ok`: it also names one of the 42 types.
pub class LaneShape {
    pub var reserved: bool        = false
    pub var ok:       bool        = false
    pub var letter:   u8          = 0                 ///< 'i', 'u', 'f' or 'm'
    pub var bits:     u64         = 0                 ///< the digits before `x`
    pub var count:    u64         = 0                 ///< the digits after `x`
    pub var lane:     BuiltinKind = BuiltinKind::Void
    pub var is_mask:  bool        = false
}

/// The lane kind of a written (letter, width), or COUNT. A mask names the
/// signed integer of its width.
pub fn lane_kind_of(letter: u8, bits: u64) -> BuiltinKind {
    var sgn = letter == ('i' as u8) || letter == ('m' as u8)
    if letter == ('f' as u8) {
        if bits == 32 {
            return BuiltinKind::F32
        }

        if bits == 64 {
            return BuiltinKind::F64
        }

        return BuiltinKind::COUNT
    }

    if !sgn && letter != ('u' as u8) {
        return BuiltinKind::COUNT
    }

    if bits != 8 && bits != 16 && bits != 32 && bits != 64 {
        return BuiltinKind::COUNT
    }

    return builtin_int_of(bits, sgn)
}

/// Digits of `name` from `at` as a number; `end` is set to the first
/// non-digit. Saturates, so an absurd count stays out of every table.
priv fn _lane_digits(const name: string, at: usize, end: *usize) -> u64 {
    var v: u64   = 0
    var i: usize = at
    while i < name.size() && name.data()[i] >= ('0' as u8) && name.data()[i] <= ('9' as u8) {
        if v < (1 as u64) << 32 {
            v = v * 10 + ((name.data()[i] - ('0' as u8)) as u64)
        }

        ++i
    }

    *end = i
    return v
}

pub fn lane_shape_of(const name: string) -> LaneShape {
    var s   = LaneShape{}
    var pfx = "__builtin_"
    if !name.starts_with(pfx) || name.size() < pfx.size() + 4 {
        return s
    }

    var c = name.data()[pfx.size()]
    if c != ('i' as u8) && c != ('u' as u8) && c != ('f' as u8) && c != ('m' as u8) {
        return s
    }

    var e1: usize = 0
    var w         = _lane_digits(name, pfx.size() + 1, &e1)
    if e1 == pfx.size() + 1 || e1 >= name.size() || name.data()[e1] != ('x' as u8) {
        return s
    }

    var e2: usize = 0
    var n         = _lane_digits(name, e1 + 1, &e2)
    if e2 == e1 + 1 || e2 != name.size() {
        return s
    }

    s.reserved = true
    s.letter   = c
    s.bits     = w
    s.count    = n
    s.is_mask  = c == ('m' as u8)
    s.lane     = lane_kind_of(c, w)
    var total        = w * n
    var digits_exact = name == lane_spelling_raw(c, w, n)
    s.ok = s.lane != BuiltinKind::COUNT
        && digits_exact
        && (total == 128 || total == 256 || total == 512)
    return s
}

/// `__builtin_<letter><w>x<n>` with no leading zeros: the one spelling a
/// shape has, so `__builtin_f32x04` is reserved and names nothing.
pub fn lane_spelling_raw(letter: u8, w: u64, n: u64) -> string {
    var s = "__builtin_"
    s.push(letter)
    s += f"{w}x{n}"
    return s
}

pub fn lane_vector_spelling(lane: BuiltinKind, lanes: u32, is_mask: bool) -> string {
    var *i     = builtin_info(lane)
    var letter = 'i' as u8
    if is_mask {
        letter = 'm' as u8
    } else if i->is_float() {
        letter = 'f' as u8
    } else if !i->is_signed() {
        letter = 'u' as u8
    }

    return lane_spelling_raw(letter, i->bits as u64, lanes as u64)
}

/// Every name the lane types reserve: the lane vector shape and `__builtin_simd_*`.
pub fn is_reserved_lane_name(const name: string) -> bool {
    return name.starts_with("__builtin_simd_") || lane_shape_of(name).reserved
}

/// QualifiedType::quals bits. A bitset, not a bool: `volatile` is in real
/// headers (std::atomic members, MMIO wrappers), so a bool would have to be
/// replaced later.
pub
const QUAL_CONST: u8 = 1
pub
const QUAL_VOLATILE: u8 = 2
pub
const QUAL_ATOMIC: u8 = 4

/// The top-level qualifiers of a canonical; 0 for any other kind.
pub fn canon_quals(t: *Type?) -> u8 {
    if t == &null || !isa<QualifiedType>(t) {
        return 0
    }

    return cast<QualifiedType>(t)->quals
}

/// `t` with its top-level qualifiers removed; `t` itself for any other
/// kind. ONE level: `*const i32` stays `*const i32`.
pub fn canon_unqual(t: *Type?) -> *Type? {
    if t == &null || !isa<QualifiedType>(t) {
        return t
    }

    return cast<QualifiedType>(t)->inner
}

/// The address of `t` as a key word; 0 for null. Interned types compare by address.
pub fn type_word(t: *Type?) -> usize {
    if t? {
        var p: *Type = t
        return unsafe (p as unsafe *Type) as usize
    }

    return 0
}

pub fn canon_has_const(t: *Type?) -> bool {
    return (canon_quals(t) & QUAL_CONST) != 0
}

pub fn canon_has_volatile(t: *Type?) -> bool {
    return (canon_quals(t) & QUAL_VOLATILE) != 0
}

/// `t` is the type of an atomic place. A value read from one is a plain T.
pub fn canon_has_atomic(t: *Type?) -> bool {
    return (canon_quals(t) & QUAL_ATOMIC) != 0
}

/// The qualifiers a method finds on an object of type `t`: its own, but an
/// atomic is loaded first and the method gets that value, which is const.
pub fn self_quals(t: *Type?) -> u8 {
    return if (canon_has_atomic(t)) => (QUAL_CONST) else => canon_quals(t)
}

/// What `from` names (a pointee, a referee, an element) may be reached as
/// `to`: `to` keeps every qualifier of `from`, and both or neither is
/// atomic. A plain access to an atomic place, or an atomic one to a place
/// others access plainly, is a race either way.
pub fn quals_fit(from: *Type?, to: *Type?) -> bool {
    return (canon_quals(from) & ~canon_quals(to)) == 0
        && canon_has_atomic(from) == canon_has_atomic(to)
}

/// The qualifiers written on the syntax node `t` that enter identity:
/// restrict, eval and the effects are facts about a declaration or a use,
/// not about which type it is.
pub fn written_quals(t: *Type) -> u8 {
    var q: u8 = 0
    if t->is_const() {
        q = q | QUAL_CONST
    }

    if t->is_volatile() {
        q = q | QUAL_VOLATILE
    }

    if t->is_atomic() {
        q = q | QUAL_ATOMIC
    }

    return q
}
