/// --- The Kairo Project ----------------- AST/Context/CanonicalTypes.k --- ///
///
/// THE canonical type store. One per build, owned by
/// GlobalDisambigTable. Hands out uniqued, fully-desugared Type nodes
/// so that `a->canonical == b->canonical` is type identity.
///
///   \detail
///     Base.k states the invariant this class exists to make true:
///
///         canonical always points to the fully-desugared type, qualifiers
///         included. Type identity is (a->canonical == b->canonical).
///
///     That is a claim about POINTERS, and pointers are only comparable inside
///     one uniquing domain. Kairo has one ASTContext per fid, so a per-fid
///     store would make the invariant false the moment two TUs both write
///     `i32`, which is every pair of TUs. Monomorphization and the
///     instantiation cache key on canonical identity, so the failure would
///     surface as silently duplicated instantiations rather than as an error.
///     Hence: ONE store, global, mutex-guarded.
///
///   \par Qualifiers ARE in the key
///     `const Foo` and `Foo` are two canonicals: qualified(CONST, Foo) and
///     Foo. The wrapper is one interned node per (quals, inner) pair, and it
///     is the ONLY place a qualifier lives on a canonical: `inner` is never
///     itself a QualifiedType (qualified() folds), and no other kind carries
///     a cv bit. `const T&` is cxx_lref(qualified(CONST, T)). A canonical
///     that dropped the cv bit would merge `pair<const K, T>` with
///     `pair<K, T>`, `g(const int*)` with `g(int*)`, and `W<const int>` with
///     `W<int>`.
///     FunctionPointerType::modes is in the key too: `fn(@inout i32)` and
///     `fn(i32)` are two canonicals (AST/ParamMode.k).
///
///     "Same type ignoring qualifiers" is canon_unqual(a) == canon_unqual(b)
///     (CanonicalNodes.k); that question is asked by shape queries and by
///     signature identity at parameter top level, and nowhere else.
///
///     PointerType::is_unsafe_ptr is NOT a qualifier here. `unsafe *T` chooses the
///     pointer's representation; it says nothing about the pointee. It stays
///     a field on the pointer and in the pointer's key.
///
///   \par Arena
///     Its own, not any ASTContext's. release_from(Parsing) resets a fid's
///     ast_alloc, and a canonical shared with every importer of that fid
///     cannot die with the file that first mentioned it.
///
///   \par Threading
///     P/N/T are per-TU parallel (Compiler/Spec/Pipeline.md hard invariant #4),
///     so two
///     threads WILL ask for `*i32` at once. Every mutating entry point takes
///     the write lock. The lock is uncontended in the common case because a
///     TU asks for each distinct type shape once, not once per use.
///
///   Layer: AST/Context. Imports AST only: never Sema (cycle rule, mirrors
///   SymbolTable and NameLookup).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "atomic"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/AddrRanges.hh"
ffi "c++" import "Native/Placement.hh" // construct_at, via ArenaCleanups::make
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::DeclFacts::{
    PackSetOrder,
    decl_dedup_pack_args,
    decl_in_generic_owner,
    decl_pack_set_at,
}
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BoundsState,
    BuiltinKind,
    BuiltinType,
    LaneQueryType,
    LaneVectorType,
    QUAL_ATOMIC,
    QUAL_CONST,
    QUAL_VOLATILE,
    QualifiedType,
    RecordType,
    builtin_info,
    canon_quals,
    canon_unqual,
    type_word,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    OpaqueFFIType,
    PointerType,
    SetType,
    TypeExpr,
    ValueOp,
    VectorType,
}
import AST::ParamMode::ParamMode
import Location::SourceRange::SourceRange
import Memory::ArenaAllocator::ArenaAllocator
import Memory::ArenaCleanups::ArenaCleanups
import Memory::SmallList::push_small
import Native::Thread::sema_mint_rank
import Support::EvalHash::{
    GOLDEN_RATIO_MIX,
    SPLITMIX64_MUL1,
    SPLITMIX64_MUL2,
}
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// 64-bit mixer (splitmix64 finalizer). Used to fold component pointers
/// into a bucket key. Only ever a HINT: every bucket hit is confirmed by
/// a structural compare, so a collision costs a comparison, never a
/// wrong answer.
pub fn canon_mix(x: u64) -> u64 {
    var z = x + GOLDEN_RATIO_MIX
    z = (z ^ z >> 30) * SPLITMIX64_MUL1
    z = (z ^ z >> 27) * SPLITMIX64_MUL2
    return z ^ z >> 31
}

pub fn canon_hash_ptr(h: u64, p: unsafe *void) -> u64 {
    return canon_mix(h ^ (p as usize as u64))
}

pub fn canon_hash_u64(h: u64, v: u64) -> u64 {
    return canon_mix(h ^ v)
}

/// Uniquing tables + the arena the canonical nodes live in.
pub class CanonicalTypeStore {
    /// How a lang item orders an expanded enum pack (DeclFacts::PackSetOrder;
    /// the Panic item's type-id order). Set once by the driver, before Sema.
    pub var pack_order: unsafe *PackSetOrder = &null

    /// Canonical nodes outlive every fid, so they get their own arena rather
    /// than any ASTContext's. 256 KiB start: a large build interns a few
    /// thousand distinct type shapes, not hundreds of thousands.
    priv var _arena: ArenaAllocator = ArenaAllocator(256 * 1024)
    /// _arena is shared() under this leaf lock, not `_mu`: every node carries
    /// ArenaLists (annotations, qualifier spans) bound to it, whose writers
    /// need not hold `_mu` (ArenaAllocator).
    priv var _arena_mu: kairo::std::Mutex
    /// What _arena builds that owns heap memory (a node type deriving
    /// HeapOwner), destroyed before the arena goes. shared() under
    /// `_arena_mu`.
    priv var _cleanups: ArenaCleanups

    /// One lock for the whole store. Finer granularity is possible (per-kind
    /// tables) but pointless until a profile shows contention: each TU asks for
    /// each distinct shape ONCE and reads its own `canonical` slots after.
    priv var _mu:        kairo::std::SharedMutex
    priv var _nullptr_t: *Type?                  = null ///< see nullptr_t()

    /// Indexed by BuiltinKind; COUNT slots, filled eagerly in init().
    priv var _builtins: [*Type]

    /// bucket hash -> candidate nodes. One table for every uniqued kind: the
    /// hash already folds in the TypeKind, so cross-kind collisions are as rare
    /// as same-kind ones and are rejected by the same structural compare.
    /// Keyed by canon hash >> 1 (_key): the mix reaches every u64, including
    /// DenseMap's reserved ~0 / ~0-1. Buckets compare structurally, so the
    /// folded collision costs a comparison, never correctness. Bucket
    /// pointers from _bucket are used only before the _insert that follows.
    priv var _table: llvm::DenseMap<u64, [*Type]>

    /// Interned `T?`s with no record yet (lowered still null). Every TU's
    /// NullableTypeLowering asks for the unlowered ones, and nullables()
    /// walks the whole table to find them, and the table only grows. At 0
    /// there is nothing to find, and the walk is skipped
    /// (has_unlowered_nullables).
    priv var _unlowered_nullables: usize = 0

    /// Every interned `T?` that may still lack a record, in intern order;
    /// nullables() drops the lowered ones as it goes. It lets nullables()
    /// visit only the buckets holding one instead of the whole table (the
    /// count above stays nonzero while any later TU's `T?` waits).
    priv var _pending_nullables: [*NullableType]

    /// A type with QUAL_ATOMIC was interned: some file of the build names an
    /// atomic place (has_atomics).
    priv var _atomics: bool = false

    /// Pointer width in bits, for usize/isize. Set by init(); 64 until then.
    priv var _ptr_bits: usize = 64

    /// sizeof(wchar_t) in bits, for c_wchar's layout. Set by init().
    priv var _wchar_bits: usize = 32

    /// sizeof / alignof(long double) in bits, for f80's layout. Set by init().
    priv var _ld_bits:  usize = 128
    priv var _ld_align: usize = 128

    priv var _ready: bool = false

    fn CanonicalTypeStore(self) {
        self._arena.shared(unsafe &self._arena_mu)
        self._cleanups.shared(unsafe &self._arena_mu)
        self._table.reserve(256)
    }

    fn op finally (self) {
        self._cleanups.run()
    }

    /// Build the builtin singletons. Idempotent and lock-guarded: the
    /// driver may call it once, or every SemaContext may call it
    /// defensively, and the result is the same.
    ///
    /// ### Parameters
    /// - `ptr_bits`: target pointer width, for usize/isize. Everything else
    ///   has a width fixed by its name.
    /// - `int64_is_long`: whether the target's int64_t is `long` rather
    ///   than `long long` (LLP64, Darwin, every 32-bit target). Spells
    ///   i64/u64.
    /// - `ld_bits`, `ld_align`: sizeof / alignof(long double) in bits on the
    ///   target. f80's STORAGE: 80 value bits occupy 96 on i386 and 128
    ///   on x86_64, and the row's `bits` column is the value width.
    ///   0 means unfilled and keeps the x86_64 128/128.
    /// - `wchar_bits`: sizeof(wchar_t) in bits, for c_wchar (32, or 16 on
    ///   Windows). 0 means unfilled and keeps 32.
    /// - `aligns`: each builtin's alignment in bits, indexed by
    ///   BuiltinKind (TargetOptions::builtin_align). A missing or 0 row aligns
    ///   that builtin to its width.
    ///
    /// the i64/u64 spellings are written into BuiltinTable itself,
    /// not onto the nodes: every emitter reads builtin_info()->cxx,
    /// and the table is as build-wide as this store. First caller
    /// wins here, so the table is written exactly once.
    pub fn init(self,
                ptr_bits:      usize,
                int64_is_long: bool,
                ld_bits:       usize,
                ld_align:      usize,
                wchar_bits:    usize,
                aligns:        [const usize;]) {
        var lock = kairo::std::LockGuard(self._mu)
        if self._ready {
            return
        }

        self._ptr_bits = ptr_bits
        if wchar_bits != 0 {
            self._wchar_bits = wchar_bits
        }

        if ld_bits != 0 && ld_align != 0 {
            self._ld_bits  = ld_bits
            self._ld_align = ld_align
        }

        builtin_info(BuiltinKind::I64)->cxx = if int64_is_long => ("signed long")
                                              else => "signed long long"
        builtin_info(BuiltinKind::U64)->cxx = if int64_is_long => ("unsigned long")
                                              else => "unsigned long long"

        var n = (BuiltinKind::COUNT as u8 as usize)
        for var i: usize = 0; i < n; ++i {
            var        b   = ((i as u8) as BuiltinKind)
            var unsafe *bt = self._alloc<BuiltinType>()
            bt->kind       = TypeKind::BuiltinType
            bt->range      = SourceRange::invalid()
            bt->builtin    = b
            bt->type_flags = FlagSet<Type::TypeFlags, u8>()
            bt->init_annotations(&self._arena)
            bt->init_spans(&self._arena)

            var bits = builtin_info(b)->bits
            if b == BuiltinKind::USize || b == BuiltinKind::ISize {
                bits = self._ptr_bits
            }

            if b == BuiltinKind::CWChar {
                bits = self._wchar_bits
            }

            bt->size_bits  = bits as u64
            bt->align_bits = bits
            if i < aligns.size() && aligns[i] != 0 && bits != 0 {
                bt->align_bits = aligns[i]
            }

            // The one row whose storage is not its value width. Where f80 is
            // gated off this is never reached by a resolved type, so the
            // target's non-x87 long double size does no harm here.
            if b == BuiltinKind::F80 {
                bt->size_bits  = self._ld_bits as u64
                bt->align_bits = self._ld_align
            }

            // A builtin is its own canonical. Uniform self-canonicality is what
            // lets every identity test read `->canonical` without a special
            // case for primitives.
            var unsafe *ty = bt
            ty->canonical = unsafe (ty as *BuiltinType?)
            self._builtins.push(unsafe (ty as *BuiltinType))
        }

        self._ready = true
    }

    /// Whether init() has run: a Sema context exists, so the table may
    /// hold more than nothing.
    pub fn is_ready(self) -> bool {
        return self._ready
    }

    /// # Public factories
    ///
    /// CONTRACT for every one of these: components passed in are ALREADY
    /// canonical. Passing a syntax node yields a canonical that is not canonical
    /// and quietly breaks identity, so TypeResolution resolves bottom-up and
    /// never calls these with a raw parse node.

    pub fn builtin(self, b: BuiltinKind) -> *Type? {
        var i = (b as u8 as usize)
        if i >= self._builtins.size() {
            return &null
        }

        return self._builtins[i]
    }

    /// The lane vector or mask of `lanes` lanes of `lane`: one
    /// singleton per shape. `lane` of a mask is the signed integer of its
    /// width. `align_bits` is the target's alignment for the shape;
    /// the first caller fixes it, and every caller of one build computes the
    /// same answer from the one command-line level.
    pub fn lane_vector(self,
                       lane:       BuiltinKind,
                       lanes:      u32,
                       is_mask:    bool,
                       align_bits: usize) -> *Type? {
        var h = canon_hash_u64(0, (TypeKind::LaneVectorType as u8))
        h = canon_hash_u64(h, (lane as u8) as u64)
        h = canon_hash_u64(
            h,
            ((lanes as u64) << 1) | (if (is_mask) => (1 as u64) else => (0 as u64)),
        )

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::LaneVectorType {
                    continue
                }

                var *lv = cast<LaneVectorType>(c)
                if lv->lane == lane && lv->lanes == lanes && lv->is_mask == is_mask {
                    return c
                }
            }
        }

        var unsafe *lt = self._alloc<LaneVectorType>()
        lt->kind       = TypeKind::LaneVectorType
        lt->range      = SourceRange::invalid()
        lt->type_flags = FlagSet<Type::TypeFlags, u8>()
        lt->lane       = lane
        lt->lanes      = lanes
        lt->is_mask    = is_mask
        lt->size_bits  = (builtin_info(lane)->bits as u64) * (lanes as u64)
        lt->align_bits = align_bits
        lt->init_annotations(&self._arena)
        lt->init_spans(&self._arena)

        var unsafe *ty = lt
        ty->canonical = unsafe (ty as *LaneVectorType?)
        self._insert(h, unsafe (ty as *LaneVectorType))
        return unsafe (ty as *LaneVectorType)
    }

    /// THE lane query of the dependent `base` (`__builtin_simd_lane<V>`,
    /// or `__builtin_simd_mask<V>` with `is_mask`).
    pub fn lane_query(self, base: *Type?, is_mask: bool) -> *Type? {
        if base == &null {
            return &null
        }

        var h = canon_hash_u64(0, (TypeKind::LaneQueryType as u8))
        h = canon_hash_ptr(h, unsafe (type_word(base) as unsafe *void))
        h = canon_hash_u64(h, if (is_mask) => (1 as u64) else => (0 as u64))
        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::LaneQueryType {
                    continue
                }

                var *q = cast<LaneQueryType>(c)
                if q->base == base && q->is_mask == is_mask {
                    return c
                }
            }
        }

        var unsafe *qt = self._alloc<LaneQueryType>()
        qt->kind       = TypeKind::LaneQueryType
        qt->range      = SourceRange::invalid()
        qt->type_flags = FlagSet<Type::TypeFlags, u8>()
        qt->base       = base
        qt->is_mask    = is_mask
        qt->init_annotations(&self._arena)
        qt->init_spans(&self._arena)

        var unsafe *ty = qt
        ty->canonical = unsafe (ty as *LaneQueryType?)
        self._absorb_flags(unsafe (ty as *LaneQueryType), base)
        ty->type_flags.set(Type::TypeFlags::IsDependent)
        ty->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        self._insert(h, unsafe (ty as *LaneQueryType))
        return unsafe (ty as *LaneQueryType)
    }

    /// The canonical nominal type for `decl` instantiated at `args`.
    /// `decl` MUST be the canonical redecl link (the definition where one
    /// exists). Passing a forward declaration forks the entity in two.
    pub fn record(self, decl: *Decl?, args_in: unsafe *[*Type]) -> *Type? {
        return self.record_in(decl, args_in, &null)
    }

    /// `decl`, a record nested in a generic one, seen through the
    /// enclosing record `outer` (`L<i32>::P`; RecordType::outer). Null
    /// `outer` is record(): the plain type, flagged InGenericOwner when
    /// `decl`'s owners are generic (it then names their current
    /// instantiation).
    pub fn record_in(self, decl: *Decl?, args_in: unsafe *[*Type], outer: *Type?) -> *Type? {
        if decl == &null {
            return &null
        }

        var        key:  [*Type]
        var unsafe *args         = self.key_args(decl, args_in, unsafe &key)

        var h = canon_hash_u64(0, (TypeKind::RecordType as u8))
        h = canon_hash_ptr(h, unsafe (decl as unsafe *void))
        var n: usize = 0
        if args != &null {
            n = args->size()
        }

        h = canon_hash_u64(h, n as u64)
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_ptr(h, unsafe ((*args)[i] as unsafe *void))
        }

        if outer != &null {
            h = canon_hash_ptr(h, unsafe (outer as unsafe *void))
        }

        var lock  = kairo::std::LockGuard(self._mu)
        var *hit? = self._probe_record(h, decl, args, n, outer)
        if hit != &null {
            return hit
        }

        var unsafe *rt = self._alloc<RecordType>()
        rt->kind  = TypeKind::RecordType
        rt->range = SourceRange::invalid()
        rt->decl  = decl
        rt->outer = outer
        rt->init_annotations(&self._arena)
        rt->init_spans(&self._arena)

        if n > 0 {
            var unsafe **buf = self._alloc_array<*Type>(n)
            for var i: usize = 0; i < n; ++i {
                buf[i] = (*args)[i]
            }

            rt->args.from_raw(buf, n)
        } else {
            rt->args.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        }

        var unsafe *ty = rt
        ty->canonical = unsafe (ty as *RecordType?)
        // A generic instance is exactly as dependent as its arguments.
        for var i: usize = 0; i < n; ++i {
            self._absorb_flags(unsafe (ty as *RecordType), (*args)[i])
        }

        // A template over a member type of a generic owner (`vector<Op>` or
        // `[Op]` in `L<T>`'s body, Op being L<T>::Op) is as dependent as
        // `vector<T>` (Type::is_open_arg): Op has no spelling outside L's
        // template until the owner's parameters are bound, so a registry
        // instance made now is one no instance of L uses, and its explicit
        // instantiation names an unbound T. Substitution forms the instance
        // over the bound owner.
        for var i: usize = 0; i < n; ++i {
            if (*args)[i]->in_generic_owner() {
                ty->type_flags.set(Type::TypeFlags::IsDependent)
                ty->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
            }
        }

        // ...and a member type as its enclosing instance; one named as its
        // owner's current instantiation carries the owner's parameters
        // implicitly.
        if outer != &null {
            self._absorb_flags(unsafe (ty as *RecordType), outer)
        } else if decl_in_generic_owner(decl) {
            ty->type_flags.set(Type::TypeFlags::InGenericOwner)
        }

        self._insert(h, unsafe (ty as *RecordType))
        return unsafe (ty as *RecordType)
    }

    /// The cv-qualified form of `inner`. `quals` is a QUAL_* bitset. Zero
    /// returns `inner` unchanged; an already-qualified `inner` folds, so
    /// qualified(CONST, qualified(VOLATILE, T)) is ONE node carrying both
    /// bits and a QualifiedType never wraps a QualifiedType. Layout is the
    /// inner's: a qualifier changes what may be done with the object, not
    /// its bytes. A C++ reference type takes no qualifier: it is returned
    /// as is.
    pub fn qualified(self, inner: *Type?, quals: u8) -> *Type? {
        if inner == &null {
            return &null
        }

        if quals == 0 {
            return inner
        }

        // cv on a reference is ignored ([dcl.ref]/1): `const S` over S := U&
        // is U&. A written `const T&` qualifies the referee, never the ref.
        if isa<CXXLValueRefType>(inner) || isa<CXXRValueRefType>(inner) {
            return inner
        }

        var *base? = inner
        var q      = quals
        if isa<QualifiedType>(inner) {
            q    = q | cast<QualifiedType>(inner)->quals
            base = cast<QualifiedType>(inner)->inner
        }

        if (q & ~(QUAL_CONST | QUAL_VOLATILE | QUAL_ATOMIC)) != 0 {
            kairo::std::ice_fail(
                "CanonicalTypeStore::qualified: bit outside const/volatile/atomic",
            )
        }

        var h = canon_hash_u64(0, (TypeKind::QualifiedType as u8))
        h = canon_hash_ptr(h, unsafe (type_word(base) as unsafe *void))
        h = canon_hash_u64(h, q)

        var lock  = kairo::std::LockGuard(self._mu)
        var *hit? = self._probe_qualified(h, base, q)
        if hit != &null {
            return hit
        }

        var unsafe *qt = self._alloc<QualifiedType>()
        qt->kind  = TypeKind::QualifiedType
        qt->range = SourceRange::invalid()
        qt->inner = base
        qt->quals = q
        qt->init_annotations(&self._arena)
        qt->init_spans(&self._arena)
        // The mixin bits mirror the key so anything that reads `flags` off a
        // canonical (a printer) sees the same answer. Nothing keys on them.
        if (q & QUAL_CONST) != 0 {
            qt->add_const()
        }

        if (q & QUAL_VOLATILE) != 0 {
            qt->add_volatile()
        }

        if (q & QUAL_ATOMIC) != 0 {
            qt->add_atomic()
            self._atomics = true
        }

        var unsafe *ty = qt
        ty->canonical = unsafe (ty as *QualifiedType?)
        ty->size_bits  = unwrap!(base)->size_bits
        ty->align_bits = unwrap!(base)->align_bits
        self._absorb_flags(unsafe (ty as *QualifiedType), base)
        self._insert(h, unsafe (ty as *QualifiedType))
        return unsafe (ty as *QualifiedType)
    }

    /// `*T` and `unsafe *T` are two entities, not one type with a flag: the
    /// conversion lattice will not cross between them, so safety is part of
    /// the uniquing key.
    pub fn pointer(self, pointee: *Type?, is_unsafe: bool = false) -> *Type? {
        return self._unary(TypeKind::PointerType, pointee, is_unsafe)
    }

    pub fn nullable(self, inner: *Type?) -> *Type? {
        return self._unary(TypeKind::NullableType, inner)
    }

    // No vector()/set_of()/map_of()/tuple(): `[T]`, `{T}`, `{K: V}` and
    // `(A, B)` canonicalize to the Vector/HashSet/HashMap lang RECORDS
    // (TypeResolve::_lang_record) and the TupleN record (SemaContext::
    // tuple_record), and a second way to build a structural canonical would
    // fork the identity of the same written type. The VectorType/SetType/
    // MapType/TupleType arms below stay: those kinds still exist as SYNTAX
    // nodes and pass through qualified() and the dedup probes.

    /// `const T&` is cxx_lref(qualified(CONST, T)): the reference has no
    /// qualifiers of its own, the referee carries them, and the referee is
    /// the whole key. A reference to a reference collapses ([dcl.ref]/6):
    /// `S&` and `S&&` over `S := U&` are `U&`, so a forwarding reference
    /// deduced from an lvalue substitutes to the lvalue reference C++ has,
    /// and cv on the inner reference is dropped ([dcl.ref]/1).
    pub fn cxx_lref(self, referee: *Type?) -> *Type? {
        var *r? = canon_unqual(referee)
        if r != &null && isa<CXXLValueRefType>(r) {
            return r
        }

        if r != &null && isa<CXXRValueRefType>(r) {
            return self._unary(
                TypeKind::CXXLValueRefType,
                cast<CXXRValueRefType>(r)->referee,
            )
        }

        return self._unary(TypeKind::CXXLValueRefType, referee)
    }

    /// `S&&` over a reference is that reference: `U&` stays `U&`, `U&&`
    /// stays `U&&` ([dcl.ref]/6, as cxx_lref).
    pub fn cxx_rref(self, referee: *Type?) -> *Type? {
        var *r? = canon_unqual(referee)
        if r != &null && (isa<CXXLValueRefType>(r) || isa<CXXRValueRefType>(r)) {
            return r
        }

        return self._unary(TypeKind::CXXRValueRefType, referee)
    }

    /// Fixed array with a KNOWN extent. `[T; N]` where N is not yet a constant
    /// has no canonical: TypeResolution marks that node instantiation-
    /// dependent and leaves it for the evaluator rather than inventing an
    /// identity that would collide `[T; N]` with `[T; M]`.
    pub fn array(self, element: *Type?, extent: u64) -> *Type? {
        if element == &null {
            return &null
        }

        var h = canon_hash_u64(0, (TypeKind::FixedArrayType as u8))
        h = canon_hash_ptr(h, unsafe (element as unsafe *void))
        h = canon_hash_u64(h, extent)

        var lock  = kairo::std::LockGuard(self._mu)
        var *hit? = self._probe_array(h, element, extent)
        if hit != &null {
            return hit
        }

        var unsafe *at = self._alloc<FixedArrayType>()
        at->kind          = TypeKind::FixedArrayType
        at->range         = SourceRange::invalid()
        at->element       = element
        at->size_expr     = &null // canonical form carries the VALUE, not the expr.
        at->is_incomplete = false
        at->extent_param  = &null
        at->init_annotations(&self._arena)
        at->init_spans(&self._arena)
        // The extent is the identity, and a canonical FixedArrayType has no
        // size_expr to read it back from; stash it in size_bits so layout and
        // dumps can recover it without re-evaluating anything.
        at->size_bits = extent

        var unsafe *ty = at
        ty->canonical = unsafe (ty as *FixedArrayType?)
        self._absorb_flags(unsafe (ty as *FixedArrayType), element)
        self._insert(h, unsafe (ty as *FixedArrayType))
        return unsafe (ty as *FixedArrayType)
    }

    /// C's array of unknown bound, `T[]`, as a foreign header has it (a
    /// Kairo file's `[T;]` is the Slice lang item instead). Its own
    /// identity, apart from `[T; 0]`: both have no elements to lay out, but
    /// they are different C++ types, and a template argument spelled from
    /// the canonical has to say which: `unique_ptr<int[]>` is the array
    /// specialization, `unique_ptr<int[0]>` is not a valid one.
    pub fn incomplete_array(self, element: *Type?) -> *Type? {
        if element == &null {
            return &null
        }

        var h = canon_hash_u64(0, (TypeKind::FixedArrayType as u8))
        h = canon_hash_ptr(h, unsafe (element as unsafe *void))
        h = canon_hash_u64(h, 0x696e636f6d706c74) // a salt no extent shares the bucket by.

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::FixedArrayType {
                    continue
                }

                var *a = cast<FixedArrayType>(c)
                if a->element == element && a->is_incomplete {
                    return c
                }
            }
        }

        var unsafe *at = self._alloc<FixedArrayType>()
        at->kind          = TypeKind::FixedArrayType
        at->range         = SourceRange::invalid()
        at->element       = element
        at->size_expr     = &null
        at->is_incomplete = true
        at->extent_param  = &null
        at->init_annotations(&self._arena)
        at->init_spans(&self._arena)
        at->size_bits = 0

        var unsafe *ty = at
        ty->canonical = unsafe (ty as *FixedArrayType?)
        self._absorb_flags(unsafe (ty as *FixedArrayType), element)
        self._insert(h, unsafe (ty as *FixedArrayType))
        return unsafe (ty as *FixedArrayType)
    }

    /// `[T; N]` for a generic VALUE parameter N (`param`, its canonical
    /// GenericParamType): dependent, keyed on (element, param), substituted
    /// to array() per instance (Compiler/Spec/Eval.md#generic-value-parameters).
    pub fn array_of_param(self, element: *Type?, param: *Type?) -> *Type? {
        if element == &null || param == &null {
            return &null
        }

        var h = canon_hash_u64(0, (TypeKind::FixedArrayType as u8))
        h = canon_hash_ptr(h, unsafe (element as unsafe *void))
        h = canon_hash_ptr(h, unsafe (param as unsafe *void))

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::FixedArrayType {
                    continue
                }

                var *a = cast<FixedArrayType>(c)
                if a->element == element && a->extent_param == param {
                    return c
                }
            }
        }

        var unsafe *at = self._alloc<FixedArrayType>()
        at->kind          = TypeKind::FixedArrayType
        at->range         = SourceRange::invalid()
        at->element       = element
        at->size_expr     = &null
        at->is_incomplete = false
        at->extent_param  = param
        at->init_annotations(&self._arena)
        at->init_spans(&self._arena)
        at->size_bits = 0

        var unsafe *ty = at
        ty->canonical = unsafe (ty as *FixedArrayType?)
        self._absorb_flags(unsafe (ty as *FixedArrayType), element)
        self._absorb_flags(unsafe (ty as *FixedArrayType), param)
        self._insert(h, unsafe (ty as *FixedArrayType))
        return unsafe (ty as *FixedArrayType)
    }

    /// `[T; n]` with a run-time `n`: one canonical per element type, apart
    /// from every `[T; N]`. The length belongs to the object, so the type
    /// carries none (size_bits 0, no extent_param).
    pub fn runtime_array(self, element: *Type?) -> *Type? {
        if element == &null {
            return &null
        }

        var h = canon_hash_u64(0, (TypeKind::FixedArrayType as u8))
        h = canon_hash_ptr(h, unsafe (element as unsafe *void))
        h = canon_hash_u64(h, 0x72756e74696d65) // a salt no extent shares the bucket by.

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::FixedArrayType {
                    continue
                }

                var *a = cast<FixedArrayType>(c)
                if a->element == element && a->runtime_extent {
                    return c
                }
            }
        }

        var unsafe *at = self._alloc<FixedArrayType>()
        at->kind           = TypeKind::FixedArrayType
        at->range          = SourceRange::invalid()
        at->element        = element
        at->size_expr      = &null
        at->is_incomplete  = false
        at->extent_param   = &null
        at->runtime_extent = true
        at->init_annotations(&self._arena)
        at->init_spans(&self._arena)
        at->size_bits = 0

        var unsafe *ty = at
        ty->canonical = unsafe (ty as *FixedArrayType?)
        self._absorb_flags(unsafe (ty as *FixedArrayType), element)
        self._insert(h, unsafe (ty as *FixedArrayType))
        return unsafe (ty as *FixedArrayType)
    }

    /// A generic VALUE argument (`4` of `Buf<4>`): a canonical TypeExpr
    /// holding the exact integer, keyed on it, never dependent. The slot's
    /// declared type is the parameter's, so the value alone is the identity
    /// (Compiler/Spec/Eval.md#generic-value-parameters).
    pub fn value_arg(self, neg: bool, mag: u64) -> *Type {
        var h = canon_hash_u64(0, (TypeKind::TypeExpr as u8))
        h = canon_hash_u64(h, if (neg) => (1 as u64) else => (0))
        h = canon_hash_u64(h, mag)

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::TypeExpr {
                    continue
                }

                var *v = cast<TypeExpr>(c)
                if v->is_exact() && v->vneg == neg && v->vmag == mag {
                    return c
                }
            }
        }

        var unsafe *te = self._alloc<TypeExpr>()
        te->kind     = TypeKind::TypeExpr
        te->range    = SourceRange::invalid()
        te->expr     = &null
        te->is_value = true
        te->vneg     = neg
        te->vmag     = mag
        te->vop      = ValueOp::Literal
        te->vtok     = TokenKind::TkUnknown
        te->vdecl    = &null
        te->vty      = &null
        te->vbytes   = &null
        te->settled  = &null
        te->vops.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        te->type_flags = FlagSet<Type::TypeFlags, u8>()
        te->init_annotations(&self._arena)
        te->init_spans(&self._arena)

        var unsafe *ty = te
        ty->canonical = unsafe (ty as *TypeExpr?)
        self._insert(h, unsafe (ty as *TypeExpr))
        return unsafe (ty as *TypeExpr)
    }

    /// A value Sema keeps for C++ to compute (Compiler/Spec/Eval.md#value-nodes): an array extent
    /// or generic value argument over value parameters, eval names and
    /// eval calls that does not fold (ValueOp). Keyed on the node's own
    /// fields and its operands' canonicals, which are interned themselves,
    /// so two nodes are the same type exactly when they are the same
    /// expression. Dependent when an operand is (a value parameter).
    /// `nexp`: a Call's explicit generic arguments, the first `nexp` of
    /// `ops` (kept in vmag; `sz<i32>()` and `sz<i64>()` are two values).
    pub fn value_expr(self,
                      vk:   ValueOp,
                      tok:  TokenKind,
                      decl: *Decl?,
                      ops:  unsafe *[*Type],
                      ty:   *Type?,
                      nexp: u64 = 0) -> *Type {
        var n: usize = 0
        if ops != &null {
            n = ops->size()
        }

        var h = canon_hash_u64(0, (TypeKind::TypeExpr as u8))
        h = canon_hash_u64(h, 0x5645)       // apart from value_arg's keys.
        h = canon_hash_u64(h, (vk as u8))
        h = canon_hash_u64(h, (tok as u32))
        h = canon_hash_ptr(h, (if (decl != null) => (unsafe (unwrap!(decl) as unsafe *void)) else => &null))
        h = canon_hash_ptr(h, unsafe (type_word(ty) as unsafe *void))
        h = canon_hash_u64(h, n as u64)
        h = canon_hash_u64(h, nexp)
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_ptr(h, unsafe ((*ops)[i] as unsafe *void))
        }

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::TypeExpr {
                    continue
                }

                var *v = cast<TypeExpr>(c)
                if !v->is_value
                    || v->vop != vk
                    || v->vtok != tok
                    || v->vdecl != decl
                    || v->vty != ty
                    || v->vmag != nexp {
                    continue
                }

                if v->vops.size() != n {
                    continue
                }

                var same = true
                for var k: usize = 0; k < n; ++k {
                    if v->vops[k] != (*ops)[k] {
                        same = false
                        break
                    }
                }

                if same {
                    return c
                }
            }
        }

        var unsafe *te = self._alloc<TypeExpr>()
        te->kind     = TypeKind::TypeExpr
        te->range    = SourceRange::invalid()
        te->expr     = &null
        te->is_value = true
        te->vneg     = false
        te->vmag     = nexp
        te->vop      = vk
        te->vtok     = tok
        te->vdecl    = decl
        te->vty      = ty
        te->vbytes   = &null
        te->settled  = &null
        if n > 0 {
            var unsafe **buf = self._alloc_array<*Type>(n)
            for var i: usize = 0; i < n; ++i {
                buf[i] = (*ops)[i]
            }

            te->vops.from_raw(buf, n)
        } else {
            te->vops.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        }

        te->type_flags = FlagSet<Type::TypeFlags, u8>()
        te->init_annotations(&self._arena)
        te->init_spans(&self._arena)

        var unsafe *t = te
        t->canonical = unsafe (t as *TypeExpr?)
        for var i: usize = 0; i < n; ++i {
            self._absorb_flags(unsafe (t as *TypeExpr), (*ops)[i])
        }

        if ty != &null {
            self._absorb_flags(unsafe (t as *TypeExpr), ty)
        }

        self._insert(h, unsafe (t as *TypeExpr))
        return unsafe (t as *TypeExpr)
    }

    /// What names computed value `e` in a type: `x`, the value found for it or
    /// `e` itself, or what an earlier ask settled on. How far a value is
    /// computed depends on when it is asked (a type not resolved yet, a body
    /// another module lowered), and `[i32; f(3)]` must be one type in every
    /// file of the build.
    pub fn settle(self, e: *TypeExpr, x: *Type) -> *Type {
        var lock = kairo::std::LockGuard(self._mu)
        if e->settled == &null {
            e->settled = x
        }

        return unwrap!(e->settled)
    }

    /// A value kept as bytes, keyed on them: two values with the same bytes
    /// are one node wherever they are written. ValueOp::Str, a string
    /// literal's decoded bytes with `ty` the string record
    /// (Compiler/Spec/Eval.md#eval-classes), or ValueOp::Float, a float's
    /// text with `ty` its type (null for a literal that has none yet).
    pub fn value_bytes(self, vk: ValueOp, bytes: [const u8;], ty: *Type?) -> *Type {
        var n = bytes.size()
        var h = canon_hash_u64(0, (TypeKind::TypeExpr as u8))
        h = canon_hash_u64(h, 0x5354)     // apart from value_arg's and value_expr's keys.
        h = canon_hash_u64(h, (vk as u8))
        h = canon_hash_u64(h, n as u64)
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_u64(h, (bytes)[i])
        }

        h = canon_hash_ptr(h, unsafe (type_word(ty) as unsafe *void))

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::TypeExpr {
                    continue
                }

                var *v = cast<TypeExpr>(c)
                if !v->is_value || v->vop != vk || v->vty != ty || v->vmag != (n as u64) {
                    continue
                }

                var same = true
                for var k: usize = 0; k < n; ++k {
                    if v->vbytes[k] != (bytes)[k] {
                        same = false
                        break
                    }
                }

                if same {
                    return c
                }
            }
        }

        var unsafe *te = self._alloc<TypeExpr>()
        te->kind     = TypeKind::TypeExpr
        te->range    = SourceRange::invalid()
        te->expr     = &null
        te->is_value = true
        te->vneg     = false
        te->vmag     = (n as u64)
        te->vop      = vk
        te->vtok     = TokenKind::TkUnknown
        te->vdecl    = &null
        te->vty      = ty
        var unsafe *buf = self._alloc_array<u8>(n + 1)
        for var i: usize = 0; i < n; ++i {
            buf[i] = (bytes)[i]
        }

        buf[n]      = (0)
        te->vbytes  = unsafe (buf as kairo::std::ConstPtr<u8>)
        te->settled = &null
        te->vops.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        te->type_flags = FlagSet<Type::TypeFlags, u8>()
        te->init_annotations(&self._arena)
        te->init_spans(&self._arena)

        var unsafe *t = te
        t->canonical = unsafe (t as *TypeExpr?)
        if ty != &null {
            self._absorb_flags(unsafe (t as *TypeExpr), ty)
        }

        self._insert(h, unsafe (t as *TypeExpr))
        return unsafe (t as *TypeExpr)
    }

    /// `modes` is parallel to `params`, or null for all-Value (every
    /// caller that has no modes to offer (an imported C++ function type,
    /// which spells reference kinds as types, not modes) passes null).
    /// Modes are in the key: `fn(@inout i32)` and `fn(i32)` are two
    /// entities, because a closure's type IS this canonical and the mode
    /// must survive `apply(f: fn(i32) -> i32)`.
    ///
    /// So is the panic effect (Compiler/Spec/Panic.md#declared-sets): `panics`, and `pset`, the
    /// canonical set (null or empty for a bare `panic` with no set known).
    /// `fn() panic(E) -> i32` and `fn() -> i32` are two types, converted by
    /// subset (Conversion's fn rung); a call through a value of one adds
    /// its set. The caller passes the set CANONICAL (EffectPropagation's
    /// canonical_set: each type once, in the one order): the store only
    /// compares it element by element, it cannot spell types to sort them.
    ///
    /// And so is `raw`: `unsafe fn(A) -> R` is the plain function pointer
    /// `R(*)(A)`, one word, which a capturing closure cannot be; `fn(A) ->
    /// R` is the `__kairo_fn` value, three words, which holds either. Two
    /// canonicals, because the C++ spelling (an ABI) differs; a raw one
    /// widens to the value implicitly, never back (Conversion's fn rung).
    ///
    /// `nx` is `@unwind(never) unsafe fn`, `R(*)(A) noexcept`, another C++
    /// type again; only a raw type has it.
    pub fn func(self,
                params: *[*Type],
                modes:  unsafe *[ParamMode],
                ret:    *Type?,
                panics: bool = false,
                pset:   unsafe *[*Type] = &null,
                raw:    bool = false,
                cc:     u8 = 0,
                nx:     bool = false) -> *Type {
        var n: usize = 0
        if !is_null_addr(params) {
            n = params->size()
        }

        if modes != &null && modes->size() != n {
            kairo::std::ice_fail(
                "CanonicalTypeStore::func: modes not parallel to params",
            )
        }

        var ns: usize = 0
        if pset != &null && panics {
            ns = pset->size()
        }

        var h = canon_hash_u64(0, (TypeKind::FunctionPointerType as u8))
        h = canon_hash_ptr(h, unsafe (type_word(ret) as unsafe *void))
        h = canon_hash_u64(h, n as u64)
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_ptr(h, unsafe ((*params)[i] as unsafe *void))
            h = canon_hash_u64(h, (self._mode_at(modes, i) as u8))
        }

        h = canon_hash_u64(h, if (panics) => (1 as u64) else => (0))
        for var i: usize = 0; i < ns; ++i {
            h = canon_hash_ptr(h, unsafe ((*pset)[i] as unsafe *void))
        }

        h = canon_hash_u64(h, if (raw) => (1 as u64) else => (0))
        h = canon_hash_u64(h, cc)
        h = canon_hash_u64(h, if (raw && nx) => (1 as u64) else => (0))

        var lock = kairo::std::LockGuard(self._mu)
        var *hit? = self._probe_func(
            h,
            params,
            modes,
            n,
            ret,
            panics,
            pset,
            ns,
            raw,
            cc,
            raw && nx,
        )

        if hit != &null {
            return hit
        }

        var unsafe *ft = self._alloc<FunctionPointerType>()
        ft->kind            = TypeKind::FunctionPointerType
        ft->range           = SourceRange::invalid()
        ft->return_type     = ret
        ft->is_unprototyped = false
        ft->is_raw          = raw
        ft->call_conv       = cc
        ft->is_noexcept     = raw && nx
        ft->init_annotations(&self._arena)
        ft->init_spans(&self._arena)

        if n > 0 {
            var unsafe **buf = self._alloc_array<*Type>(n)
            var unsafe *mb   = self._alloc_array<ParamMode>(n)
            for var i: usize = 0; i < n; ++i {
                buf[i] = (*params)[i]
                mb[i]  = self._mode_at(modes, i)
            }

            ft->params.from_raw(buf, n)
            ft->modes.from_raw(mb, n)
        } else {
            ft->params.from_raw(unsafe (&null as unsafe *(*Type)), 0)
            ft->modes.from_raw(&null, 0)
        }

        ft->canon_panics = panics
        if ns > 0 {
            var unsafe **sb = self._alloc_array<*Type>(ns)
            for var i: usize = 0; i < ns; ++i {
                sb[i] = (*pset)[i]
            }

            ft->panic_set.from_raw(sb, ns)
        } else {
            ft->panic_set.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        }

        var unsafe *ty = ft
        ty->canonical = unsafe (ty as *FunctionPointerType?)
        // The value is `__kairo_fn`'s three pointers (__f, __o, __t); the
        // raw one is the function pointer alone.
        ty->size_bits  = (if (raw) => (self._ptr_bits) else => self._ptr_bits * 3) as u64
        ty->align_bits = self._ptr_bits
        if ret != &null {
            self._absorb_flags(unsafe (ty as *FunctionPointerType), ret)
        }

        for var i: usize = 0; i < n; ++i {
            self._absorb_flags(
                unsafe (ty as *FunctionPointerType),
                (*params)[i],
            )
        }

        self._insert(h, unsafe (ty as *FunctionPointerType))
        return unsafe (ty as *FunctionPointerType)
    }

    priv fn _mode_at(self, modes: unsafe *[ParamMode], i: usize) -> ParamMode {
        if modes == &null {
            return ParamMode::Value
        }

        return (*modes)[i]
    }

    /// The canonical stand-in for a generic parameter. Uniqued on
    /// (owner decl, index) rather than on the name: two params named `T` in two
    /// different templates are different entities, and one param referred to by
    /// twenty spellings is one entity.
    /// `element_of` is for pack_element.
    pub fn generic_param(self,
                         owner:      *Decl?,
                         index:      u32,
                         is_pack:    bool,
                         element_of: *GenericParamType? = null) -> *Type? {
        if owner == &null {
            return &null
        }

        var h = canon_hash_u64(0, (TypeKind::GenericParamType as u8))
        h = canon_hash_ptr(h, unsafe (owner as unsafe *void))
        h = canon_hash_u64(h, index)
        if element_of != &null {
            h = canon_hash_u64(h, 1)
        }

        var lock  = kairo::std::LockGuard(self._mu)
        var *hit? = self._probe_gparam(h, owner, index, element_of)
        if hit != &null {
            return hit
        }

        var unsafe *gp = self._alloc<GenericParamType>()
        gp->kind        = TypeKind::GenericParamType
        gp->range       = SourceRange::invalid()
        gp->param_name  = &null // canonical form has no spelling; owner+index IS the identity.
        gp->param_index = index
        gp->is_pack     = is_pack
        gp->owner       = owner
        gp->element_of  = element_of
        gp->init_annotations(&self._arena)
        gp->init_spans(&self._arena)

        gp->type_flags = FlagSet<Type::TypeFlags, u8>()
        gp->type_flags.set(Type::TypeFlags::IsDependent)
        gp->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        if is_pack {
            gp->type_flags.set(Type::TypeFlags::ContainsUnexpandedPack)
        }

        var unsafe *ty = gp
        ty->canonical = unsafe (ty as *GenericParamType?)
        self._insert(h, unsafe (ty as *GenericParamType))
        return unsafe (ty as *GenericParamType)
    }

    /// One element of the canonical pack `pack`, for the argument list of a
    /// pack parameter (GenericParamType::element_of).
    pub fn pack_element(self, pack: *GenericParamType) -> *Type? {
        return self.generic_param(pack->owner, pack->param_index, true, pack)
    }

    /// An associated type of `base` through interface instance `iface`
    /// (AssocType). Dependent by construction, whatever `base` is: even
    /// `record(Graph)`, a non-dependent record, stands for every conformer
    /// while it is the interface's Self.
    pub fn assoc(self,
                 base:  *Type?,
                 iface: *Type?,
                 assoc: *Decl?,
                 args:  unsafe *[*Type] = &null) -> *Type? {
        if base == &null || iface == &null || assoc == &null {
            return &null
        }

        var n: usize = 0
        if args != &null {
            n = args->size()
        }

        var h = canon_hash_u64(0, (TypeKind::AssocType as u8))
        h = canon_hash_ptr(h, unsafe (type_word(base) as unsafe *void))
        h = canon_hash_ptr(h, unsafe (type_word(iface) as unsafe *void))
        h = canon_hash_ptr(h, unsafe (assoc as unsafe *void))
        h = canon_hash_u64(h, n as u64)
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_ptr(h, unsafe ((*args)[i] as unsafe *void))
        }

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != TypeKind::AssocType {
                    continue
                }

                var *a = cast<AssocType>(c)
                if a->base != base
                    || a->iface != iface
                    || a->assoc != assoc
                    || a->args.size() != n {
                    continue
                }

                var same = true
                for var k: usize = 0; k < n; ++k {
                    if a->args[k] != (*args)[k] {
                        same = false
                        break
                    }
                }

                if same {
                    return c
                }
            }
        }

        var unsafe *at = self._alloc<AssocType>()
        at->kind  = TypeKind::AssocType
        at->range = SourceRange::invalid()
        at->base  = base
        at->iface = iface
        at->assoc = assoc
        if n > 0 {
            var unsafe **buf = self._alloc_array<*Type>(n)
            for var i: usize = 0; i < n; ++i {
                buf[i] = (*args)[i]
            }

            at->args.from_raw(buf, n)
        } else {
            at->args.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        }

        at->bounds.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        at->bounds_state = BoundsState::NotComputed as u8
        at->init_annotations(&self._arena)
        at->init_spans(&self._arena)

        var unsafe *ty = at
        ty->canonical = unsafe (ty as *AssocType?)
        self._absorb_flags(unsafe (ty as *AssocType), base)
        self._absorb_flags(unsafe (ty as *AssocType), iface)
        for var i: usize = 0; i < n; ++i {
            self._absorb_flags(unsafe (ty as *AssocType), (*args)[i])
        }

        ty->type_flags.set(Type::TypeFlags::IsDependent)
        ty->type_flags.set(Type::TypeFlags::IsInstantiationDependent)
        self._insert(h, unsafe (ty as *AssocType))
        return unsafe (ty as *AssocType)
    }

    /// Fill `a`'s bound cache (AssocType::bounds) with `bs`. The store
    /// owns the storage; Substitution::bound_ifaces computes the list.
    pub fn set_assoc_bounds(self, a: *AssocType?, bs: [const *Type;]) {
        if a == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        // Readers take the list without the lock once the state reads 2
        // (Substitution::bound_ifaces): set once, never rewritten. Two TUs
        // that computed it side by side computed the same list.
        if a->bounds_state == (BoundsState::Done as u8) {
            return
        }

        var n = bs.size()
        if n > 0 {
            var unsafe **buf = self._alloc_array<*Type>(n)
            for var i: usize = 0; i < n; ++i {
                buf[i] = (bs)[i]
            }

            a->bounds.from_raw(buf, n)
        } else {
            a->bounds.from_raw(unsafe (&null as unsafe *(*Type)), 0)
        }

        cxx::std::atomic_thread_fence(cxx::std::memory_order_release)
        a->bounds_state = BoundsState::Done as u8
    }

    /// An opaque C++ type, keyed by its spelling. Genuinely a black box:
    /// two FFI headers naming `std::FILE` denote the same thing, and Kairo has
    /// nothing else to compare. `nameless`: OpaqueFFIType::nameless, which
    /// the spelling decides.
    pub fn opaque(self, const spelling: string, nameless: bool = false) -> *Type {
        var h = canon_hash_u64(0, (TypeKind::OpaqueFFIType as u8))
        var n = spelling.size()
        for var i: usize = 0; i < n; ++i {
            h = canon_hash_u64(h, (spelling.data()[i]))
        }

        var lock  = kairo::std::LockGuard(self._mu)
        var *hit? = self._probe_opaque(h, spelling)
        if hit != &null {
            return hit
        }

        var unsafe *ot = self._alloc<OpaqueFFIType>()
        ot->kind  = TypeKind::OpaqueFFIType
        ot->range = SourceRange::invalid()
        ot->name  = (h as u32)
        var unsafe *buf = self._alloc_array<u8>(n + 1)
        for var i: usize = 0; i < n; ++i {
            buf[i] = spelling.data()[i]
        }

        buf[n]       = (0)
        ot->sp       = unsafe (buf as kairo::std::ConstPtr<u8>)
        ot->sp_len   = (n as u32)
        ot->alias    = &null
        ot->nameless = nameless
        ot->init_annotations(&self._arena)
        ot->init_spans(&self._arena)

        var unsafe *ty = ot
        ty->canonical = unsafe (ty as *OpaqueFFIType?)
        self._insert(h, unsafe (ty as *OpaqueFFIType))
        return unsafe (ty as *OpaqueFFIType)
    }

    /// Record `sugared` (an opaque keyed by a typedef's spelling) as naming
    /// `target`, the opaque of its canonical type. First writer wins: a
    /// second set that reads the same spelling as another canonical type
    /// (two headers, two `MP`s) leaves the first alias alone, and a
    /// target that is itself an alias is refused so a lookup is one step.
    pub fn alias_opaque(self, sugared: *Type?, target: *Type?) {
        if sugared == &null || target == &null || sugared == target {
            return
        }

        if !isa<OpaqueFFIType>(sugared) || !isa<OpaqueFFIType>(target) {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        var *s   = cast<OpaqueFFIType>(sugared)
        if s->alias != &null || cast<OpaqueFFIType>(target)->alias != &null {
            return
        }

        cxx::std::atomic_thread_fence(cxx::std::memory_order_release)
        s->alias = target
    }

    /// `t` with a typedef'd opaque (OpaqueFFIType::alias) read as the opaque
    /// of its canonical type, `t` itself for any other type. `keep_cv`: a
    /// cv-qualified one keeps its cv on the target; off, the answer is
    /// unqualified, for comparing two types up to cv.
    pub fn unaliased(self, t: *Type, keep_cv: bool) -> *Type? {
        var *u?        = canon_unqual(t)
        var a:  *Type? = null
        if u != &null && isa<OpaqueFFIType>(u) {
            a = cast<OpaqueFFIType>(u)->alias
        }

        if !keep_cv {
            return if (a != &null) => (a) else => u
        }

        if a == &null {
            return t
        }

        return self.qualified(a, canon_quals(t))
    }

    /// `args` as an instance's identity, for the record type (record_in)
    /// and its registry entry alike:
    ///   a typedef'd opaque is its target (unaliased), cv kept: C++ has
    ///     one specialization for `vector<MP>` and `vector<int S::*>`, and
    ///     a deduced `vector<MP>` has to be the one a header returns;
    ///   an enum's expanded pack is a set (decl_dedup_pack_args), and so is a
    ///     set-holding lang item's (the PanicYield handle's), so duplicates
    ///     are gone before the type has an identity.
    /// `args` itself when neither changes anything, else `scratch` holding
    /// the key: fewer, reordered (PackSetOrder) or unaliased.
    pub fn key_args(self,
                    decl:    *Decl?,
                    args:    unsafe *[*Type],
                    scratch: unsafe *[*Type]) -> unsafe *[*Type] {
        if args == &null {
            return args
        }

        var set = args->size() > 1 && decl_pack_set_at(decl, self.pack_order) != usize::MAX
        var aliased = false
        for var i: usize = 0; i < args->size() && !aliased; ++i {
            aliased = self.unaliased((*args)[i], true) != (*args)[i]
        }

        if !set && !aliased {
            return args
        }

        for var i: usize = 0; i < args->size(); ++i {
            scratch->push(unwrap!(self.unaliased((*args)[i], true)))
        }

        if set {
            decl_dedup_pack_args(decl, scratch, self.pack_order)
        }

        return scratch
    }

    /// # Identity

    /// The identity test Base.k defines, as a function. Qualifiers INCLUDED:
    /// they are in the key, so `const i32` and `i32` are not identical here.
    static fn identical(a: *Type?, b: *Type?) -> bool {
        if a == &null || b == &null {
            return false
        }

        var *ca? = a->canonical
        var *cb? = b->canonical
        if ca == &null || cb == &null {
            return false
        }

        return ca == cb
    }

    /// Identity with the TOP-LEVEL qualifiers of both sides ignored. What a
    /// shape query and parameter-level signature identity want; nothing else.
    static fn identical_unqualified(a: *Type?, b: *Type?) -> bool {
        if a == &null || b == &null {
            return false
        }

        var *ca? = canon_unqual(a->canonical)
        var *cb? = canon_unqual(b->canonical)
        if ca == &null || cb == &null {
            return false
        }

        return ca == cb
    }

    /// # Internals

    priv fn <T> _alloc(self) -> unsafe *T {
        return self._cleanups.make<T>(&self._arena)
    }

    priv fn <T> _alloc_array(self, n: usize) -> unsafe *T {
        if n == 0 {
            return &null
        }

        var mem: unsafe *void = self._arena.alloc(sizeof(T) * n, alignof(T))
        __builtin_set_mem(unsafe (mem as unsafe *u8), 0, sizeof(T) * n)
        return unsafe (mem as unsafe *T)
    }

    priv fn _insert(self, h: u64, ty: *Type?) {
        var bucket: *[*Type] = &self._table[CanonicalTypeStore::_key(h)]
        push_small(bucket, unwrap!(ty))
    }

    priv fn _bucket(self, h: u64) -> *[*Type]? {
        var it = self._table.find(CanonicalTypeStore::_key(h))
        if it == self._table.end() {
            return null
        }

        return &it->second
    }

    priv static inline fn _key(h: u64) -> u64 {
        return h >> 1
    }

    /// Dependence propagates UP: a composite is dependent iff a component is.
    /// Mirrors propagate_flags in Types.k, but reads through `canonical` since
    /// that is what a component is here.
    priv fn _absorb_flags(self, parent: *Type, child: *Type?) {
        if child == &null {
            return
        }

        parent->type_flags.add_all(child->type_flags)
    }

    /// Shared body for the one-component kinds. Each has exactly one child
    /// slot at a different field name, so the probe and the fill switch on
    /// kind; everything else is identical.
    ///
    /// ### Parameters
    /// - `is_unsafe`: PointerType's key bit. Every other kind passes false,
    ///   which folds a constant into the hash and leaves their keys
    ///   unchanged relative to each other.
    priv fn _unary(self, k: TypeKind, child: *Type?, is_unsafe: bool = false) -> *Type? {
        if child == &null {
            return &null
        }

        var h = canon_hash_u64(0, (k as u8))
        h = canon_hash_ptr(h, unsafe (child as unsafe *void))
        h = canon_hash_u64(h, if (is_unsafe) => (1 as u64) else => (0))

        var lock = kairo::std::LockGuard(self._mu)
        var *b?  = self._bucket(h)
        if b != &null {
            for var i: usize = 0; i < b->size(); ++i {
                var *c = (*b)[i]
                if c->kind != k {
                    continue
                }

                if self._unary_child(c) != child {
                    continue
                }

                // Two pointers to the same pointee are still two types when
                // they disagree on safety; the hash separates them, this is
                // what keeps a bucket collision from merging them anyway.
                if k == TypeKind::PointerType {
                    if cast<PointerType>(c)->is_unsafe_ptr != is_unsafe {
                        continue
                    }
                }

                if k == TypeKind::NullableType {
                    Self::_seen(cast<NullableType>(c))
                }

                return c
            }
        }

        var ty: *Type? = null
        match k {
            case TypeKind::PointerType {
                var unsafe *n = self._alloc<PointerType>()
                n->pointee       = child
                n->length        = 0
                n->is_unsafe_ptr = is_unsafe
                ty               = unsafe (n as *PointerType?)
                unwrap!(ty)->size_bits  = self._ptr_bits as u64
                unwrap!(ty)->align_bits = self._ptr_bits
            } case TypeKind::NullableType {
                var unsafe *n = self._alloc<NullableType>()
                n->inner     = child
                n->lowered   = &null
                n->seen_rank = u64::MAX // _alloc zero-fills; no initializer runs.
                Self::_seen(unsafe (n as *NullableType))
                ty = unsafe (n as *NullableType?)
                self._unlowered_nullables += 1
                self._pending_nullables.push(unsafe (n as *NullableType))
            } case TypeKind::VectorType {
                var unsafe *n = self._alloc<VectorType>()
                n->element = child
                ty         = unsafe (n as *VectorType?)
            } case TypeKind::SetType {
                var unsafe *n = self._alloc<SetType>()
                n->element = child
                ty         = unsafe (n as *SetType?)
            } case TypeKind::CXXLValueRefType {
                var unsafe *n = self._alloc<CXXLValueRefType>()
                n->referee = child
                ty         = unsafe (n as *CXXLValueRefType?)
            } case TypeKind::CXXRValueRefType {
                var unsafe *n = self._alloc<CXXRValueRefType>()
                n->referee = child
                ty         = unsafe (n as *CXXRValueRefType?)
            } default {
                return &null
            }
        }

        unwrap!(ty)->kind  = k
        unwrap!(ty)->range = SourceRange::invalid()
        unwrap!(ty)->init_annotations(&self._arena)
        unwrap!(ty)->init_spans(&self._arena)
        unwrap!(ty)->canonical = ty
        self._absorb_flags(unwrap!(ty), child)
        self._insert(h, ty)
        return ty
    }

    /// The single child of a one-component canonical, or null for other kinds.
    /// NullableType::seen_rank: the calling thread's group, or 0 outside
    /// any group's Sema. Under the write lock.
    priv static fn _seen(n: *NullableType) {
        var r = *sema_mint_rank()
        if r == u64::MAX {
            r = 0
        }

        if r < n->seen_rank {
            n->seen_rank = r
        }
    }

    priv fn _unary_child(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        match t->kind {
            case TypeKind::PointerType {
                return cast<PointerType>(t)->pointee
            } case TypeKind::NullableType {
                return cast<NullableType>(t)->inner
            } case TypeKind::VectorType {
                return cast<VectorType>(t)->element
            } case TypeKind::SetType {
                return cast<SetType>(t)->element
            } case TypeKind::CXXLValueRefType {
                return cast<CXXLValueRefType>(t)->referee
            } case TypeKind::CXXRValueRefType {
                return cast<CXXRValueRefType>(t)->referee
            } default {
                return &null
            }
        }
    }

    /// ## probes (called under the write lock)

    priv fn _probe_qualified(self, h: u64, inner: *Type?, quals: u8) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::QualifiedType {
                continue
            }

            var *q = cast<QualifiedType>(c)
            if q->inner == inner && q->quals == quals {
                return c
            }
        }

        return &null
    }

    priv fn _probe_record(self,
                          h:     u64,
                          decl:  *Decl,
                          args:  unsafe *[*Type],
                          n:     usize,
                          outer: *Type?) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::RecordType {
                continue
            }

            var *r = cast<RecordType>(c)
            if r->decl != decl {
                continue
            }

            if r->outer != outer {
                continue
            }

            if r->args.size() != n {
                continue
            }

            var same = true
            for var j: usize = 0; j < n; ++j {
                if r->args[j] != (*args)[j] {
                    same = false
                    break
                }
            }

            if same {
                return c
            }
        }

        return &null
    }

    priv fn _probe_map(self, h: u64, key: *Type, value: *Type) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::MapType {
                continue
            }

            var *m = cast<MapType>(c)
            if m->key == key && m->value == value {
                return c
            }
        }

        return &null
    }

    priv fn _probe_array(self, h: u64, element: *Type, extent: u64) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::FixedArrayType {
                continue
            }

            var *a = cast<FixedArrayType>(c)
            if a->element != element {
                continue
            }

            if a->extent_param != &null || a->is_incomplete || a->runtime_extent {
                continue
            }

            if a->size_bits == extent {
                return c
            }
        }

        return &null
    }

    /// `t`'s twin with `raw` set: the same signature and effect, the
    /// other spelling. `nx` asks for the `@unwind(never)` raw one. `t`
    /// itself when it is not a canonical `fn` type or already is that kind.
    pub fn fn_with_raw(self, t: *Type?, raw: bool, nx: bool = false) -> *Type? {
        if t == &null || t->kind != TypeKind::FunctionPointerType {
            return t
        }

        var *f = cast<FunctionPointerType>(t)
        // A convention's type is always raw: it has no `fn` value twin.
        if f->is_unprototyped
            || (f->is_raw == raw && (!nx || f->is_noexcept))
            || (f->call_conv != 0 && !nx) {
            return t
        }

        var ps: [*Type]
        var ms: [ParamMode]
        for var i: usize = 0; i < f->params.size(); ++i {
            ps.push(f->params[i])
            ms.push(f->modes[i])
        }

        var pset: [*Type]
        for var i: usize = 0; i < f->panic_set.size(); ++i {
            pset.push(f->panic_set[i])
        }

        return self.func(
            &ps,
            unsafe &ms,
            f->return_type,
            f->canon_panics,
            unsafe &pset,
            raw,
            f->call_conv,
            nx || f->is_noexcept,
        )
    }

    priv fn _probe_func(self,
                        h:      u64,
                        params: *[*Type],
                        modes:  unsafe *[ParamMode],
                        n:      usize,
                        ret:    *Type?,
                        panics: bool,
                        pset:   unsafe *[*Type],
                        ns:     usize,
                        raw:    bool,
                        cc:     u8,
                        nx:     bool) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::FunctionPointerType {
                continue
            }

            var *f = cast<FunctionPointerType>(c)
            if f->return_type != ret {
                continue
            }

            if f->params.size() != n {
                continue
            }

            if f->canon_panics != panics {
                continue
            }

            if f->is_raw != raw {
                continue
            }

            if f->call_conv != cc {
                continue
            }

            if f->is_noexcept != nx {
                continue
            }

            if f->panic_set.size() != ns {
                continue
            }

            var same = true
            for var j: usize = 0; j < n; ++j {
                if f->params[j] != (*params)[j] {
                    same = false
                    break
                }

                if f->modes[j] != self._mode_at(modes, j) {
                    same = false
                    break
                }
            }

            for var j: usize = 0; same && j < ns; ++j {
                if f->panic_set[j] != (*pset)[j] {
                    same = false
                }
            }

            if same {
                return c
            }
        }

        return &null
    }

    priv fn _probe_gparam(self,
                          h:          u64,
                          owner:      *Decl,
                          index:      u32,
                          element_of: *GenericParamType?) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::GenericParamType {
                continue
            }

            var *g = cast<GenericParamType>(c)
            if g->owner == owner && g->param_index == index && g->element_of == element_of {
                return c
            }
        }

        return &null
    }

    /// C++'s `std::nullptr_t`, the one opaque `&null` takes when passed to C++.
    /// An opaque is keyed by its spelling (never a per-file imm), so a
    /// header's `nullptr_t` and the one a call deduces are one type.
    pub fn nullptr_t(self) -> *Type {
        {
            var lock = kairo::std::LockGuard(self._mu)
            if self._nullptr_t != &null {
                return self._nullptr_t
            }
        }

        var *t   = self.opaque("std::nullptr_t")
        var lock = kairo::std::LockGuard(self._mu)
        if self._nullptr_t == &null {
            self._nullptr_t = t
        }

        return self._nullptr_t
    }

    priv fn _probe_opaque(self, h: u64, const spelling: string) -> *Type? {
        var *b? = self._bucket(h)
        if b == &null {
            return &null
        }

        for var i: usize = 0; i < b->size(); ++i {
            var *c = (*b)[i]
            if c->kind != TypeKind::OpaqueFFIType {
                continue
            }

            if cast<OpaqueFFIType>(c)->text() == spelling {
                return c
            }
        }

        return &null
    }

    /// ## nullable lowering (writer: NullableTypeLowering)

    /// Every canonical `T?` interned so far, by any TU. A snapshot: the
    /// caller lowers each after the lock is released, since minting the
    /// record re-enters this table.
    /// The lowered ones may be left out: the caller skips them. The rest come
    /// in table iteration order, as a whole-table walk would give them: the
    /// buckets holding a pending `T?`, ordered by address (DenseMap iterates
    /// its bucket array in address order), each read front to back. That
    /// visits a few buckets instead of every canonical per TU.
    pub fn nullables(self) -> [*NullableType] {
        var out:     [*NullableType]
        var lock                     = kairo::std::LockGuard(self._mu)
        var keep:    [*NullableType]
        var buckets: [usize]
        for var i: usize = 0; i < self._pending_nullables.size(); ++i {
            var *n = self._pending_nullables[i]
            if n->lowered != &null {
                continue
            }

            keep.push(n)
            var h = canon_hash_u64(0, (TypeKind::NullableType as u8))
            h = canon_hash_ptr(h, unsafe (n->inner as unsafe *void))
            h = canon_hash_u64(h, 0)
            var *b? = self._bucket(h)
            if b != &null {
                buckets.push(unsafe (b as unsafe *void) as usize)
            }
        }

        self._pending_nullables = keep
        buckets.sort()
        for var i: usize = 0; i < buckets.size(); ++i {
            if i > 0 && buckets[i] == buckets[i - 1] {
                continue
            }

            var unsafe *b = unsafe (buckets[i] as unsafe *[*Type])
            for var j: usize = 0; j < b->size(); ++j {
                var *c = (*b)[j]
                if c->kind == TypeKind::NullableType {
                    out.push(cast<NullableType>(c))
                }
            }
        }

        return out
    }

    /// Record `r` as what `n` is to C++, once. TUs lower in parallel and
    /// all reach the same interned record, so a second writer is a no-op,
    /// never a different answer.
    pub fn set_nullable_lowered(self, n: *NullableType?, r: *Type?) {
        if n == &null || r == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        if n->lowered == &null {
            n->lowered = r
            if self._unlowered_nullables > 0 {
                self._unlowered_nullables -= 1
            }
        }
    }

    /// Whether the build has an atomic place at all. A file that uses one
    /// interned its type while it was checked, whichever file declares it,
    /// so false means AtomicLowering has nothing to find in the caller's.
    pub fn has_atomics(self) -> bool {
        var lock = kairo::std::LockGuard(self._mu)
        return self._atomics
    }

    /// Whether some interned `T?` still has no record. False means
    /// nullables() would hand back only types the caller skips.
    pub fn has_unlowered_nullables(self) -> bool {
        var lock = kairo::std::LockGuard(self._mu)
        return self._unlowered_nullables > 0
    }

    /// ## a live check's sweep (Tooling/LiveCheck.k, before it frees trees)

    /// Does `c` itself name something of a dead tree: a declaration (or an
    /// expression) whose address is in `dead`, or a dropped instance's node
    /// (`shells`)? These are the kinds whose KEY holds such an address.
    priv fn _names_dead(self,
                        c:      *Type,
                        dead:   *kairo::AddrRanges,
                        shells: *llvm::DenseSet<u64>) -> bool {
        match c->kind {
            case TypeKind::RecordType {
                var *d? = cast<RecordType>(c)->decl
                return d != &null
                    && (dead->has(unsafe (d as unsafe *const void))
                        || shells->contains(d as usize as u64))
            } case TypeKind::GenericParamType {
                var *g = cast<GenericParamType>(c)
                if g->owner != &null
                    && (dead->has(unsafe (unwrap!(g->owner) as unsafe *const void))
                        || shells->contains((if (g->owner != null) => (unwrap!(g->owner) as usize) else => (0 as usize)) as u64)) {
                    return true
                }

                return g->param_name != &null
                    && dead->has(unsafe (unwrap!(g->param_name) as unsafe *const void))
            } case TypeKind::AssocType {
                var *a? = cast<AssocType>(c)->assoc
                return a != &null && dead->has(unsafe (a as unsafe *const void))
            } case TypeKind::TypeExpr {
                var *t = cast<TypeExpr>(c)
                if t->vdecl != &null && dead->has(unsafe (unwrap!(t->vdecl) as unsafe *const void)) {
                    return true
                }

                return t->expr != &null && dead->has(unsafe (unwrap!(t->expr) as unsafe *const void))
            } case TypeKind::FixedArrayType {
                var *f = cast<FixedArrayType>(c)
                return f->size_expr != &null
                    && dead->has(unsafe (unwrap!(f->size_expr) as unsafe *const void))
            } default {
                return false
            }
        }
    }

    /// The canonical nodes `c` is built from.
    priv fn _parts(self, c: *Type, out: *[*Type?]) {
        match c->kind {
            case TypeKind::RecordType {
                var *r = cast<RecordType>(c)
                for var i: usize = 0; i < r->args.size(); ++i {
                    out->push(r->args[i])
                }

                out->push(r->outer)
            } case TypeKind::QualifiedType {
                out->push(cast<QualifiedType>(c)->inner)
            } case TypeKind::PointerType {
                out->push(cast<PointerType>(c)->pointee)
            } case TypeKind::NullableType {
                out->push(cast<NullableType>(c)->inner)
            } case TypeKind::FixedArrayType {
                var *f = cast<FixedArrayType>(c)
                out->push(f->element)
                out->push(f->extent_param)
            } case TypeKind::VectorType {
                out->push(cast<VectorType>(c)->element)
            } case TypeKind::SetType {
                out->push(cast<SetType>(c)->element)
            } case TypeKind::MapType {
                var *m = cast<MapType>(c)
                out->push(m->key)
                out->push(m->value)
            } case TypeKind::CXXLValueRefType {
                out->push(cast<CXXLValueRefType>(c)->referee)
            } case TypeKind::CXXRValueRefType {
                out->push(cast<CXXRValueRefType>(c)->referee)
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(c)
                for var i: usize = 0; i < f->params.size(); ++i {
                    out->push(f->params[i])
                }

                for var i: usize = 0; i < f->panic_set.size(); ++i {
                    out->push(f->panic_set[i])
                }

                out->push(f->return_type)
                out->push(f->panic_result)
            } case TypeKind::AssocType {
                var *a = cast<AssocType>(c)
                out->push(a->base)
                out->push(a->iface)
                for var i: usize = 0; i < a->args.size(); ++i {
                    out->push(a->args[i])
                }

                for var i: usize = 0; i < a->bounds.size(); ++i {
                    out->push(a->bounds[i])
                }
            } case TypeKind::TypeExpr {
                var *t = cast<TypeExpr>(c)
                out->push(t->vty)
                for var i: usize = 0; i < t->vops.size(); ++i {
                    out->push(t->vops[i])
                }
            } default {
                return
            }
        }
    }

    /// takes out of the table every canonical that names something
    /// of a dead tree, and every canonical built from one; their
    /// addresses go into `gone`. Returns how many.
    ///
    /// A record type is keyed by its declaration's ADDRESS (so are
    /// a generic parameter, an associated type and a value
    /// argument). While the tree is allocated the entry is merely
    /// unreachable; once it is freed a new declaration lands on
    /// the address and would be handed the old canonical. The
    /// nodes stay in the arena (nothing kept names them: a file
    /// that could is re-read with the tree), with what pointed
    /// into the tree cleared.
    ///
    /// ### Parameters
    /// - `mark_only`: only say which (`gone`); the table is not touched.
    ///   A retraction's: the trees are still read (a queued
    ///   file's, until its turn), the rows that name them
    ///   must go now.
    pub fn sweep(self,
                 dead:      *kairo::AddrRanges,
                 shells:    *llvm::DenseSet<u64>,
                 gone:      *llvm::DenseSet<u64>,
                 mark_only: bool) -> usize {
        var lock = kairo::std::LockGuard(self._mu)
        var all  = llvm::SmallVector<*Type, 8>()
        for var it = self._table.begin(); it != self._table.end(); ++it {
            for var k: usize = 0; k < it->second.size(); ++k {
                all.push_back(it->second[k])
            }
        }

        // a body that changed gives another value: its users are read again
        for var i: usize = 0; i < all.size(); ++i {
            if isa<TypeExpr>(all[i]) {
                cast<TypeExpr>(all[i])->settled = &null
            }
        }

        for var i: usize = 0; i < all.size(); ++i {
            if self._names_dead(all[i], dead, shells) {
                gone->insert(all[i] as usize as u64)
            }
        }

        if gone->empty() {
            return 0
        }

        var grew = true
        while grew {
            grew = false
            for var i: usize = 0; i < all.size(); ++i {
                if gone->contains(all[i] as usize as u64) {
                    continue
                }

                var parts: [*Type?]
                self._parts(all[i], &parts)
                for var k: usize = 0; k < parts.size(); ++k {
                    if parts[k] != &null && gone->contains(type_word(parts[k]) as u64) {
                        gone->insert(all[i] as usize as u64)
                        grew = true
                        break
                    }
                }
            }
        }

        if mark_only {
            return gone->size() as usize
        }

        for var it = self._table.begin(); it != self._table.end(); ++it {
            var list: *[*Type] = &it->second
            list->retain(
                fn (x: *const *Type) |gone| -> bool {
                    return !gone->contains(*x as usize as u64)
                },
            )
        }

        self._pending_nullables.retain(
            fn (x: *const *NullableType) |gone| -> bool {
                return !gone->contains(*x as usize as u64)
            },
        )

        for var i: usize = 0; i < all.size(); ++i {
            var *c = all[i]
            if !gone->contains(c as usize as u64) {
                continue
            }

            match c->kind {
                case TypeKind::RecordType {
                    cast<RecordType>(c)->decl = &null
                } case TypeKind::GenericParamType {
                    cast<GenericParamType>(c)->owner      = &null
                    cast<GenericParamType>(c)->param_name = &null
                } case TypeKind::AssocType {
                    cast<AssocType>(c)->assoc = &null
                } case TypeKind::TypeExpr {
                    cast<TypeExpr>(c)->vdecl = &null
                    cast<TypeExpr>(c)->expr  = &null
                } case TypeKind::FixedArrayType {
                    cast<FixedArrayType>(c)->size_expr = &null
                } case TypeKind::NullableType {
                    // One fewer `T?` waits for its record.
                    if cast<NullableType>(c)->lowered == &null && self._unlowered_nullables > 0 {
                        self._unlowered_nullables -= 1
                    }
                } default {
                    continue
                }
            }
        }

        return gone->size() as usize
    }

    /// The arena's blocks, into `out` under `label`.
    pub fn ranges_into(self, out: *kairo::AddrRanges, label: u32) {
        var lock = kairo::std::LockGuard(self._arena_mu)
        self._arena.ranges_into(out, label)
    }

    /// ## stats (dumps only)

    fn interned_count(self) -> usize {
        var n = self._builtins.size()
        for var it = self._table.begin(); it != self._table.end(); ++it {
            n += it->second.size()
        }

        return n
    }
}
