/* --- The Kairo Project ----------------- Compiler/Optimize/LineSplit.hh --- */
/*
 *   The module edits that split a `@set_file_target` file into its line
 *   object and its companions (Compiler/Spec/Codegen.md, line objects).
 *
 *   A line file is compiled three ways from one stream:
 *
 *     the line object, at the line's level: it defines the file's own
 *     functions and data, and keeps every other body only to inline it
 *     (available_externally) or as a local copy;
 *
 *     the companion, at the compile line's level: it defines the bodies the
 *     file uses but does not declare (other files' inline functions, generic
 *     instances, header bodies, the compiler's helpers), the file's
 *     load-time hooks and the foreign strong data, and none of the file's
 *     own strong functions or data;
 *
 *     a keyed companion per vector argument key the line adds (`avx` for
 *     256-bit vectors on x86-64): at the compile line plus that key's
 *     features, it defines one copy of each mergeable function whose
 *     by-value vectors pass in registers only at that key, under a name
 *     tagged with the key. Every object whose level has the key calls that
 *     copy, so its function value is one address at every such level.
 *
 *   No body of another file is ever defined under its own name at the line's
 *   level, so the link can never keep a line-level copy where baseline code
 *   calls it. Own functions are found by their `annotate` marker (the
 *   emitter writes it on the file's own non-generic functions and globals);
 *   everything without it is foreign. A wrong "foreign" is a link error, a
 *   wrong "own" would be a silent illegal instruction, so own is opt-in.
 *
 *   The edits run first at pipeline start, before any inliner, at every -O
 *   and in LTO pre-link. They read nothing Kairo cannot hand over as names
 *   (what each companion defines), so the line object's edit waits for its
 *   companions' compiles or their stored objects.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 */
#pragma once

#include <llvm/ADT/SmallPtrSet.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/ADT/StringRef.h>
#include <llvm/ADT/StringSet.h>
#include <llvm/BinaryFormat/Magic.h>
#include <llvm/IR/Comdat.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/DerivedTypes.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/GlobalAlias.h>
#include <llvm/IR/GlobalVariable.h>
#include <llvm/IR/LLVMContext.h>
#include <llvm/IR/Module.h>
#include <llvm/Object/SymbolicFile.h>
#include <llvm/Support/Error.h>
#include <llvm/Support/MemoryBuffer.h>
#include <llvm/Support/raw_ostream.h>
#include <llvm/TargetParser/Triple.h>

#include <cstddef>
#include <string>
#include <vector>

namespace kairo {

/// What one split run is told, and what it says back. Owned by the codegen
/// job; the pass gets a pointer to it.
class LineSplitCtx {
public:
    /// Which object: 1 the line object, 2 the companion, 3 a keyed companion.
    int role = 0;
    /// The annotation string the emitter marks own declarations with.
    ::std::string marker;
    /// A keyed companion's key tag.
    ::std::string key_tag;
    /// The compile line's level as function attributes: its CPU, and its
    /// features with the line's turned off (an attribute replaces the
    /// object's level, it does not add to it).
    ::std::string base_cpu;
    ::std::string base_features;
    /// What the object format puts before a C symbol (`_` on Mach-O and
    /// 32-bit x86 COFF), so a name read from an object compares with one
    /// read from IR.
    char prefix = 0;
    bool macho = false;
    /// The vector widths whose by-value form differs between the compile line
    /// and the line, with the tag of each width's key.
    ::std::vector<unsigned> widths;
    ::std::vector<::std::string> width_tags;
    /// The line object: the symbols its companion and its keyed companions
    /// define.
    llvm::StringSet<> defk;
    llvm::StringSet<> defkk;
    /// A companion: the symbols it defines after the split.
    ::std::vector<::std::string> defs;
    /// Broken invariants, each one ICE text.
    ::std::vector<::std::string> problems;

    void set(int r, llvm::StringRef mark, llvm::StringRef key, llvm::StringRef triple) {
        role = r;
        marker = mark.str();
        key_tag = key.str();
        llvm::Triple t(triple);
        macho = t.isOSBinFormatMachO();
        prefix = (macho || (t.isOSBinFormatCOFF() && t.getArch() == llvm::Triple::x86)) ? '_' : 0;
    }

    void set_base(llvm::StringRef cpu, llvm::StringRef features) {
        base_cpu = cpu.str();
        base_features = features.str();
    }

    void add_width(unsigned bits, llvm::StringRef tag) {
        widths.push_back(bits);
        width_tags.push_back(tag.str());
    }

    /// `other`'s defs into this one's defk (`keyed` false) or defkk.
    void take_defs(const LineSplitCtx &other, bool keyed) {
        for (const auto &n : other.defs)
            (keyed ? defkk : defk).insert(n);
    }

    /// The global symbols the object or bitcode file at `path` defines, into
    /// defk (`keyed` false) or defkk. False when it cannot be read.
    bool read_defs(llvm::StringRef path, bool keyed) {
        auto buf = llvm::MemoryBuffer::getFile(path);
        if (!buf)
            return false;
        llvm::LLVMContext ctx;
        auto sym = llvm::object::SymbolicFile::createSymbolicFile((*buf)->getMemBufferRef(),
                                                                  llvm::file_magic::unknown, &ctx);
        if (!sym) {
            llvm::consumeError(sym.takeError());
            return false;
        }
        for (const auto &s : (*sym)->symbols()) {
            auto flags = s.getFlags();
            if (!flags) {
                llvm::consumeError(flags.takeError());
                continue;
            }
            using SF = llvm::object::BasicSymbolRef;
            if ((*flags & (SF::SF_Undefined | SF::SF_FormatSpecific)) || !(*flags & SF::SF_Global))
                continue;
            ::std::string name;
            llvm::raw_string_ostream os(name);
            if (auto e = s.printName(os)) {
                llvm::consumeError(::std::move(e));
                continue;
            }
            os.flush();
            (keyed ? defkk : defk).insert(name);
        }
        return true;
    }

    ::std::size_t problem_count() const { return problems.size(); }
    ::std::string problem_at(::std::size_t i) const { return problems[i]; }

    /// `g`'s name as the object's symbol table spells it.
    ::std::string sym_name(const llvm::GlobalValue &g) const {
        llvm::StringRef n = g.getName();
        if (n.consume_front("\1"))
            return n.str();
        return prefix ? ::std::string(1, prefix) + n.str() : n.str();
    }
};

/// The fixed-size vector widths `t` holds by value, at any depth.
inline void line_widths_of(llvm::Type *t, llvm::SmallVectorImpl<unsigned> &out) {
    if (auto *v = llvm::dyn_cast<llvm::FixedVectorType>(t)) {
        out.push_back(static_cast<unsigned>(v->getPrimitiveSizeInBits().getFixedValue()));
        return;
    }
    if (auto *s = llvm::dyn_cast<llvm::StructType>(t)) {
        for (auto *e : s->elements())
            line_widths_of(e, out);
        return;
    }
    if (auto *a = llvm::dyn_cast<llvm::ArrayType>(t))
        line_widths_of(a->getElementType(), out);
}

/// The key tag of `f` when its signature passes a vector by value in a form
/// the compile line does not use (a register where the compile line passes
/// memory), else "". Only the widths ctx lists count. With several, the
/// widest names the key: every architecture's key of a wider width holds the
/// narrower one's (lane_key_features).
inline ::std::string line_key_tag(const LineSplitCtx &c, llvm::Function &f) {
    unsigned best = 0;
    ::std::string tag;
    auto look = [&](llvm::Type *t) {
        llvm::SmallVector<unsigned, 4> ws;
        line_widths_of(t, ws);
        for (unsigned w : ws)
            for (::std::size_t i = 0; i < c.widths.size(); ++i)
                if (c.widths[i] == w && w > best) {
                    best = w;
                    tag = c.width_tags[i];
                }
    };
    look(f.getReturnType());
    for (auto &a : f.args())
        look(a.getType());
    return tag;
}

/// The own declarations: the globals whose `llvm.global.annotations` entry
/// is the marker. Those entries are taken out; the rest stay.
inline void line_take_own(llvm::Module &m, llvm::StringRef marker, llvm::SmallPtrSetImpl<llvm::GlobalValue *> &own) {
    auto *ann = m.getNamedGlobal("llvm.global.annotations");
    if (!ann || !ann->hasInitializer())
        return;
    auto *arr = llvm::dyn_cast<llvm::ConstantArray>(ann->getInitializer());
    if (!arr)
        return;
    llvm::SmallVector<llvm::Constant *, 8> keep;
    llvm::SmallVector<llvm::GlobalVariable *, 8> strs;
    for (auto &op : arr->operands()) {
        auto *s = llvm::dyn_cast<llvm::ConstantStruct>(op.get());
        auto *g = s && s->getNumOperands() >= 2 ? llvm::dyn_cast<llvm::GlobalValue>(s->getOperand(0)->stripPointerCasts())
                                                : nullptr;
        auto *str = g ? llvm::dyn_cast<llvm::GlobalVariable>(s->getOperand(1)->stripPointerCasts()) : nullptr;
        auto *cda = str && str->hasInitializer() ? llvm::dyn_cast<llvm::ConstantDataSequential>(str->getInitializer())
                                                 : nullptr;
        if (cda && cda->isCString() && cda->getAsCString() == marker) {
            own.insert(g);
            strs.push_back(str);
            continue;
        }
        keep.push_back(llvm::cast<llvm::Constant>(op.get()));
    }
    if (keep.size() == arr->getNumOperands())
        return;
    if (keep.empty()) {
        ann->eraseFromParent();
    } else {
        auto *ty = llvm::ArrayType::get(arr->getType()->getElementType(), keep.size());
        auto *na = new llvm::GlobalVariable(m, ty, ann->isConstant(), ann->getLinkage(),
                                            llvm::ConstantArray::get(ty, keep), "");
        na->setSection(ann->getSection());
        na->takeName(ann);
        ann->eraseFromParent();
    }
    for (auto *s : strs)
        if (s->use_empty() && s->getParent())
            s->eraseFromParent();
}

/// `g` with no definition left in this object. A local can never be a
/// declaration: it is erased when nothing uses it.
inline void line_to_decl(llvm::GlobalValue *g) {
    if (auto *f = llvm::dyn_cast<llvm::Function>(g)) {
        f->deleteBody();
        f->setComdat(nullptr);
        return;
    }
    if (auto *v = llvm::dyn_cast<llvm::GlobalVariable>(g)) {
        v->setInitializer(nullptr);
        v->setLinkage(llvm::GlobalValue::ExternalLinkage);
        v->setComdat(nullptr);
    }
}

/// `g` made local to this object.
inline void line_internalize(llvm::GlobalObject *g) {
    g->setLinkage(llvm::GlobalValue::InternalLinkage);
    g->setVisibility(llvm::GlobalValue::DefaultVisibility);
    g->setDLLStorageClass(llvm::GlobalValue::DefaultStorageClass);
    g->setComdat(nullptr);
}

/// Whether a non-local global's initializer reaches `v`: shared data that
/// would point at a local copy.
inline bool line_shared_data_uses(llvm::Value *v, int depth = 0) {
    if (depth > 8)
        return true;
    for (auto *u : v->users()) {
        if (auto *gv = llvm::dyn_cast<llvm::GlobalVariable>(u)) {
            if (!gv->hasLocalLinkage() && !gv->getName().starts_with("llvm."))
                return true;
            continue;
        }
        if (llvm::isa<llvm::Constant>(u) && line_shared_data_uses(u, depth + 1))
            return true;
    }
    return false;
}

/// `f` under the name `name`, keeping every reference.
inline void line_rename(llvm::Function *f, const ::std::string &name) {
    if (auto *old = f->getParent()->getNamedValue(name); old && old != f) {
        old->replaceAllUsesWith(f);
        old->eraseFromParent();
    }
    f->setName(name);
}

/// `f`, a mergeable copy under a tagged name, in a group of that name (none
/// on Mach-O): a group under its untagged name would let the link keep the
/// companion's untagged group and drop this copy.
inline void line_tagged_comdat(const LineSplitCtx &c, llvm::Function *f) {
    f->setComdat(c.macho ? nullptr : f->getParent()->getOrInsertComdat(f->getName()));
}

/// Every load-time entry (`llvm.global_ctors`, `llvm.global_dtors`) out of
/// `m`. The variables an entry initialises (its associated data: an inline
/// or template variable's guarded init) are collected in `data`; local
/// functions only an entry called are erased.
inline void line_drop_load_time(llvm::Module &m, llvm::SmallVectorImpl<llvm::GlobalVariable *> &data) {
    llvm::SmallVector<llvm::Function *, 8> fns;
    for (const char *name : {"llvm.global_ctors", "llvm.global_dtors"}) {
        auto *list = m.getNamedGlobal(name);
        if (!list)
            continue;
        if (auto *arr = llvm::dyn_cast_or_null<llvm::ConstantArray>(list->hasInitializer() ? list->getInitializer() : nullptr))
            for (auto &op : arr->operands()) {
                auto *s = llvm::dyn_cast<llvm::ConstantStruct>(op.get());
                if (!s || s->getNumOperands() < 2)
                    continue;
                if (auto *f = llvm::dyn_cast<llvm::Function>(s->getOperand(1)->stripPointerCasts()))
                    fns.push_back(f);
                if (s->getNumOperands() > 2)
                    if (auto *d = llvm::dyn_cast<llvm::GlobalVariable>(s->getOperand(2)->stripPointerCasts()))
                        data.push_back(d);
            }
        list->eraseFromParent();
    }
    for (auto *f : fns)
        if (f->getParent() && f->hasLocalLinkage() && f->use_empty())
            f->eraseFromParent();
}

/// Every global of `c`'s group without its definition here; a local member
/// nothing else uses is erased.
inline void line_group_to_decl(llvm::Module &m, const llvm::Comdat *c) {
    llvm::SmallVector<llvm::GlobalObject *, 4> members;
    for (auto &f : m.functions())
        if (f.getComdat() == c)
            members.push_back(&f);
    for (auto &v : m.globals())
        if (v.getComdat() == c)
            members.push_back(&v);
    for (auto *g : members) {
        if (g->hasLocalLinkage()) {
            g->setComdat(nullptr);
            continue;
        }
        line_to_decl(g);
    }
    for (auto *g : members)
        if (g->hasLocalLinkage() && g->use_empty())
            g->eraseFromParent();
}

/// A non-local alias replaced by a declaration of its own name and type.
/// An alias that keys its aliasee's group (an MSVC vftable: the alias names
/// a private table in the group of the alias's name) takes the group along:
/// a group whose key is only declared here is an error on COFF.
inline void line_alias_to_decl(llvm::GlobalAlias *a) {
    llvm::Module &m = *a->getParent();
    const llvm::Comdat *group = nullptr;
    if (auto *obj = a->getAliaseeObject(); obj && obj->getComdat() && obj->getComdat()->getName() == a->getName())
        group = obj->getComdat();
    llvm::GlobalValue *d = nullptr;
    if (auto *ft = llvm::dyn_cast<llvm::FunctionType>(a->getValueType()))
        d = llvm::Function::Create(ft, llvm::GlobalValue::ExternalLinkage, a->getAddressSpace(), "", &m);
    else
        d = new llvm::GlobalVariable(m, a->getValueType(), false, llvm::GlobalValue::ExternalLinkage, nullptr, "");
    d->setVisibility(a->getVisibility());
    d->setDLLStorageClass(a->getDLLStorageClass());
    d->takeName(a);
    a->replaceAllUsesWith(d);
    a->eraseFromParent();
    if (group)
        line_group_to_decl(m, group);
}

/// The line object (role 1).
inline bool line_split_line(LineSplitCtx &c, llvm::Module &m) {
    llvm::SmallPtrSet<llvm::GlobalValue *, 32> own;
    line_take_own(m, c.marker, own);

    // Nothing of a line object runs at load: an inline variable's guarded
    // init moves to the companion, which defines that variable.
    llvm::SmallVector<llvm::GlobalVariable *, 4> inited;
    line_drop_load_time(m, inited);
    for (auto *v : inited) {
        if (own.count(v))
            continue;
        if (!c.defk.count(c.sym_name(*v)))
            c.problems.push_back("line object: the companion does not define '" + v->getName().str() +
                                 "', whose initialiser runs at load");
        if (const llvm::Comdat *g = v->getComdat())
            line_group_to_decl(m, g);
        else
            line_to_decl(v);
    }

    llvm::SmallVector<llvm::GlobalAlias *, 4> aliases;
    for (auto &a : m.aliases())
        aliases.push_back(&a);
    for (auto *a : aliases) {
        if (a->hasLocalLinkage())
            continue;
        auto *obj = a->getAliaseeObject();
        if (obj && own.count(obj))
            continue;
        if (c.defk.count(c.sym_name(*a))) {
            line_alias_to_decl(a);
        } else {
            a->setLinkage(llvm::GlobalValue::InternalLinkage);
            a->setVisibility(llvm::GlobalValue::DefaultVisibility);
        }
    }

    llvm::SmallVector<llvm::Function *, 64> fns;
    for (auto &f : m.functions())
        fns.push_back(&f);
    for (auto *f : fns) {
        if (f->getName().starts_with("llvm."))
            continue;
        ::std::string tag = line_key_tag(c, *f);
        // An instance homed in another object (`extern template` of an inline
        // body): its body is here only to inline at the line's level, an
        // out-of-line call binds to the home's baseline copy. With a key its
        // by-value vectors pass unlike the home's, so it is a mergeable
        // tagged copy as an implicit instance is.
        if (f->hasAvailableExternallyLinkage()) {
            if (tag.empty())
                continue;
            f->setLinkage(llvm::GlobalValue::LinkOnceODRLinkage);
        }
        bool merge = f->hasLinkOnceLinkage() || f->hasWeakLinkage();
        if (f->isDeclaration()) {
            // A call of a mergeable vector function: the keyed copy, when one
            // of this module's keyed companions defines it.
            if (!tag.empty()) {
                ::std::string tn = f->getName().str() + ".kl." + tag;
                if (c.defkk.count(c.prefix ? ::std::string(1, c.prefix) + tn : tn))
                    line_rename(f, tn);
            }
            continue;
        }
        if (f->hasLocalLinkage())
            continue;
        bool is_own = own.count(f) != 0;
        if (is_own && (tag.empty() || !merge))
            continue;
        if (!tag.empty() && merge) {
            ::std::string tn = f->getName().str() + ".kl." + tag;
            line_rename(f, tn);
            if (c.defkk.count(c.sym_name(*f))) {
                if (f->hasLinkOnceODRLinkage() || f->hasWeakODRLinkage()) {
                    f->setLinkage(llvm::GlobalValue::AvailableExternallyLinkage);
                    f->setComdat(nullptr);
                    f->setDLLStorageClass(llvm::GlobalValue::DefaultStorageClass);
                } else {
                    line_to_decl(f);
                }
            } else if (!c.base_features.empty()) {
                // No keyed companion defines it (an implicit instance only
                // the file's own code uses): it keeps the tagged name and is
                // built at the compile line plus the key. Every caller of a
                // tagged name has the key, and every level with the key
                // shares the one copy, so its value is the same everywhere.
                ::std::string fs = c.base_features;
                for (llvm::StringRef rest = tag; !rest.empty();) {
                    auto [k, tail] = rest.split('_');
                    fs += ",+" + k.str();
                    rest = tail;
                }
                f->removeFnAttr("target-cpu");
                f->removeFnAttr("target-features");
                if (!c.base_cpu.empty())
                    f->addFnAttr("target-cpu", c.base_cpu);
                f->addFnAttr("target-features", fs);
                line_tagged_comdat(c, f);
            } else {
                line_internalize(f);
            }
            continue;
        }
        if (merge) {
            if (c.defk.count(c.sym_name(*f))) {
                if (f->hasLinkOnceODRLinkage() || f->hasWeakODRLinkage()) {
                    f->setLinkage(llvm::GlobalValue::AvailableExternallyLinkage);
                    f->setComdat(nullptr);
                    f->setDLLStorageClass(llvm::GlobalValue::DefaultStorageClass);
                } else {
                    line_to_decl(f);
                }
                continue;
            }
            // A body the companion does not define (an implicit instance only
            // the file's own code uses, a header's inline function): its ABI
            // is the compile line's (no by-value form differs), so it keeps
            // its name and is built at the compile line's level. Any copy the
            // linker keeps is then baseline code, and a value taken here is
            // the same as everywhere else.
            if (!c.base_features.empty()) {
                f->removeFnAttr("target-cpu");
                f->removeFnAttr("target-features");
                if (!c.base_cpu.empty())
                    f->addFnAttr("target-cpu", c.base_cpu);
                f->addFnAttr("target-features", c.base_features);
                continue;
            }
            if (line_shared_data_uses(f))
                c.problems.push_back("line object: shared data points at '" + f->getName().str() +
                                     "', which only the line object defines");
            line_internalize(f);
            continue;
        }
        if (c.defk.count(c.sym_name(*f))) {
            line_to_decl(f);
            continue;
        }
        c.problems.push_back("line object: '" + f->getName().str() +
                             "' is a strong definition the file does not declare and the companion does not define");
    }

    // Strong foreign data is the companion's; mergeable data stays (data
    // runs nothing, and both copies hold the same bytes).
    for (auto &v : m.globals()) {
        if (v.isDeclaration() || v.hasLocalLinkage() || own.count(&v) || v.getName().starts_with("llvm."))
            continue;
        if (v.hasLinkOnceLinkage() || v.hasWeakLinkage() || v.hasCommonLinkage() ||
            v.hasAppendingLinkage())
            continue;
        if (c.defk.count(c.sym_name(v)))
            line_to_decl(&v);
    }
    return true;
}

/// The companion (role 2).
inline bool line_split_companion(LineSplitCtx &c, llvm::Module &m) {
    llvm::SmallPtrSet<llvm::GlobalValue *, 32> own;
    line_take_own(m, c.marker, own);
    auto strong = [](const llvm::GlobalValue &g) {
        return !g.isDeclaration() && !g.hasLocalLinkage() && !g.hasLinkOnceLinkage() && !g.hasWeakLinkage() &&
               !g.hasCommonLinkage() && !g.hasAvailableExternallyLinkage();
    };

    llvm::SmallVector<llvm::GlobalAlias *, 4> aliases;
    for (auto &a : m.aliases())
        aliases.push_back(&a);
    for (auto *a : aliases) {
        auto *obj = a->getAliaseeObject();
        if (!a->hasLocalLinkage() && obj && own.count(obj) && strong(*obj))
            line_alias_to_decl(a);
    }

    // The file's own strong functions and data are the line object's.
    for (auto *g : own) {
        if (!strong(*g))
            continue;
        if (auto *f = llvm::dyn_cast<llvm::Function>(g))
            line_to_decl(f);
        else if (auto *v = llvm::dyn_cast<llvm::GlobalVariable>(g))
            line_to_decl(v);
    }

    // Kept whether or not this object calls them: the line object may have
    // inlined differently and bind to any of them.
    for (auto &f : m.functions()) {
        if (f.hasLinkOnceODRLinkage())
            f.setLinkage(llvm::GlobalValue::WeakODRLinkage);
        else if (f.hasLinkOnceAnyLinkage())
            f.setLinkage(llvm::GlobalValue::WeakAnyLinkage);
    }
    for (auto &v : m.globals()) {
        if (v.hasLinkOnceODRLinkage())
            v.setLinkage(llvm::GlobalValue::WeakODRLinkage);
        else if (v.hasLinkOnceAnyLinkage())
            v.setLinkage(llvm::GlobalValue::WeakAnyLinkage);
    }
    for (auto &a : m.aliases()) {
        if (a.hasLinkOnceODRLinkage())
            a.setLinkage(llvm::GlobalValue::WeakODRLinkage);
        else if (a.hasLinkOnceAnyLinkage())
            a.setLinkage(llvm::GlobalValue::WeakAnyLinkage);
    }

    c.defs.clear();
    for (auto &g : m.global_values())
        if (!g.isDeclaration() && !g.hasLocalLinkage() && !g.hasAvailableExternallyLinkage() &&
            !g.getName().starts_with("llvm."))
            c.defs.push_back(c.sym_name(g));
    return true;
}

/// A keyed companion (role 3).
inline bool line_split_keyed(LineSplitCtx &c, llvm::Module &m) {
    llvm::SmallPtrSet<llvm::GlobalValue *, 32> own;
    line_take_own(m, c.marker, own);
    // Its code runs only where a line object with the key calls it: nothing
    // at load.
    llvm::SmallVector<llvm::GlobalVariable *, 4> inited;
    line_drop_load_time(m, inited);

    llvm::SmallVector<llvm::GlobalAlias *, 4> aliases;
    for (auto &a : m.aliases())
        aliases.push_back(&a);
    for (auto *a : aliases)
        if (!a->hasLocalLinkage())
            line_alias_to_decl(a);

    c.defs.clear();
    llvm::SmallVector<llvm::Function *, 64> fns;
    for (auto &f : m.functions())
        fns.push_back(&f);
    llvm::SmallVector<llvm::Function *, 16> kept;
    llvm::SmallVector<llvm::Function *, 64> rest;
    for (auto *f : fns) {
        if (f->isDeclaration() || f->hasLocalLinkage() || f->getName().starts_with("llvm."))
            continue;
        ::std::string tag = line_key_tag(c, *f);
        bool merge = f->hasLinkOnceLinkage() || f->hasWeakLinkage();
        if (!tag.empty() && merge) {
            line_rename(f, f->getName().str() + ".kl." + tag);
            if (tag == c.key_tag) {
                // The one copy every object at the key binds to: hidden, so
                // each shared library has its own, as an inline body's.
                f->setLinkage(llvm::GlobalValue::WeakODRLinkage);
                f->setVisibility(llvm::GlobalValue::HiddenVisibility);
                f->setDLLStorageClass(llvm::GlobalValue::DefaultStorageClass);
                line_tagged_comdat(c, f);
                c.defs.push_back(c.sym_name(*f));
                kept.push_back(f);
                continue;
            }
        }
        rest.push_back(f);
    }

    // A mergeable body without a key that a kept copy reaches may be an
    // instance only the key's macros make (libc++ sizes its algorithm vectors
    // by __AVX__), which no baseline object defines: it stays here as a local
    // copy, run only from the kept copies. One that shared data names keeps
    // its global identity and is declared, as every other body is.
    llvm::SmallPtrSet<llvm::Function *, 32> reached;
    llvm::SmallVector<llvm::Function *, 32> work(kept.begin(), kept.end());
    while (!work.empty()) {
        llvm::Function *f = work.pop_back_val();
        for (auto &bb : *f)
            for (auto &ins : bb)
                for (auto &op : ins.operands()) {
                    auto *g = llvm::dyn_cast<llvm::Function>(op.get()->stripPointerCasts());
                    if (!g || g->isDeclaration() || g->getName().starts_with("llvm.") || !reached.insert(g).second)
                        continue;
                    if (g->hasLocalLinkage() ||
                        ((g->hasLinkOnceLinkage() || g->hasWeakLinkage()) && line_key_tag(c, *g).empty()))
                        work.push_back(g);
                }
    }
    for (auto *f : rest) {
        bool merge = f->hasLinkOnceLinkage() || f->hasWeakLinkage();
        if (merge && reached.count(f) && line_key_tag(c, *f).empty() && !line_shared_data_uses(f))
            line_internalize(f);
        else
            line_to_decl(f);
    }

    // Strong data is the line object's or the companion's; mergeable data
    // stays, since a kept copy may be the only one that names it.
    for (auto &v : m.globals()) {
        if (v.isDeclaration() || v.hasLocalLinkage() || v.getName().starts_with("llvm."))
            continue;
        if (v.hasLinkOnceLinkage() || v.hasWeakLinkage() || v.hasCommonLinkage() || v.hasAppendingLinkage())
            continue;
        line_to_decl(&v);
    }
    return true;
}

/// The pass's run function (KairoPassRunFn): `ctx` is a LineSplitCtx.
inline bool kairo_line_split(llvm::Module *m, llvm::Function *, void *ctx) {
    auto *c = static_cast<LineSplitCtx *>(ctx);
    if (!c || !m)
        return false;
    c->problems.clear();
    switch (c->role) {
    case 1:
        return line_split_line(*c, *m);
    case 2:
        return line_split_companion(*c, *m);
    case 3:
        return line_split_keyed(*c, *m);
    default:
        return false;
    }
}

} // namespace kairo
