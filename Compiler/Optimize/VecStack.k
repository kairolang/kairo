/// --- The Kairo Project ------------------------- Optimize/VecStack.k --- ///
///
///   Gives a local `[T]` that never leaves its function a first block in
///   the function's frame instead of the global heap. The vector moves to
///   the heap by itself when it outgrows that block. Results, capacities,
///   destruction order and panics are those of the program without the
///   pass; what changes is what the global allocator is asked and where
///   the elements sit.
///
///   Runs once the inliner has finished (vectorizer start, before
///   strip-mine), so a function's frame holds exactly the blocks placed in
///   it. By then every vector operation on a local in SSA form is one of
///   three calls (Lib/builtin/containers/vector.k):
///
///       A   vec_alloc(cap, es, ea, zeroed)        a block for cap elements
///       G   grow_bytes(buf, need, es, ea, len)    a bigger block
///       R   a free of the block, at buf - H       (free, System::free,
///                                                  free_scoped)
///
///   es and ea are the element's size and alignment, W the size of a
///   usize, H = max(ea, W) the header in front of element 0, whose last
///   word is the capacity. An empty vector points one past the shared
///   empty header VEC_EMPTY, whose capacity word reads 0.
///
///   The web of a vector is its A and G results and the phis and selects
///   that merge only those (and the empty header). It is placed only when
///   every use of a pointer into it is one the table allows: a load or a
///   store through it, a compare, a memory intrinsic, the next G, a free,
///   or an argument of a call that neither captures it nor frees anything.
///   Anything else (a store of the pointer, a return, an invoke, a
///   ptrtoint, a by-value argument) may let it outlive the frame or be
///   freed behind the pass's back, and leaves the web alone. One ptrtoint is
///   allowed: the buf of a G. It is a `*u8?`, a one-word class that the
///   Windows x64 calling convention passes as an integer.
///
///   A placed web gets a block of Nf elements in the frame, F its element
///   0, and a flag `used`, both in the entry block. Each site tests
///   whether the vector's block is F, by address:
///
///       A  if cap - 1 <u Nf && !used && scope_top == null:
///              F's capacity = cap; used = true; r = F
///          else the call
///       G  if buf == F: grow in F when the doubled capacity fits, else
///              copy F to vec_alloc_like(F, ...) and free the slot
///          elif buf is empty and need fits and !used and no scope is open:
///              take F
///          else the call
///       R  if buf == F: used = false
///          else the call
///
///   Capacities follow the library's sequence: exactly `cap` or `need`
///   first, then max(2 * old, need). The frame is taken only with no
///   allocator scope open, so F stands for a block of the global heap, and
///   a spill's block comes from the global heap as the grown block would
///   have. `used` keeps one slot for one live vector: a second vector of
///   the web while the first lives (a loop that keeps the previous
///   iteration's) takes the heap.
///
///   Limits: Nf = max(4, 64 / es), raised to the largest constant capacity
///   request whose block fits 256 bytes; no web whose minimum block is
///   over 256 bytes; at most 256 frame bytes a function, counted in the
///   function attribute "kairo-vec-frame-bytes". One budget for every
///   function: a function pass sees only direct recursion, so every
///   function is budgeted as a recursive one. A rewritten site keeps its
///   call on the heap arm marked !kairo.vec.placed, and a web holding a
///   marked site, or merging a frame address, is not placed again. Not
///   under -Os / -Oz, nor in a coroutine before its split, a sanitized
///   function, or one with funclet exception handling; only Itanium names
///   are recognised.
///
///   A free is guarded only where it is a call. A module that defines a
///   free entry point, vec_alloc, grow_bytes or vec_alloc_like may have
///   inlined that body (a counting free that ignores its pointer) into a
///   destructor, so nothing in such a module is placed.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/APInt.h"
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/Analysis/ValueTracking.h"
ffi "c++" import "llvm/IR/Attributes.h"
ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Constants.h"
ffi "c++" import "llvm/IR/DataLayout.h"
ffi "c++" import "llvm/IR/DerivedTypes.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/GlobalVariable.h"
ffi "c++" import "llvm/IR/IRBuilder.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/IntrinsicInst.h"
ffi "c++" import "llvm/IR/Intrinsics.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Metadata.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/IR/Operator.h"
ffi "c++" import "llvm/IR/Use.h"
ffi "c++" import "llvm/Support/ModRef.h"
ffi "c++" import "Native/Types.hh"

import Optimize::AllocModel::{
    alloc_kind,
    has_shape,
    heap_free_names,
}
import Optimize::AllocSplit::scope_top_global
import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
    RewriteCheck,
}
import Support::Ascii::{
    parse_decimal,
    string_from_ref,
}

/// Frame bytes one function may hold, and so the largest block.
eval VS_BUDGET: u64 = 256

/// A web with more sites, or whose walk visits more values, is left alone.
eval VS_MAX_SITES:  usize = 32
eval VS_MAX_VALUES: u32   = 512

/// Class bits of a pointer the walk reaches (see the header).
eval VS_B:  u32 = 1 ///< in the web
eval VS_E:  u32 = 2 ///< into the elements
eval VS_HC: u32 = 4 ///< the capacity word
eval VS_HB: u32 = 8 ///< the block

/// An A or G site.
struct VecSite {
    var call:   unsafe *llvm::CallInst = &null
    var grow:   bool                   = false
    var es:     u64                    = 0
    var ea:     u64                    = 0
    var zeroed: bool                   = false
    /// The constant `cap` (A) or `need` (G), 0 when it is not one.
    var request: u64 = 0
}

/// An R site and the block pointer it frees.
struct VecFree {
    var call: unsafe *llvm::CallInst          = &null
    var hb:   unsafe *llvm::GetElementPtrInst = &null
}

/// What a placed web's rewrites share.
struct VecFrame {
    var elems: unsafe *llvm::Value = &null ///< F, element 0 of the frame block
    var used:  unsafe *llvm::Value = &null
    var word:  unsafe *llvm::Type  = &null
    var nf:    u64                 = 0
    var es:    u64                 = 0
    var ea:    u64                 = 0
    var w:     u64                 = 0
}

/// A site's call, alone in its block (the heap arm), between the block
/// that held what came before it, left without a terminator, and the one
/// that holds what came after it.
struct VecArms {
    var pre:  unsafe *llvm::BasicBlock = &null
    var heap: unsafe *llvm::BasicBlock = &null
    var join: unsafe *llvm::BasicBlock = &null
}

/// The pass. One instance per function run (Optimize/PassRegistry.k).
pub class VecStack impl KairoPass {
    priv var _sites: [VecSite]
    /// Call to 1 + its index in _sites.
    priv var _site_of: llvm::DenseMap<u64, u32>
    /// The web candidates: A and G results, then pointer phis and selects
    /// that merge them. Value to 1 + its index.
    priv var _vals:   [unsafe *llvm::Value]
    priv var _idx:    llvm::DenseMap<u64, u32>
    priv var _inb:    [bool]
    priv var _parent: [u32]
    /// One web's walk: its frees and the calls taking a B or E argument.
    priv var _frees: [VecFree]
    priv var _calls: [unsafe *llvm::CallInst]
    priv var _g:     unsafe *llvm::GlobalVariable = &null
    priv var _empty: unsafe *llvm::Value          = &null
    priv var _w:     u64
    priv var _mark:  u32
    /// The usize letter of the site names (`m` for unsigned long).
    priv var _letter: u8
    priv var _check:  RewriteCheck

    pub fn VecStack(self) {
        self._w      = 0
        self._mark   = 0
        self._letter = 0
    }

    pub static fn pass_name() -> string {
        return "vec-stack"
    }

    /// Once the inliner has finished, so the frame budget is the frame as
    /// compiled: at a peephole point a placed function is inlined later
    /// and its blocks land in a caller that never counted them. SROA and
    /// instruction combining still follow, so `used` gets promoted; no
    /// tail-call marking does, which is why the rewrite drops `tail` itself.
    pub static fn pass_point() -> PassPoint {
        return PassPoint::VectorizerStart
    }

    /// AllocSplit's rule: above -O0, and not when optimising for size, as
    /// each site grows by its tests.
    pub static fn enabled(opt_level: i32, size_level: i32) -> bool {
        return opt_level > 0 && size_level == 0
    }

    /// Places every web of `f` that qualifies; true when one was placed.
    pub fn run(self,
               m:   unsafe *llvm::Module,
               f:   unsafe *llvm::Function,
               ctx: unsafe *void) -> bool {
        if f == &null || f->isDeclaration() || !self._eligible(f) {
            return false
        }

        self._g = scope_top_global(m)
        if self._g == &null {
            return false
        }

        var *dl = &m->getDataLayout()
        self._w = (*dl).getPointerSize(0)
        self._mark = f->getContext().getMDKindID(
            kairo::sref(r"kairo.vec.placed"),
        )

        var unsafe *ev = m->getNamedGlobal(
            kairo::sref(r"_ZN7builtin10containers6vector9VEC_EMPTYE"),
        )

        self._empty = ev

        if !self._scan(f) || self._sites.is_empty() {
            return false
        }

        self._letter = self._usize_letter(self._sites[0])
        if self._defines_release(m) {
            return false
        }

        self._webs(m)

        // Webs in the order of their first site.
        var roots: [u32]
        var taken: llvm::DenseMap<u64, u32>
        for var k: usize = 0; k < self._sites.size(); ++k {
            var r = self._find(k as u32)
            if taken.lookup(r) == 0 {
                taken[r as u64] = 1
                roots.push(r)
            }
        }

        var used_bytes = parse_decimal(self._frame_bytes(f))
        var changed    = false
        for *r in roots {
            if self._place(m, f, *r, VS_BUDGET, &used_bytes) {
                changed = true
            }
        }

        self._check.after(VecStack::pass_name(), f)

        return changed
    }

    /// Whether `f` may be rewritten at all: not when optimising it for size
    /// or not at all, naked, a coroutine before its split, or sanitized.
    priv fn _eligible(self, f: unsafe *llvm::Function) -> bool {
        if f->hasOptNone()
            || f->hasOptSize()
            || f->hasFnAttribute(llvm::Attribute::Naked)
            || f->isPresplitCoroutine()
            || f->hasFnAttribute(llvm::Attribute::SanitizeAddress)
            || f->hasFnAttribute(llvm::Attribute::SanitizeHWAddress)
            || f->hasFnAttribute(llvm::Attribute::SanitizeMemory)
            || f->hasFnAttribute(llvm::Attribute::SanitizeThread) {
            return false
        }

        return true
    }

    /// The usize letter of `s`'s callee name: its last parameter's for a
    /// G, the one before `zeroed` (a bool) for an A. A `.` suffix a pass
    /// appended (`.llvm.N`, `.1`) is not part of the Itanium name.
    priv fn _usize_letter(self, const s: VecSite) -> u8 {
        var name = string_from_ref(s.call->getCalledFunction()->getName())
        var end  = name.size()
        for var k: usize = 0; k < name.size(); ++k {
            if name.data()[k] == ('.' as u8) {
                end = k
                break
            }
        }

        if s.grow {
            return name.data()[end - 1]
        }

        return name.data()[end - 2]
    }

    /// Whether `m` has a body named `name`, whatever its linkage.
    priv fn _defines(self, m: unsafe *llvm::Module, const name: string) -> bool {
        var unsafe *fn_ = m->getFunction(kairo::sref(name))
        return fn_ != &null && !fn_->isDeclaration()
    }

    /// Whether `m` defines a release or vector-heap entry point (see the
    /// header), or a site of `f` calls a body: a copy under another name.
    priv fn _defines_release(self, m: unsafe *llvm::Module) -> bool {
        var frees = heap_free_names()
        for *n in frees {
            if self._defines(m, *n) {
                return true
            }
        }

        var alloc = "_ZN7builtin10containers6vector9vec_allocE"
        var grow  = "_ZN7builtin10containers6vector10grow_bytesENS_4NullIPhEE"
        for var k = 0; k < 4; ++k {
            if k < 3 {
                alloc.push(self._letter)
            }

            grow.push(self._letter)
        }

        alloc.push('b' as u8)
        if self._defines(m, "kairo_rt_heap_static_free")
            || self._defines(m, "kairo_static_heap_free")
            || self._defines(m, alloc)
            || self._defines(m, grow)
            || self._defines(m, self._alloc_like_name()) {
            return true
        }

        for *s in self._sites {
            if !(*s).call->getCalledFunction()->isDeclaration() {
                return true
            }
        }

        return false
    }

    /// The frame bytes earlier runs placed in `f`, as written.
    priv fn _frame_bytes(self, f: unsafe *llvm::Function) -> string {
        var a = f->getFnAttribute(kairo::sref(r"kairo-vec-frame-bytes"))
        if !a.isValid() {
            return ""
        }

        return string_from_ref(a.getValueAsString())
    }

    /// The constant `v`, or false.
    priv fn _const(self, v: unsafe *llvm::Value, out: *u64) -> bool {
        var unsafe *c = llvm::dyn_cast<llvm::ConstantInt>(v)
        if c == &null || c->getBitWidth() > 64 {
            return false
        }

        *out = c->getZExtValue()
        return true
    }

    /// Whether integer `v` is a usize.
    priv fn _is_word(self, v: unsafe *llvm::Value) -> bool {
        return v->getType()->isIntegerTy((self._w * 8) as u32)
    }

    /// The A and G sites of `f`, in order; each is a web candidate. A call
    /// of another shape is not a site, nor an invoke. False when `f` has
    /// funclet exception handling.
    priv fn _scan(self, f: unsafe *llvm::Function) -> bool {
        for var bi = f->begin(); bi != f->end(); ++bi {
            var unsafe *bb                           = unsafe &*bi
            var        i:  unsafe *llvm::Instruction = unsafe &bb->front()
            while i != &null {
                if llvm::isa<llvm::CatchSwitchInst>(i) || llvm::isa<llvm::CleanupPadInst>(i) {
                    return false
                }

                var unsafe *ci = llvm::dyn_cast<llvm::CallInst>(i)
                i = i->getNextNode()
                if ci == &null {
                    continue
                }

                var unsafe *callee = ci->getCalledFunction()
                if callee == &null {
                    continue
                }

                var name     = callee->getName()
                var s        = VecSite { call: ci }
                var z:   u64 = 0
                if name.starts_with(
                    kairo::sref(r"_ZN7builtin10containers6vector9vec_allocE"),
                )
                    && has_shape(callee, "p:iiii") {
                    if !self._is_word(ci->getArgOperand(0))
                        || !self._const(ci->getArgOperand(1), &s.es)
                        || !self._const(ci->getArgOperand(2), &s.ea)
                        || !self._const(ci->getArgOperand(3), &z) {
                        continue
                    }

                    s.zeroed = z != 0
                    self._const(ci->getArgOperand(0), &s.request)
                } else if name.starts_with(
                    kairo::sref(r"_ZN7builtin10containers6vector10grow_bytesE"),
                )
                    && (has_shape(callee, "p:piiii") || has_shape(callee, "p:iiiii")) {
                    if self._buf(ci) == &null
                        || !self._is_word(ci->getArgOperand(1))
                        || !self._const(ci->getArgOperand(2), &s.es)
                        || !self._const(ci->getArgOperand(3), &s.ea) {
                        continue
                    }

                    s.grow = true
                    self._const(ci->getArgOperand(1), &s.request)
                } else {
                    continue
                }

                self._sites.push(s)
                self._site_of[(ci as usize) as u64] = self._sites.size() as u32
                var civ: unsafe *llvm::Value = ci
                self._add(civ)
            }
        }

        return true
    }

    /// The pointer G site `g` grows: its first argument, or what that
    /// argument is the integer of (see the header). Null when it is an
    /// integer from anywhere else.
    priv fn _buf(self, g: unsafe *llvm::CallInst) -> unsafe *llvm::Value {
        var unsafe *arg = g->getArgOperand(0)
        if arg->getType()->isPointerTy() {
            return arg
        }

        var unsafe *p2i = llvm::dyn_cast<llvm::PtrToIntOperator>(arg)
        if p2i == &null || !self._is_word(arg) {
            return &null
        }

        return p2i->getPointerOperand()
    }

    priv fn _add(self, v: unsafe *llvm::Value) {
        self._vals.push(v)
        self._idx[(v as usize) as u64] = self._vals.size() as u32
    }

    /// Whether `v` is the shared empty header's element 0, VEC_EMPTY + 64.
    priv fn _is_empty(self, v: unsafe *llvm::Value, dl: *const llvm::DataLayout) -> bool {
        if self._empty == &null || !llvm::isa<llvm::Constant>(v) {
            return false
        }

        var        off   = llvm::APInt((*dl).getIndexSizeInBits(0), 0 as u64)
        var unsafe *base = v->stripAndAccumulateConstantOffsets(*dl, &off, true)
        return base == self._empty && off.getSExtValue() == 64
    }

    /// The pointer operands of phi or select `v`, or none.
    priv fn _merged(self, v: unsafe *llvm::Value, out: *[unsafe *llvm::Value]) {
        var unsafe *phi = llvm::dyn_cast<llvm::PHINode>(v)
        if phi != &null {
            for var k: u32 = 0; k < phi->getNumIncomingValues(); ++k {
                out->push(phi->getIncomingValue(k))
            }

            return
        }

        var unsafe *sel = llvm::dyn_cast<llvm::SelectInst>(v)
        if sel != &null {
            out->push(sel->getTrueValue())
            out->push(sel->getFalseValue())
        }
    }

    /// Class B (every A and G result and the phis and selects that
    /// merge only B values and the empty header) and its webs.
    priv fn _webs(self, m: unsafe *llvm::Module) {
        var *dl = &m->getDataLayout()

        // Every pointer phi and select reachable from a site.
        for var k: usize = 0; k < self._vals.size(); ++k {
            for u in self._vals[k]->users() {
                if (llvm::isa<llvm::PHINode>(u) || llvm::isa<llvm::SelectInst>(u))
                    && u->getType()->isPointerTy()
                    && self._idx.lookup((u as usize) as u64) == 0 {
                    var uv: unsafe *llvm::Value = u
                    self._add(uv)
                }
            }
        }

        for var k: usize = 0; k < self._vals.size(); ++k {
            self._inb.push(true)
            self._parent.push(k as u32)
        }

        // The greatest such set: demote a merge with another operand until
        // none is left.
        var changed = true
        while changed {
            changed = false
            for var k: usize = self._sites.size(); k < self._vals.size(); ++k {
                if !self._inb[k] {
                    continue
                }

                var ops: [unsafe *llvm::Value]
                self._merged(self._vals[k], &ops)
                for *o in ops {
                    if self._is_empty(*o, dl) {
                        continue
                    }

                    var j = self._idx.lookup(((*o) as usize) as u64)
                    if j == 0 || !self._inb[(j - 1) as usize] {
                        self._inb[k] = false
                        changed      = true
                        break
                    }
                }
            }
        }

        // Webs: B under operand edges. A G joins its buf's web.
        for var k: usize = 0; k < self._vals.size(); ++k {
            if !self._inb[k] {
                continue
            }

            var ops: [unsafe *llvm::Value]
            if k < self._sites.size() {
                if self._sites[k].grow {
                    ops.push(self._buf(self._sites[k].call))
                }
            } else {
                self._merged(self._vals[k], &ops)
            }

            for *o in ops {
                var j = self._idx.lookup(((*o) as usize) as u64)
                if j != 0 && self._inb[(j - 1) as usize] {
                    self._union(k as u32, j - 1)
                }
            }
        }
    }

    priv fn _find(self, k: u32) -> u32 {
        var r = k
        while self._parent[r as usize] != r {
            r = self._parent[r as usize]
        }

        var at = k
        while self._parent[at as usize] != r {
            var next = self._parent[at as usize]
            self._parent[at as usize] = r
            at                        = next
        }

        return r
    }

    priv fn _union(self, a: u32, b: u32) {
        var ra = self._find(a)
        var rb = self._find(b)
        if ra != rb {
            self._parent[rb as usize] = ra
        }
    }

    /// Places the web rooted at `root` when it qualifies and fits what is
    /// left of `budget`; true when it did.
    priv fn _place(self,
                   m:      unsafe *llvm::Module,
                   f:      unsafe *llvm::Function,
                   root:   u32,
                   budget: u64,
                   spent:  *u64) -> bool {
        var *dl = &m->getDataLayout()

        // The web's sites agree, none is marked, each G grows a
        // vector of the web or the empty one.
        var sites: [usize]
        for var k: usize = 0; k < self._sites.size(); ++k {
            if self._find(k as u32) == root {
                sites.push(k)
            }
        }

        var es = self._sites[sites[0]].es
        var ea = self._sites[sites[0]].ea
        for *k in sites {
            var *s = &self._sites[*k]
            if (*s).es != es || (*s).ea != ea || (*s).call->hasMetadata(self._mark) {
                return false
            }

            if (*s).grow {
                var unsafe *buf = self._buf((*s).call)
                var        j    = self._idx.lookup((buf as usize) as u64)
                if !self._is_empty(buf, dl) && (j == 0 || !self._inb[(j - 1) as usize]) {
                    return false
                }
            }
        }

        if es == 0 || es > VS_BUDGET || ea > 64 || sites.size() > VS_MAX_SITES {
            return false
        }

        var w = self._w
        var h = if ea > w => ea else => w
        if !self._walk(root, h, dl) || sites.size() + self._frees.size() > VS_MAX_SITES {
            return false
        }

        // The block: Nf elements behind the header, rounded up to a word.
        var n0 = 64 / es
        if n0 < 4 {
            n0 = 4
        }

        if h + n0 * es > budget {
            return false
        }

        var nf = n0
        for *k in sites {
            var c = self._sites[*k].request
            if c > nf && c <= (budget - h) / es {
                nf = c
            }
        }

        var bytes = (h + nf * es + w - 1) / w * w
        if *spent >= budget || bytes > budget - *spent {
            return false
        }

        // A spill needs vec_alloc_like of the expected type.
        var unsafe *word = llvm::Type::getIntNTy(
            &f->getContext(),
            (w * 8) as u32,
        )

        for *k in sites {
            if self._sites[*k].grow {
                var unsafe *have = m->getFunction(
                    kairo::sref(self._alloc_like_name()),
                )

                if have != &null
                    && have->getFunctionType() != self._alloc_like_type(
                        self._sites[*k].call,
                        word,
                    ) {
                    return false
                }
            }
        }

        self._check.before(f)

        // A pointer of the web may now be a frame address: no call taking
        // one stays a tail call.
        for *c in self._calls {
            (*c)->setTailCall(false)
        }

        var fr = self._frame(f, word, bytes, h, nf, es, ea)
        for *k in sites {
            if self._sites[*k].grow {
                self._rewrite_grow(m, self._sites[*k], fr)
            } else {
                self._rewrite_alloc(self._sites[*k], fr)
            }
        }

        for *r in self._frees {
            self._rewrite_free(*r, fr)
        }

        *spent = *spent + bytes
        var text = f"{*spent}"
        f->addFnAttr(kairo::sref(r"kairo-vec-frame-bytes"), kairo::sref(text))

        return true
    }

    /// Walks every use of every pointer derived from the web
    /// rooted at `root`; false at the first use the table does not allow.
    /// Fills _frees with its R sites and _calls with the calls taking one of
    /// its B or E pointers.
    priv fn _walk(self, root: u32, h: u64, dl: *const llvm::DataLayout) -> bool {
        self._frees.clear()
        self._calls.clear()

        var seen: llvm::DenseMap<u64, u32>
        var work: [unsafe *llvm::Value]
        var cls:  [u32]
        for var k: usize = 0; k < self._vals.size(); ++k {
            if self._inb[k] && self._find(k as u32) == root {
                seen[(self._vals[k] as usize) as u64] = VS_B
                work.push(self._vals[k])
                cls.push(VS_B)
            }
        }

        var w = self._w as i64
        for var head: usize = 0; head < work.size(); ++head {
            if seen.size() > VS_MAX_VALUES {
                return false
            }

            var unsafe *v = work[head]
            var        c  = cls[head]

            // A merge whose other operand is a frame address: an earlier
            // run placed this web, or another frame block flows in.
            var ops: [unsafe *llvm::Value]
            self._merged(v, &ops)
            for *o in ops {
                if llvm::isa<llvm::AllocaInst>(llvm::getUnderlyingObject(*o, 6)) {
                    return false
                }
            }

            for *u in v->uses() {
                var unsafe *ui = llvm::dyn_cast<llvm::Instruction>(u->getUser())
                if ui == &null {
                    return false
                }

                var        at    = u->getOperandNo()
                var        elems = (c & (VS_B | VS_E)) != 0
                var unsafe *gep  = llvm::dyn_cast<llvm::GetElementPtrInst>(ui)
                if gep != &null {
                    if !elems || at != 0 || !gep->getType()->isPointerTy() {
                        return false
                    }

                    var nc: u32 = VS_E
                    var off = llvm::APInt((*dl).getIndexSizeInBits(0), 0 as u64)
                    if gep->accumulateConstantOffset(*dl, &off) {
                        var o = off.getSExtValue()
                        // A step back from a run-time index is an element
                        // (`v[n - 1]`) or a read before element 0, which a
                        // heap block has the same header in front of. It
                        // stays an E value, so no release takes it.
                        if o < 0 && !(c == VS_E && self._run_time_step(v, dl)) {
                            if c != VS_B {
                                return false
                            }

                            nc = 0
                            if o == 0 - w {
                                nc = VS_HC
                            }

                            if o == 0 - (h as i64) {
                                nc |= VS_HB
                            }

                            if nc == 0 {
                                return false
                            }
                        }
                    }

                    var gv: unsafe *llvm::Value = gep
                    self._visit(gv, nc, &seen, &work, &cls)
                    continue
                }

                var unsafe *ld = llvm::dyn_cast<llvm::LoadInst>(ui)
                if ld != &null {
                    if elems
                        || ((c & VS_HC) != 0 && ld->getType()->isIntegerTy((self._w * 8) as u32)) {
                        continue
                    }

                    return false
                }

                var unsafe *st = llvm::dyn_cast<llvm::StoreInst>(ui)
                if st != &null {
                    if elems && at == 1 {
                        continue
                    }

                    return false
                }

                if llvm::isa<llvm::ICmpInst>(ui) {
                    continue
                }

                if llvm::isa<llvm::PHINode>(ui) || llvm::isa<llvm::SelectInst>(ui) {
                    if !elems {
                        return false
                    }

                    var j = self._idx.lookup((ui as usize) as u64)
                    if j != 0 && self._inb[(j - 1) as usize] {
                        continue
                    }

                    var uv: unsafe *llvm::Value = ui
                    self._visit(uv, VS_E, &seen, &work, &cls)
                    continue
                }

                if llvm::isa<llvm::PtrToIntInst>(ui) {
                    if c != VS_B || !self._only_grown(ui) {
                        return false
                    }

                    continue
                }

                var unsafe *ii = llvm::dyn_cast<llvm::IntrinsicInst>(ui)
                if ii != &null {
                    var id = ii->getIntrinsicID()
                    if id == (llvm::Intrinsic::lifetime_start as u32)
                        || id == (llvm::Intrinsic::lifetime_end as u32)
                        || id == (llvm::Intrinsic::assume as u32) {
                        continue
                    }
                }

                var unsafe *ci = llvm::dyn_cast<llvm::CallInst>(ui)
                if ci == &null {
                    return false
                }

                if !self._call_use(ci, unsafe (u as unsafe *llvm::Use), c) {
                    return false
                }
            }
        }

        return true
    }

    /// Whether every use of the integer `p2i` is the buf of a G site; records
    /// those sites in _calls.
    priv fn _only_grown(self, p2i: unsafe *llvm::Instruction) -> bool {
        for *u in p2i->uses() {
            var unsafe *g = llvm::dyn_cast<llvm::CallInst>(u->getUser())
            if g == &null || u->getOperandNo() != 0 {
                return false
            }

            var s = self._site_of.lookup((g as usize) as u64)
            if s == 0 || !self._sites[(s - 1) as usize].grow {
                return false
            }

            self._calls.push(g)
        }

        return true
    }

    /// Whether `v` is a GEP with a run-time index.
    priv fn _run_time_step(self, v: unsafe *llvm::Value, dl: *const llvm::DataLayout) -> bool {
        var unsafe *gep = llvm::dyn_cast<llvm::GetElementPtrInst>(v)
        if gep == &null {
            return false
        }

        var off = llvm::APInt((*dl).getIndexSizeInBits(0), 0 as u64)
        return !gep->accumulateConstantOffset(*dl, &off)
    }

    /// Queues `v` with class bits `c` unless it has them already; false
    /// when it had.
    priv fn _visit(self,
                   v:    unsafe *llvm::Value,
                   c:    u32,
                   seen: *llvm::DenseMap<u64, u32>,
                   work: *[unsafe *llvm::Value],
                   cls:  *[u32]) -> bool {
        var key = (v as usize) as u64
        var had = seen->lookup(key)
        if (had | c) == had {
            return false
        }

        (*seen)[key] = had | c
        work->push(v)
        cls->push(c)
        return true
    }

    /// Whether `ci` may take a pointer of class `c` at use `u` (see the
    /// header: neither captured nor freed); records an R site in _frees and a B or E argument
    /// in _calls.
    priv fn _call_use(self, ci: unsafe *llvm::CallInst, u: unsafe *llvm::Use, c: u32) -> bool {
        var at = u->getOperandNo()
        if (c & VS_HB) != 0 && ci->isArgOperand(u) && self._is_free_at(ci, at) {
            if ci->hasMetadata(self._mark) {
                return false
            }

            var unsafe *hb = llvm::cast<llvm::GetElementPtrInst>(u->get())
            self._frees.push(VecFree { call: ci, hb: hb })
            return true
        }

        if (c & (VS_B | VS_E)) == 0 {
            return false
        }

        // The next G of the web.
        var s = self._site_of.lookup((ci as usize) as u64)
        if s != 0 && self._sites[(s - 1) as usize].grow && at == 0 {
            if c != VS_B {
                return false
            }

            self._calls.push(ci)
            return true
        }

        var unsafe *mi = llvm::dyn_cast<llvm::MemIntrinsic>(ci)
        if mi != &null {
            if at == 0 || (at == 1 && llvm::isa<llvm::MemTransferInst>(ci)) {
                self._calls.push(ci)
                return true
            }

            return false
        }

        if !ci->isArgOperand(u)
            || ci->isMustTailCall()
            || !ci->doesNotCapture(at)
            || !ci->hasFnAttr(llvm::Attribute::NoFree) {
            return false
        }

        self._calls.push(ci)
        return true
    }

    /// Whether `ci` frees its argument `at`: a call with allockind("free")
    /// taking it as its allocptr, or System::free or free_scoped taking it
    /// first.
    priv fn _is_free_at(self, ci: unsafe *llvm::CallInst, at: u32) -> bool {
        if !ci->getType()->isVoidTy() {
            return false
        }

        var unsafe *callee = ci->getCalledFunction()
        if callee != &null {
            var name = callee->getName()
            if (name.starts_with(
                kairo::sref(r"_ZN7builtin9alloc_raw6System4freeE"),
            )
                || name.starts_with(
                    kairo::sref(r"_ZN7builtin9alloc_raw11free_scopedE"),
                ))
                && has_shape(callee, "v:pii") {
                return at == 0
            }
        }

        var kind = ci->getFnAttr(llvm::Attribute::AllocKind)
        return kind.isValid()
            && (kind.getValueAsInt() & alloc_kind(llvm::AllocFnKind::Free)) != 0
            && ci->paramHasAttr(at, llvm::Attribute::AllocatedPointer)
    }

    /// vec_alloc_like's name, with the usize letter of the sites' names.
    priv fn _alloc_like_name(self) -> string {
        var name = "_ZN7builtin10containers6vector14vec_alloc_likeEPh"
        for var k = 0; k < 3; ++k {
            name.push(self._letter)
        }

        return name
    }

    /// vec_alloc_like(old, cap, es, ea)'s type.
    priv fn _alloc_like_type(self,
                             g:    unsafe *llvm::CallInst,
                             word: unsafe *llvm::Type) -> unsafe *llvm::FunctionType {
        var unsafe *ptr = g->getType()
        var params: llvm::SmallVector<unsafe *llvm::Type, 4>
        params.push_back(ptr)
        params.push_back(word)
        params.push_back(word)
        params.push_back(word)
        return llvm::FunctionType::get(
            ptr,
            llvm::ArrayRef<unsafe *llvm::Type>(params),
            false,
        )
    }

    /// vec_alloc_like for G site `g`, declared when the module lacks it.
    /// Its `old` is captures(address): the library compares the address
    /// with the open scopes' ranges and keeps no pointer. _place checked an
    /// existing one's type.
    priv fn _alloc_like(self,
                        m:    unsafe *llvm::Module,
                        g:    unsafe *llvm::CallInst,
                        word: unsafe *llvm::Type) -> unsafe *llvm::Function {
        var        name = self._alloc_like_name()
        var unsafe *fn_ = m->getFunction(kairo::sref(name))
        if fn_ != &null {
            return fn_
        }

        fn_ = llvm::Function::Create(
            self._alloc_like_type(g, word),
            llvm::GlobalValue::ExternalLinkage,
            llvm::Twine(kairo::sref(name)),
            m,
        )

        fn_->addParamAttr(
            0,
            llvm::Attribute::getWithCaptureInfo(
                &m->getContext(),
                llvm::CaptureInfo(llvm::CaptureComponents::Address),
            ),
        )

        return fn_
    }

    /// The frame block and `used` in `f`'s entry block, `used` false right
    /// after them. No lifetime markers.
    priv fn _frame(self,
                   f:     unsafe *llvm::Function,
                   word:  unsafe *llvm::Type,
                   bytes: u64,
                   h:     u64,
                   nf:    u64,
                   es:    u64,
                   ea:    u64) -> VecFrame {
        var *entry = &f->getEntryBlock()
        var b = llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>(
            unsafe &entry->front(),
        )

        var al = self._w
        if ea > al {
            al = ea
        }

        var unsafe *blk = b.CreateAlloca(
            llvm::ArrayType::get(word, bytes / self._w),
            &null,
        )

        blk->setAlignment(llvm::Align(al))
        var unsafe *used  = b.CreateAlloca(b.getInt1Ty(), &null)
        var unsafe *elems = b.CreateConstInBoundsGEP1_64(b.getInt8Ty(), blk, h)
        b.CreateStore(b.getFalse(), used)

        var fr = VecFrame { elems: elems, used: used, word: word }
        fr.nf = nf
        fr.es = es
        fr.ea = ea
        fr.w  = self._w
        return fr
    }

    /// Puts `call` alone in a block; see VecArms.
    priv fn _isolate(self, call: unsafe *llvm::CallInst) -> VecArms {
        var unsafe *pre = call->getParent()
        var unsafe *heap = pre->splitBasicBlock(
            call,
            llvm::Twine(kairo::sref(r"vs.heap")),
        )

        var unsafe *join = heap->splitBasicBlock(
            call->getNextNode(),
            llvm::Twine(kairo::sref(r"vs.join")),
        )

        pre->getTerminator()->eraseFromParent()
        return VecArms { pre: pre, heap: heap, join: join }
    }

    priv fn _block(self, arms: VecArms, name: string) -> unsafe *llvm::BasicBlock {
        var unsafe *f = arms.heap->getParent()
        return llvm::BasicBlock::Create(
            &f->getContext(),
            llvm::Twine(kairo::sref(name)),
            f,
            arms.heap,
        )
    }

    /// The capacity word in front of element 0 `p`.
    priv fn _capw(self,
                  b:        *llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>,
                  p:        unsafe *llvm::Value,
                  const fr: VecFrame) -> unsafe *llvm::Value {
        return b->CreateInBoundsPtrAdd(
            p,
            llvm::ConstantInt::getSigned(fr.word, 0 - (fr.w as i64)),
        )
    }

    /// `n - 1 <u Nf && !used`: a request of `n` the free slot can take.
    priv fn _fits(self,
                  b:        *llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>,
                  n:        unsafe *llvm::Value,
                  const fr: VecFrame) -> unsafe *llvm::Value {
        var unsafe *less = b->CreateSub(
            n,
            llvm::ConstantInt::get(fr.word, 1 as u64),
        )

        var unsafe *fits = b->CreateICmpULT(
            less,
            llvm::ConstantInt::get(fr.word, fr.nf),
        )

        var unsafe *u = b->CreateLoad(b->getInt1Ty(), fr.used)
        return b->CreateAnd(fits, b->CreateNot(u))
    }

    /// Fills `chk` with the last test: no allocator scope open takes
    /// `yes`, else `no`. One load of scope_top, compared with null.
    priv fn _scope_test(self,
                        b:   *llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>,
                        chk: unsafe *llvm::BasicBlock,
                        yes: unsafe *llvm::BasicBlock,
                        no:  unsafe *llvm::BasicBlock) {
        b->SetInsertPoint(chk)
        var addr: unsafe *llvm::Value = self._g
        if self._g->isThreadLocal() {
            addr = b->CreateThreadLocalAddress(addr)
        }

        var unsafe *top = b->CreateLoad(self._g->getValueType(), addr)
        b->CreateCondBr(b->CreateIsNull(top), yes, no)
    }

    /// The value `call` gave, now merged at the top of `join`; its uses
    /// take the merge. The caller adds the incoming values.
    priv fn _merge(self,
                   b:    *llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>,
                   call: unsafe *llvm::CallInst,
                   join: unsafe *llvm::BasicBlock,
                   n:    u32) -> unsafe *llvm::PHINode {
        b->SetInsertPoint(join, join->begin())
        var unsafe *phi = b->CreatePHI(call->getType(), n)
        call->replaceAllUsesWith(phi)
        return phi
    }

    /// The heap arm's call: marked, so no later run rewrites it again.
    priv fn _mark_heap(self, call: unsafe *llvm::CallInst) {
        var unsafe *done = llvm::MDNode::get(
            &call->getContext(),
            llvm::ArrayRef<unsafe *llvm::Metadata>(),
        )

        call->setMetadata(self._mark, done)
    }

    /// A: the frame (a request that fits, the slot free, no scope open) or
    /// the original call.
    priv fn _rewrite_alloc(self, const s: VecSite, const fr: VecFrame) {
        var unsafe *call  = s.call
        var        arms   = self._isolate(call)
        var unsafe *chk   = self._block(arms, "vs.scope")
        var unsafe *place = self._block(arms, "vs.place")
        var b = llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>(
            call,
        )

        // every added instruction gets the site's line: a call without one
        // in a function with debug info fails the verifier
        b.SetCurrentDebugLocation(call->getDebugLoc())

        var unsafe *cap = call->getArgOperand(0)
        b.SetInsertPoint(arms.pre)
        b.CreateCondBr(self._fits(&b, cap, fr), chk, arms.heap)
        self._scope_test(&b, chk, place, arms.heap)

        b.SetInsertPoint(place)
        b.CreateStore(cap, self._capw(&b, fr.elems, fr))
        if s.zeroed {
            b.CreateMemSet(
                fr.elems,
                b.getInt8(0),
                b.CreateMul(cap, llvm::ConstantInt::get(fr.word, fr.es)),
                llvm::MaybeAlign(fr.ea),
            )
        }

        b.CreateStore(b.getTrue(), fr.used)
        b.CreateBr(arms.join)

        var unsafe *phi = self._merge(&b, call, arms.join, 2)
        phi->addIncoming(fr.elems, place)
        phi->addIncoming(call, arms.heap)
        self._mark_heap(call)
    }

    /// G: grow in the frame, spill to a heap block, take the free slot, or
    /// the original call.
    priv fn _rewrite_grow(self, m: unsafe *llvm::Module, const s: VecSite, const fr: VecFrame) {
        var unsafe *call  = s.call
        var unsafe *buf   = self._buf(call)
        var unsafe *need  = call->getArgOperand(1)
        var        arms   = self._isolate(call)
        var unsafe *in_f  = self._block(arms, "vs.inframe")
        var unsafe *stay  = self._block(arms, "vs.stay")
        var unsafe *spill = self._block(arms, "vs.spill")
        var unsafe *other = self._block(arms, "vs.other")
        var unsafe *chk   = self._block(arms, "vs.scope")
        var unsafe *place = self._block(arms, "vs.place")
        var b = llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>(
            call,
        )

        // every added instruction gets the site's line: a call without one
        // in a function with debug info fails the verifier
        b.SetCurrentDebugLocation(call->getDebugLoc())

        b.SetInsertPoint(arms.pre)
        b.CreateCondBr(b.CreateICmpEQ(buf, fr.elems), in_f, other)

        // Neither arm reads the capacity through buf with a plain load: a
        // push compared that word with its len just before, so GVN (run again
        // after this pass by thin LTO's post-link pipeline) folds such a load
        // into len. Then 2 * old and old * es become two more induction
        // variables of the push loop, and old == 0 becomes len == 0, which
        // the loop peeler pays for with two more.

        // In the frame: vec_next_cap, and old <= Nf cannot overflow. The
        // capacity is read through F, which GVN does not equate with buf.
        b.SetInsertPoint(in_f)
        var unsafe *old   = b.CreateLoad(fr.word, self._capw(&b, fr.elems, fr))
        var unsafe *twice = b.CreateShl(old, 1 as u64)
        var unsafe *capn = b.CreateSelect(
            b.CreateICmpUGT(twice, need),
            twice,
            need,
        )

        b.CreateCondBr(
            b.CreateICmpULE(capn, llvm::ConstantInt::get(fr.word, fr.nf)),
            stay,
            spill,
        )

        b.SetInsertPoint(stay)
        b.CreateStore(capn, self._capw(&b, fr.elems, fr))
        b.CreateBr(arms.join)

        // Past the frame: a heap block from F's owner, the old capacity's
        // bytes copied as realloc would.
        b.SetInsertPoint(spill)
        var unsafe *like = self._alloc_like(m, call, fr.word)
        var args: llvm::SmallVector<unsafe *llvm::Value, 4>
        args.push_back(fr.elems)
        args.push_back(capn)
        args.push_back(llvm::ConstantInt::get(fr.word, fr.es))
        args.push_back(llvm::ConstantInt::get(fr.word, fr.ea))
        var unsafe *nb = b.CreateCall(
            like->getFunctionType(),
            like,
            llvm::ArrayRef<unsafe *llvm::Value>(args),
        )

        b.CreateMemCpy(
            nb,
            llvm::MaybeAlign(fr.ea),
            fr.elems,
            llvm::MaybeAlign(fr.ea),
            b.CreateMul(old, llvm::ConstantInt::get(fr.word, fr.es)),
        )

        b.CreateStore(b.getFalse(), fr.used)
        b.CreateBr(arms.join)

        // Not in the frame: an empty vector takes the free slot. buf is not
        // F here, so the volatile load costs F nothing; it runs only on growth.
        b.SetInsertPoint(other)
        var unsafe *cur = b.CreateLoad(fr.word, self._capw(&b, buf, fr))
        cur->setVolatile(true)
        var unsafe *empty = b.CreateICmpEQ(
            cur,
            llvm::ConstantInt::get(fr.word, 0 as u64),
        )

        b.CreateCondBr(
            b.CreateAnd(empty, self._fits(&b, need, fr)),
            chk,
            arms.heap,
        )

        self._scope_test(&b, chk, place, arms.heap)

        b.SetInsertPoint(place)
        b.CreateStore(need, self._capw(&b, fr.elems, fr))
        b.CreateStore(b.getTrue(), fr.used)
        b.CreateBr(arms.join)

        var unsafe *phi = self._merge(&b, call, arms.join, 4)
        phi->addIncoming(fr.elems, stay)
        phi->addIncoming(nb, spill)
        phi->addIncoming(fr.elems, place)
        phi->addIncoming(call, arms.heap)
        self._mark_heap(call)
    }

    /// R: free the slot when the block is the frame's, else the original
    /// call.
    priv fn _rewrite_free(self, const r: VecFree, const fr: VecFrame) {
        var unsafe *call = r.call
        var unsafe *buf  = r.hb->getPointerOperand()
        var        arms  = self._isolate(call)
        var unsafe *skip = self._block(arms, "vs.release")
        var b = llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>(
            call,
        )

        // every added instruction gets the site's line: a call without one
        // in a function with debug info fails the verifier
        b.SetCurrentDebugLocation(call->getDebugLoc())

        b.SetInsertPoint(arms.pre)
        b.CreateCondBr(b.CreateICmpEQ(buf, fr.elems), skip, arms.heap)

        b.SetInsertPoint(skip)
        b.CreateStore(b.getFalse(), fr.used)
        b.CreateBr(arms.join)
        self._mark_heap(call)
    }
}
