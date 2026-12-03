/* --- The Kairo Project -------------- Compiler/Optimize/DebugInfoEdit.hh --- */
/*
 *   The C++ side of the debug-name rewrite (Optimize/DebugRename.k): what
 *   Kairo cannot spell, or what is LLVM bookkeeping with no naming rule in
 *   it.
 *
 *   NameTree: an Itanium mangled name as a flat tree. A debug-info type
 *   carries its mangled name as its identifier (`_ZTS...`), and a function
 *   as its linkage name, in every unit that mentions it, forward
 *   declarations included; the mangled name is the one description of a
 *   C++ type that is the same in every unit, so the Kairo name is computed
 *   from it and from nothing a single unit holds. The demangler's own tree
 *   is a set of template classes; this copies the part the rewrite reads
 *   into nodes Kairo can index.
 *
 *   Edit: the debug-info nodes of one module that come from Kairo files,
 *   and the edits the rewrite asks for. A node shared with C++ code (a
 *   base type, a pointer type, a subroutine type) is never changed in
 *   place: the Kairo spelling is a second node, and only what a Kairo file
 *   declares is pointed at it.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 */
#pragma once

#include <llvm/ADT/DenseMap.h>
#include <llvm/ADT/DenseSet.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/ADT/StringRef.h>
#include <llvm/BinaryFormat/Dwarf.h>
#include <llvm/Demangle/ItaniumDemangle.h>
#include <llvm/Demangle/Utility.h>
#include <llvm/IR/DIBuilder.h>
#include <llvm/IR/DebugInfoMetadata.h>
#include <llvm/IR/DebugProgramInstruction.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/GlobalVariable.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Metadata.h>
#include <llvm/IR/Module.h>
#include <llvm/Support/Allocator.h>

#include <cstdint>
#include <cstdlib>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace kairo::dbg {

/// What a NameTree node is (NameNode::kind).
inline constexpr uint8_t NK_Unknown = 0;    ///< anything the rewrite has no rule for; `text` is its C++ spelling
inline constexpr uint8_t NK_Name = 1;       ///< one name segment (a namespace, a record, a function, a builtin type), `parent` its scope
inline constexpr uint8_t NK_Pointer = 2;    ///< `child *`
inline constexpr uint8_t NK_LRef = 3;       ///< `child &`
inline constexpr uint8_t NK_RRef = 4;       ///< `child &&`
inline constexpr uint8_t NK_Qual = 5;       ///< `child` with `quals` (1 const, 2 volatile)
inline constexpr uint8_t NK_Value = 6;      ///< a template value argument, `text` its digits (a leading `-` when negative)
inline constexpr uint8_t NK_Function = 7;   ///< a function type: `args[0]` the result, the rest its parameters; `count` 1 when noexcept
inline constexpr uint8_t NK_Array = 8;      ///< `child[count]`
inline constexpr uint8_t NK_Local = 9;      ///< the scope "inside function `child`"
inline constexpr uint8_t NK_Closure = 10;   ///< a closure type, `parent` its scope
inline constexpr uint8_t NK_Encoding = 11;  ///< a function: `child` its name, `args` its parameter types
inline constexpr uint8_t NK_Ctor = 12;      ///< a constructor of `parent`
inline constexpr uint8_t NK_Dtor = 13;      ///< the destructor of `parent`
inline constexpr uint8_t NK_Conversion = 14; ///< a conversion operator of `parent` to `child`

struct NameNode {
    uint8_t kind = NK_Unknown;
    uint8_t quals = 0;
    bool has_args = false;
    int32_t parent = -1;
    int32_t child = -1;
    int64_t count = 0;
    ::std::string text;
    ::std::vector<int32_t> args;
};

namespace detail {

    /// The demangler's node allocator: nodes live until the parse's owner dies.
    class NodeAlloc {
        llvm::BumpPtrAllocator _a;

    public:
        void reset() { _a.Reset(); }

        template <typename T, typename... Args> T *makeNode(Args &&...args) {
            return new (_a.Allocate(sizeof(T), alignof(::std::max_align_t))) T(::std::forward<Args>(args)...);
        }

        void *allocateNodeArray(size_t n) {
            return _a.Allocate(sizeof(llvm::itanium_demangle::Node *) * n, alignof(::std::max_align_t));
        }
    };

} // namespace detail

/// One mangled name, parsed. Indexes are into `nodes`; -1 is "none".
class NameTree {
    using Node = llvm::itanium_demangle::Node;
    using NodeArray = llvm::itanium_demangle::NodeArray;

public:
    ::std::vector<NameNode> nodes;
    int32_t root = -1;

    bool ok() const { return root >= 0; }
    uint8_t kind(int32_t i) const { return _in(i) ? nodes[i].kind : NK_Unknown; }
    uint8_t quals(int32_t i) const { return _in(i) ? nodes[i].quals : uint8_t(0); }
    bool has_args(int32_t i) const { return _in(i) && nodes[i].has_args; }
    int32_t parent(int32_t i) const { return _in(i) ? nodes[i].parent : -1; }
    int32_t child(int32_t i) const { return _in(i) ? nodes[i].child : -1; }
    int64_t count(int32_t i) const { return _in(i) ? nodes[i].count : 0; }
    ::std::string text(int32_t i) const { return _in(i) ? nodes[i].text : ::std::string(); }
    size_t arg_count(int32_t i) const { return _in(i) ? nodes[i].args.size() : 0; }
    int32_t arg(int32_t i, size_t k) const { return _in(i) && k < nodes[i].args.size() ? nodes[i].args[k] : -1; }

    /// Parses `mangled`: a type's `_ZTS` name gives the type, a function's
    /// `_Z` name its NK_Encoding (or its bare name when the mangling holds
    /// no parameters). Anything else leaves the tree not ok().
    void parse(llvm::StringRef mangled) {
        nodes.clear();
        root = -1;
        llvm::itanium_demangle::ManglingParser<detail::NodeAlloc> p(mangled.data(), mangled.data() + mangled.size());
        if (mangled.starts_with("_ZTS")) {
            llvm::itanium_demangle::ManglingParser<detail::NodeAlloc> tp(mangled.data() + 4,
                                                                          mangled.data() + mangled.size());
            const Node *t = tp.parseType();
            if (t != nullptr) {
                root = _conv(t);
            }

            return;
        }

        if (!mangled.starts_with("_Z")) {
            return;
        }

        const Node *n = p.parse();
        if (n != nullptr) {
            root = _conv(n);
        }
    }

private:
    bool _in(int32_t i) const { return i >= 0 && static_cast<size_t>(i) < nodes.size(); }

    int32_t _add(uint8_t kind) {
        nodes.emplace_back();
        nodes.back().kind = kind;
        return static_cast<int32_t>(nodes.size() - 1);
    }

    static ::std::string _str(::std::string_view s) { return ::std::string(s.data(), s.size()); }

    int32_t _unknown(const Node *n) {
        int32_t i = _add(NK_Unknown);
        llvm::itanium_demangle::OutputBuffer ob;
        n->print(ob);
        if (ob.getBuffer() != nullptr) {
            nodes[i].text.assign(ob.getBuffer(), ob.getCurrentPosition());
            ::std::free(ob.getBuffer());
        }

        return i;
    }

    /// Template arguments of `to`, packs flattened in place.
    void _args(int32_t to, NodeArray params) {
        for (const Node *a : params) {
            if (a == nullptr) {
                continue;
            }

            if (a->getKind() == Node::KTemplateArgumentPack) {
                NodeArray inner;
                static_cast<const llvm::itanium_demangle::TemplateArgumentPack *>(a)->match(
                    [&](NodeArray e) { inner = e; });
                _args(to, inner);
                continue;
            }

            if (a->getKind() == Node::KParameterPack) {
                NodeArray inner;
                static_cast<const llvm::itanium_demangle::ParameterPack *>(a)->match([&](NodeArray e) { inner = e; });
                _args(to, inner);
                continue;
            }

            int32_t c = _conv(a);
            nodes[to].args.push_back(c);
        }
    }

    int32_t _conv(const Node *n) {
        namespace id = llvm::itanium_demangle;
        if (n == nullptr) {
            return -1;
        }

        switch (n->getKind()) {
        case Node::KNameType: {
            ::std::string_view name;
            static_cast<const id::NameType *>(n)->match([&](::std::string_view s) { name = s; });
            // clang names a closure with internal linkage `$_N`, counted in
            // the whole unit.
            if (name.size() > 2 && name[0] == '$' && name[1] == '_') {
                int32_t i = _add(NK_Closure);
                nodes[i].text = "$";
                nodes[i].count = ::std::strtoll(_str(name.substr(2)).c_str(), nullptr, 10);
                return i;
            }

            int32_t i = _add(NK_Name);
            nodes[i].text = _str(name);
            return i;
        }
        case Node::KNestedName: {
            const auto *nn = static_cast<const id::NestedName *>(n);
            int32_t scope = _conv(nn->Qual);
            int32_t leaf = _conv(nn->Name);
            if (leaf >= 0 && nodes[leaf].parent < 0) {
                nodes[leaf].parent = scope;
            }

            return leaf;
        }
        case Node::KLocalName: {
            const auto *ln = static_cast<const id::LocalName *>(n);
            int32_t fn = _conv(ln->Encoding);
            int32_t scope = _add(NK_Local);
            nodes[scope].child = fn;
            int32_t leaf = _conv(ln->Entity);
            // The entity's outermost segment is what sits in the function.
            int32_t top = leaf;
            while (top >= 0 && nodes[top].parent >= 0) {
                top = nodes[top].parent;
            }

            if (top >= 0) {
                nodes[top].parent = scope;
            }

            return leaf;
        }
        case Node::KNameWithTemplateArgs: {
            const auto *nt = static_cast<const id::NameWithTemplateArgs *>(n);
            int32_t i = _conv(nt->Name);
            if (i < 0) {
                return i;
            }

            nodes[i].has_args = true;
            if (nt->TemplateArgs != nullptr && nt->TemplateArgs->getKind() == Node::KTemplateArgs) {
                NodeArray params;
                static_cast<const id::TemplateArgs *>(nt->TemplateArgs)->match([&](NodeArray p, const Node *) {
                    params = p;
                });
                _args(i, params);
            }

            return i;
        }
        case Node::KGlobalQualifiedName: {
            const Node *c = nullptr;
            static_cast<const id::GlobalQualifiedName *>(n)->match([&](const Node *x) { c = x; });
            return _conv(c);
        }
        case Node::KAbiTagAttr: {
            const Node *base = nullptr;
            static_cast<const id::AbiTagAttr *>(n)->match([&](const Node *b, ::std::string_view) { base = b; });
            return _conv(base);
        }
        case Node::KSpecialName: {
            const Node *c = nullptr;
            ::std::string_view what;
            static_cast<const id::SpecialName *>(n)->match([&](::std::string_view s, const Node *x) {
                what = s;
                c = x;
            });
            return what == "typeinfo name for " ? _conv(c) : _unknown(n);
        }
        case Node::KDotSuffix: {
            const Node *pre = nullptr;
            static_cast<const id::DotSuffix *>(n)->match([&](const Node *p, ::std::string_view) { pre = p; });
            return _conv(pre);
        }
        case Node::KForwardTemplateReference: {
            const auto *fr = static_cast<const id::ForwardTemplateReference *>(n);
            return fr->Ref != nullptr ? _conv(fr->Ref) : _unknown(n);
        }
        case Node::KParameterPack: {
            // A pack in type position stands for its one element.
            NodeArray data;
            static_cast<const id::ParameterPack *>(n)->match([&](NodeArray d) { data = d; });
            return data.size() == 1 ? _conv(data[0]) : _unknown(n);
        }
        case Node::KPointerType: {
            const Node *c = nullptr;
            static_cast<const id::PointerType *>(n)->match([&](const Node *x) { c = x; });
            int32_t i = _add(NK_Pointer);
            int32_t k = _conv(c);
            nodes[i].child = k;
            return i;
        }
        case Node::KReferenceType: {
            const Node *c = nullptr;
            id::ReferenceKind rk = id::ReferenceKind::LValue;
            static_cast<const id::ReferenceType *>(n)->match([&](const Node *x, id::ReferenceKind r) {
                c = x;
                rk = r;
            });
            int32_t i = _add(rk == id::ReferenceKind::LValue ? NK_LRef : NK_RRef);
            int32_t k = _conv(c);
            nodes[i].child = k;
            return i;
        }
        case Node::KQualType: {
            const Node *c = nullptr;
            id::Qualifiers q = id::QualNone;
            static_cast<const id::QualType *>(n)->match([&](const Node *x, id::Qualifiers qq) {
                c = x;
                q = qq;
            });
            int32_t i = _add(NK_Qual);
            nodes[i].quals = static_cast<uint8_t>(((q & id::QualConst) != 0 ? 1 : 0) | ((q & id::QualVolatile) != 0 ? 2 : 0));
            int32_t k = _conv(c);
            nodes[i].child = k;
            return i;
        }
        case Node::KArrayType: {
            const Node *base = nullptr;
            const Node *dim = nullptr;
            static_cast<const id::ArrayType *>(n)->match([&](const Node *b, const Node *d) {
                base = b;
                dim = d;
            });
            if (dim == nullptr || dim->getKind() != Node::KNameType) {
                return _unknown(n);
            }

            ::std::string_view digits;
            static_cast<const id::NameType *>(dim)->match([&](::std::string_view s) { digits = s; });
            int32_t i = _add(NK_Array);
            nodes[i].count = ::std::strtoll(_str(digits).c_str(), nullptr, 10);
            int32_t k = _conv(base);
            nodes[i].child = k;
            return i;
        }
        case Node::KFunctionType: {
            const Node *ret = nullptr;
            const Node *ex = nullptr;
            NodeArray params;
            static_cast<const id::FunctionType *>(n)->match(
                [&](const Node *r, NodeArray p, id::Qualifiers, id::FunctionRefQual, const Node *e) {
                    ret = r;
                    params = p;
                    ex = e;
                });
            int32_t i = _add(NK_Function);
            nodes[i].count = ex != nullptr ? 1 : 0;
            int32_t r = _conv(ret);
            nodes[i].args.push_back(r);
            _args(i, params);
            return i;
        }
        case Node::KFunctionEncoding: {
            const Node *name = nullptr;
            NodeArray params;
            static_cast<const id::FunctionEncoding *>(n)->match(
                [&](const Node *, const Node *nm, NodeArray p, const Node *, const Node *, id::Qualifiers,
                    id::FunctionRefQual) {
                    name = nm;
                    params = p;
                });
            int32_t i = _add(NK_Encoding);
            int32_t nm = _conv(name);
            nodes[i].child = nm;
            _args(i, params);
            return i;
        }
        case Node::KCtorDtorName: {
            bool dtor = false;
            static_cast<const id::CtorDtorName *>(n)->match([&](const Node *, bool d, int) { dtor = d; });
            return _add(dtor ? NK_Dtor : NK_Ctor);
        }
        case Node::KConversionOperatorType: {
            const Node *ty = nullptr;
            static_cast<const id::ConversionOperatorType *>(n)->match([&](const Node *t) { ty = t; });
            int32_t i = _add(NK_Conversion);
            int32_t k = _conv(ty);
            nodes[i].child = k;
            return i;
        }
        case Node::KClosureTypeName: {
            ::std::string_view count;
            static_cast<const id::ClosureTypeName *>(n)->match(
                [&](NodeArray, const Node *, NodeArray, const Node *, ::std::string_view c) { count = c; });
            int32_t i = _add(NK_Closure);
            // `Ul..E_` is the first of its function, `Ul..E0_` the second.
            nodes[i].count = count.empty() ? 0 : ::std::strtoll(_str(count).c_str(), nullptr, 10) + 1;
            return i;
        }
        case Node::KIntegerLiteral: {
            ::std::string_view v;
            static_cast<const id::IntegerLiteral *>(n)->match([&](::std::string_view, ::std::string_view x) { v = x; });
            int32_t i = _add(NK_Value);
            nodes[i].text = _str(v);
            // Itanium writes a negative literal with a leading `n`.
            if (!nodes[i].text.empty() && nodes[i].text[0] == 'n') {
                nodes[i].text[0] = '-';
            }

            return i;
        }
        case Node::KBoolExpr: {
            bool v = false;
            static_cast<const id::BoolExpr *>(n)->match([&](bool b) { v = b; });
            int32_t i = _add(NK_Value);
            nodes[i].text = v ? "1" : "0";
            return i;
        }
        default:
            return _unknown(n);
        }
    }
};

/// Whether `f` is a Kairo source file.
inline bool is_kairo_file(const llvm::DIFile *f) {
    return f != nullptr && f->getFilename().ends_with(".k");
}

/// Whether a local of `scope` is declared in a Kairo file: `file` when it
/// has one, else `scope`'s. A local clang adds itself (a method's `this`)
/// names no file.
inline bool is_kairo_local(const llvm::DIFile *file, const llvm::DIScope *scope) {
    if (file == nullptr && scope != nullptr) {
        return is_kairo_file(scope->getFile());
    }

    return is_kairo_file(file);
}

/// The debug-info nodes of one module that Kairo files declare, and the
/// edits of one rewrite. Reads go through LLVM's own accessors; every write
/// goes through here.
class Edit {
public:
    explicit Edit(llvm::Module &m) : _m(m), _ctx(m.getContext()) { _collect(); }

    bool any() const { return _cu != nullptr; }

    size_t composite_count() const { return _composites.size(); }
    llvm::DICompositeType *composite(size_t i) const { return _composites[i]; }
    size_t subprogram_count() const { return _subprograms.size(); }
    llvm::DISubprogram *subprogram(size_t i) const { return _subprograms[i]; }
    size_t basic_count() const { return _basics.size(); }
    llvm::DIBasicType *basic(size_t i) const { return _basics[i]; }
    /// Pointer and array types some Kairo declaration is typed with.
    size_t shaped_count() const { return _shaped.size(); }
    llvm::DIType *shaped(size_t i) const { return _shaped[i]; }
    size_t local_count() const { return _locals.size(); }
    llvm::DILocalVariable *local(size_t i) const { return _locals[i]; }

    // Flat reads, for what Kairo would otherwise spell through templates.

    static ::std::string name_of(const llvm::DINode *n) {
        if (const auto *t = llvm::dyn_cast_or_null<llvm::DIType>(n)) {
            return t->getName().str();
        }

        if (const auto *s = llvm::dyn_cast_or_null<llvm::DISubprogram>(n)) {
            return s->getName().str();
        }

        if (const auto *v = llvm::dyn_cast_or_null<llvm::DIVariable>(n)) {
            return v->getName().str();
        }

        if (const auto *e = llvm::dyn_cast_or_null<llvm::DIEnumerator>(n)) {
            return e->getName().str();
        }

        return ::std::string();
    }

    static ::std::string identifier_of(const llvm::DICompositeType *t) { return t->getIdentifier().str(); }
    static ::std::string linkage_of(const llvm::DISubprogram *s) { return s->getLinkageName().str(); }

    static bool is_basic(const llvm::DINode *n) { return llvm::isa_and_nonnull<llvm::DIBasicType>(n); }
    static bool is_pointer(const llvm::DINode *n) { return _tag(n, llvm::dwarf::DW_TAG_pointer_type); }
    static bool is_const(const llvm::DINode *n) { return _tag(n, llvm::dwarf::DW_TAG_const_type); }
    static bool is_typedef(const llvm::DINode *n) { return _tag(n, llvm::dwarf::DW_TAG_typedef); }
    static bool is_array(const llvm::DINode *n) { return _tag(n, llvm::dwarf::DW_TAG_array_type); }
    static bool is_member(const llvm::DINode *n) { return _tag(n, llvm::dwarf::DW_TAG_member); }

    /// A class, struct, union or enumeration.
    static bool is_record(const llvm::DINode *n) {
        return llvm::isa_and_nonnull<llvm::DICompositeType>(n) && !is_array(n);
    }

    static llvm::DICompositeType *as_composite(llvm::DINode *n) {
        return llvm::dyn_cast_or_null<llvm::DICompositeType>(n);
    }

    static llvm::DIType *as_type(llvm::DINode *n) { return llvm::dyn_cast_or_null<llvm::DIType>(n); }

    /// The record `s` is a member function of, or null.
    static llvm::DICompositeType *scope_record(const llvm::DISubprogram *s) {
        return llvm::dyn_cast_or_null<llvm::DICompositeType>(s->getScope());
    }

    /// The function whose body declares `n`, or null.
    static llvm::DISubprogram *enclosing(const llvm::DINode *n) {
        const llvm::DIScope *sc = nullptr;
        if (const auto *t = llvm::dyn_cast_or_null<llvm::DIType>(n)) {
            sc = t->getScope();
        } else if (const auto *s = llvm::dyn_cast_or_null<llvm::DISubprogram>(n)) {
            sc = s->getScope();
        }

        while (sc != nullptr && !llvm::isa<llvm::DISubprogram>(sc)) {
            sc = sc->getScope();
        }

        return const_cast<llvm::DISubprogram *>(llvm::cast_or_null<llvm::DISubprogram>(sc));
    }

    /// `s` had a parameter named `name`, a name of the compiler's own whose
    /// debug record is gone by now.
    void note_param(const llvm::DISubprogram *s, llvm::StringRef name) {
        if (s != nullptr) {
            _temp_params[s].push_back(name.str());
        }
    }

    /// Numbers the closures of each function: an unnamed class declared in
    /// a function body whose call operator takes no parameter of the
    /// compiler's own. One whose call operator takes a parameter named
    /// with `body_param` is a loop body, numbered apart; one that takes any
    /// other such parameter is a lambda a lowering wrote, and is left as
    /// it is. Within a function they count in source order (line, then the
    /// order clang numbered them, which its mangling keeps).
    void number_closures(llvm::StringRef body_param) {
        struct Row {
            llvm::DICompositeType *type;
            llvm::DISubprogram *owner;
            bool body;
            bool lowered;
        };

        ::std::vector<Row> rows;
        llvm::DenseMap<const llvm::DICompositeType *, size_t> at;
        for (llvm::DICompositeType *c : _composites) {
            if (!c->getName().empty() || c->getTag() != llvm::dwarf::DW_TAG_class_type) {
                continue;
            }

            llvm::DISubprogram *owner = enclosing(c);
            if (owner == nullptr) {
                continue;
            }

            at[c] = rows.size();
            rows.push_back({c, owner, false, false});
        }

        auto classify = [&](const llvm::DISubprogram *s, llvm::StringRef param) {
            auto it = at.find(scope_record(s));
            if (it == at.end()) {
                return;
            }

            if (param.starts_with(body_param)) {
                rows[it->second].body = true;
            } else {
                rows[it->second].lowered = true;
            }
        };

        for (const auto &entry : _temp_params) {
            for (const ::std::string &name : entry.second) {
                classify(entry.first, name);
                if (const llvm::DISubprogram *decl = entry.first->getDeclaration()) {
                    classify(decl, name);
                }
            }
        }

        auto before = [](const Row &a, const Row &b) {
            if (a.type->getLine() != b.type->getLine()) {
                return a.type->getLine() < b.type->getLine();
            }

            llvm::StringRef x = a.type->getIdentifier();
            llvm::StringRef y = b.type->getIdentifier();
            return x.size() != y.size() ? x.size() < y.size() : x < y;
        };

        for (const Row &r : rows) {
            if (r.lowered && !r.body) {
                continue;
            }

            unsigned n = 0;
            for (const Row &o : rows) {
                if (o.owner == r.owner && o.body == r.body && !(o.lowered && !o.body) && before(o, r)) {
                    n += 1;
                }
            }

            _closures[r.type] = (n << 1) | (r.body ? 1u : 0u);
        }
    }

    /// Whether `t` is a closure type number_closures numbered.
    bool is_closure(const llvm::DICompositeType *t) const { return _closures.count(t) != 0; }
    bool closure_is_body(const llvm::DICompositeType *t) const { return (_closures.lookup(t) & 1u) != 0; }
    unsigned closure_number(const llvm::DICompositeType *t) const { return _closures.lookup(t) >> 1; }

    /// The type a pointer, qualifier, typedef or array is built on, or null.
    static llvm::DIType *base_of(const llvm::DIType *t) {
        if (const auto *d = llvm::dyn_cast_or_null<llvm::DIDerivedType>(t)) {
            return d->getBaseType();
        }

        if (const auto *c = llvm::dyn_cast_or_null<llvm::DICompositeType>(t)) {
            return c->getBaseType();
        }

        return nullptr;
    }

    /// The type that encloses `t` (a member typedef's record), or null.
    static llvm::DICompositeType *owner_of(const llvm::DIType *t) {
        return t != nullptr ? llvm::dyn_cast_or_null<llvm::DICompositeType>(t->getScope()) : nullptr;
    }

    /// The element count of a one-dimensional array with a constant extent, or -1.
    static int64_t array_count(const llvm::DIType *t) {
        const auto *c = llvm::dyn_cast_or_null<llvm::DICompositeType>(t);
        if (c == nullptr || c->getTag() != llvm::dwarf::DW_TAG_array_type || c->getElements().size() != 1) {
            return -1;
        }

        const auto *sr = llvm::dyn_cast_or_null<llvm::DISubrange>(c->getElements()[0]);
        if (sr == nullptr) {
            return -1;
        }

        if (auto *ci = llvm::dyn_cast_if_present<llvm::ConstantInt *>(sr->getCount())) {
            return ci->getSExtValue();
        }

        return -1;
    }

    /// The members of `t` that carry a name: fields, static members, enumerators.
    size_t member_count(const llvm::DICompositeType *t) const { return t->getElements().size(); }
    llvm::DINode *member(const llvm::DICompositeType *t, size_t i) const { return t->getElements()[i]; }

    // Edits.

    /// Names `t`, a record or enumeration a Kairo file declares, `name`,
    /// and drops its template parameters: the name says the arguments.
    /// `whole` says `name` is the type's whole path (`left::Circle`,
    /// `Shape::Rect`): the type then stands in no namespace and no record,
    /// or a debugger that qualifies a type by its scopes would say the
    /// path twice, and one that reads no scopes in this unit's language
    /// would say none of it.
    void rename_composite(llvm::DICompositeType *t, llvm::StringRef name, bool whole) {
        t->replaceOperandWith(2, llvm::MDString::get(_ctx, name));
        if (t->getRawTemplateParams() != nullptr) {
            t->replaceTemplateParams(llvm::DITemplateParameterArray());
        }

        if (whole && t->getRawScope() != nullptr) {
            t->replaceOperandWith(1, nullptr);
        }

        _renamed.insert(t);
        _changed = true;
    }

    /// The Kairo spelling of base type `t`: a typedef named `name`, which
    /// is what a debugger that prints base types by their encoding shows.
    /// It stands over a twin of `t` named `name` too, except for a UTF
    /// character type, whose C name is how a debugger picks its decoding.
    void rename_basic(llvm::DIBasicType *t, llvm::StringRef name) {
        if (t->getName() == name) {
            return;
        }

        llvm::DIBuilder b(_m, false, _cu);
        llvm::DIType *base = t;
        if (t->getEncoding() != llvm::dwarf::DW_ATE_UTF) {
            base = b.createBasicType(name, t->getSizeInBits(), t->getEncoding());
        }

        _view[t] = b.createTypedef(base, name, nullptr, 0, nullptr);
    }

    /// The Kairo spelling of `t`, a pointer or array type: a typedef named
    /// `name` over it, used wherever a Kairo declaration is typed `t`.
    void alias(llvm::DIType *t, llvm::StringRef name) { _alias[t] = name.str(); }

    /// Names function `s` `name`. Its linkage name goes: the debuggers
    /// print a linkage name, demangled as C++, in place of the name.
    void rename_subprogram(llvm::DISubprogram *s, llvm::StringRef name) {
        s->replaceOperandWith(2, llvm::MDString::get(_ctx, name));
        if (s->getRawLinkageName() != nullptr) {
            s->replaceLinkageName(nullptr);
        }

        _named.insert(s);
        _changed = true;
    }

    /// The type `v` is declared with.
    static llvm::DIType *type_of(const llvm::DIVariable *v) { return v->getType(); }

    /// Types `v` as `t`: a local kept in a storage wrapper is shown as the
    /// object the wrapper holds at its start.
    void retype(llvm::DIVariable *v, llvm::DIType *t) {
        v->replaceOperandWith(3, t);
        _note_shaped(t);
        _changed = true;
    }

    /// Renames a variable, member or enumerator in place.
    void rename_node(llvm::DINode *n, llvm::StringRef name) {
        llvm::MDString *s = llvm::MDString::get(_ctx, name);
        if (llvm::isa<llvm::DIType>(n)) {
            n->replaceOperandWith(2, s);
        } else if (llvm::isa<llvm::DIVariable>(n)) {
            n->replaceOperandWith(1, s);
        } else if (llvm::isa<llvm::DIEnumerator>(n)) {
            n->replaceOperandWith(0, s);
        } else {
            return;
        }

        _changed = true;
    }

    /// Points everything a Kairo file declares at the Kairo spelling of
    /// its type, and makes each renamed function a plain function: no
    /// declaration inside its record (a definition takes its name from
    /// one), no template parameters, and its file as its scope, since its
    /// name is its whole path. True when the module changed.
    bool apply() {
        for (llvm::DICompositeType *t : _composites) {
            _members(t);
        }

        for (llvm::DISubprogram *s : _subprograms) {
            if (_named.count(s) == 0) {
                continue;
            }

            if (auto *ty = s->getType()) {
                llvm::DIType *k = _kairo(ty);
                if (k != ty) {
                    // Not replaceType: a declaration's node is not distinct.
                    s->replaceOperandWith(TYPE_OP, k);
                }
            }

            if (s->getRawTemplateParams() != nullptr) {
                s->replaceOperandWith(9, nullptr);
            }

            if (!s->isDefinition()) {
                continue;
            }

            if (s->getDeclaration() != nullptr) {
                s->replaceDeclaration(nullptr);
            }

            if (s->getScope() != s->getFile()) {
                s->replaceOperandWith(1, s->getFile());
            }
        }

        for (llvm::DIVariable *v : _variables) {
            llvm::DIType *ty = v->getType();
            llvm::DIType *k = _kairo(ty);
            if (k != ty) {
                v->replaceOperandWith(3, k);
                _changed = true;
            }
        }

        return _changed;
    }

private:
    /// Operand slots LLVM gives no named setter for: a derived or array
    /// type's base (a subroutine type's list sits in the same slot), and a
    /// record's member list.
    static constexpr unsigned BASE_OP = 5;
    static constexpr unsigned ELEMENTS_OP = 6;
    /// A function's type.
    static constexpr unsigned TYPE_OP = 4;

    llvm::Module &_m;
    llvm::LLVMContext &_ctx;
    llvm::DICompileUnit *_cu = nullptr;
    bool _changed = false;
    ::std::vector<llvm::DICompositeType *> _composites;
    ::std::vector<llvm::DISubprogram *> _subprograms;
    ::std::vector<llvm::DIBasicType *> _basics;
    ::std::vector<llvm::DIType *> _shaped;
    ::std::vector<llvm::DILocalVariable *> _locals;
    ::std::vector<llvm::DIVariable *> _variables;
    llvm::DenseSet<const llvm::Metadata *> _seen;
    llvm::DenseSet<const llvm::DISubprogram *> _named;
    llvm::DenseSet<const llvm::DICompositeType *> _renamed;
    /// The compiler's own parameter names of a function, as note_param got them.
    llvm::DenseMap<const llvm::DISubprogram *, ::std::vector<::std::string>> _temp_params;
    llvm::DenseSet<const llvm::DIType *> _shaped_seen;
    /// A shared type -> its Kairo spelling (a second node), filled as asked.
    llvm::DenseMap<const llvm::DIType *, llvm::DIType *> _view;
    llvm::DenseMap<const llvm::DIType *, ::std::string> _alias;
    /// closure type -> its number in its function, shifted left once, bit 0 set for a loop body.
    llvm::DenseMap<const llvm::DICompositeType *, unsigned> _closures;

    static bool _tag(const llvm::DINode *n, unsigned tag) { return n != nullptr && n->getTag() == tag; }

    /// The pointer and array types under `t`, down to the first named
    /// type: what a typedef can spell.
    void _note_shaped(llvm::DIType *t) {
        while (t != nullptr && _shaped_seen.insert(t).second) {
            if (auto *d = llvm::dyn_cast<llvm::DIDerivedType>(t)) {
                if (d->getTag() == llvm::dwarf::DW_TAG_pointer_type) {
                    _shaped.push_back(t);
                }

                t = d->getBaseType();
                continue;
            }

            auto *c = llvm::dyn_cast<llvm::DICompositeType>(t);
            if (c != nullptr && c->getTag() == llvm::dwarf::DW_TAG_array_type) {
                _shaped.push_back(t);
                t = c->getBaseType();
                continue;
            }

            return;
        }
    }

    void _visit(const llvm::Metadata *md) {
        llvm::SmallVector<const llvm::MDNode *, 64> work;
        auto push = [&](const llvm::Metadata *x) {
            const auto *n = llvm::dyn_cast_or_null<llvm::MDNode>(x);
            if (n != nullptr && _seen.insert(n).second) {
                work.push_back(n);
            }
        };

        push(md);
        while (!work.empty()) {
            const llvm::MDNode *n = work.pop_back_val();
            auto *mn = const_cast<llvm::MDNode *>(n);
            if (auto *b = llvm::dyn_cast<llvm::DIBasicType>(mn)) {
                _basics.push_back(b);
            } else if (auto *c = llvm::dyn_cast<llvm::DICompositeType>(mn)) {
                if (c->getTag() != llvm::dwarf::DW_TAG_array_type && is_kairo_file(c->getFile())) {
                    _composites.push_back(c);
                }
            } else if (auto *s = llvm::dyn_cast<llvm::DISubprogram>(mn)) {
                if (is_kairo_file(s->getFile())) {
                    _subprograms.push_back(s);
                    if (auto *ty = s->getType()) {
                        for (llvm::DIType *e : ty->getTypeArray()) {
                            _note_shaped(e);
                        }
                    }
                }
            } else if (auto *v = llvm::dyn_cast<llvm::DIVariable>(mn)) {
                if (is_kairo_local(v->getFile(), v->getScope())) {
                    _variables.push_back(v);
                    _note_shaped(v->getType());
                    if (auto *l = llvm::dyn_cast<llvm::DILocalVariable>(v)) {
                        _locals.push_back(l);
                    }
                }
            } else if (auto *d = llvm::dyn_cast<llvm::DIDerivedType>(mn)) {
                if (is_kairo_file(d->getFile())
                    && (d->getTag() == llvm::dwarf::DW_TAG_member || d->getTag() == llvm::dwarf::DW_TAG_inheritance)) {
                    _note_shaped(d->getBaseType());
                }
            }

            for (const llvm::MDOperand &op : n->operands()) {
                push(op.get());
            }
        }
    }

    void _collect() {
        for (llvm::DICompileUnit *cu : _m.debug_compile_units()) {
            if (_cu == nullptr) {
                _cu = cu;
            }

            _visit(cu);
        }

        if (_cu == nullptr) {
            return;
        }

        for (llvm::Function &f : _m) {
            _visit(f.getSubprogram());
            for (llvm::BasicBlock &bb : f) {
                for (llvm::Instruction &i : bb) {
                    _visit(i.getDebugLoc().getAsMDNode());
                    for (llvm::DbgRecord &r : i.getDbgRecordRange()) {
                        _visit(r.getDebugLoc().getAsMDNode());
                        if (auto *vr = llvm::dyn_cast<llvm::DbgVariableRecord>(&r)) {
                            _visit(vr->getVariable());
                        }
                    }
                }
            }
        }

        for (llvm::GlobalVariable &g : _m.globals()) {
            llvm::SmallVector<llvm::DIGlobalVariableExpression *, 2> es;
            g.getDebugInfo(es);
            for (llvm::DIGlobalVariableExpression *e : es) {
                _visit(e);
            }
        }
    }

    /// `n` with operand `i` replaced, as a node of its own: `n` may be
    /// shared with a C++ declaration.
    static llvm::MDNode *_with(llvm::MDNode *n, unsigned i, llvm::Metadata *x) {
        llvm::TempMDNode tmp = n->clone();
        tmp->replaceOperandWith(i, x);
        return llvm::MDNode::replaceWithUniqued(::std::move(tmp));
    }

    /// The Kairo spelling of `t`, built from the spellings of what it is made of.
    llvm::DIType *_kairo(llvm::DIType *t) {
        if (t == nullptr) {
            return t;
        }

        auto hit = _view.find(t);
        if (hit != _view.end()) {
            return hit->second;
        }

        llvm::DIType *out = t;
        if (auto *d = llvm::dyn_cast<llvm::DIDerivedType>(t)) {
            llvm::DIType *base = d->getBaseType();
            llvm::DIType *kb = _kairo(base);
            if (kb != base) {
                out = llvm::cast<llvm::DIType>(_with(d, BASE_OP, kb));
            }
        } else if (auto *c = llvm::dyn_cast<llvm::DICompositeType>(t)) {
            if (c->getTag() == llvm::dwarf::DW_TAG_array_type) {
                llvm::DIType *base = c->getBaseType();
                llvm::DIType *kb = _kairo(base);
                if (kb != base) {
                    out = llvm::cast<llvm::DIType>(_with(c, BASE_OP, kb));
                }
            }
        } else if (auto *st = llvm::dyn_cast<llvm::DISubroutineType>(t)) {
            llvm::SmallVector<llvm::Metadata *, 8> tys;
            bool differs = false;
            for (llvm::DIType *e : st->getTypeArray()) {
                llvm::DIType *k = _kairo(e);
                differs = differs || k != e;
                tys.push_back(k);
            }

            if (differs) {
                out = llvm::cast<llvm::DIType>(_with(st, BASE_OP, llvm::MDTuple::get(_ctx, tys)));
            }
        }

        auto al = _alias.find(t);
        if (al != _alias.end()) {
            llvm::DIBuilder b(_m, false, _cu);
            out = b.createTypedef(out, al->second, nullptr, 0, nullptr);
        }

        _view[t] = out;
        return out;
    }

    /// `t`'s members, and an enumeration's underlying type, typed in
    /// Kairo. A renamed record lists no member
    /// function: a renamed function carries its full path and stands
    /// alone, and one that was not renamed is the backend's.
    void _members(llvm::DICompositeType *t) {
        // An enumeration's underlying type.
        if (t->getTag() == llvm::dwarf::DW_TAG_enumeration_type) {
            llvm::DIType *base = t->getBaseType();
            llvm::DIType *kb = _kairo(base);
            if (kb != base) {
                t->replaceOperandWith(BASE_OP, kb);
                _changed = true;
            }
        }

        llvm::DINodeArray els = t->getElements();
        if (els.size() == 0) {
            return;
        }

        llvm::SmallVector<llvm::Metadata *, 16> keep;
        bool differs = false;
        for (llvm::DINode *e : els) {
            if (auto *s = llvm::dyn_cast_or_null<llvm::DISubprogram>(e)) {
                if (_named.count(s) != 0 || _renamed.count(t) != 0) {
                    differs = true;
                    continue;
                }
            }

            if (auto *d = llvm::dyn_cast_or_null<llvm::DIDerivedType>(e)) {
                llvm::DIType *base = d->getBaseType();
                llvm::DIType *kb = _kairo(base);
                if (kb != base) {
                    d->replaceOperandWith(BASE_OP, kb);
                    _changed = true;
                }
            }

            keep.push_back(e);
        }

        if (differs) {
            t->replaceOperandWith(ELEMENTS_OP, llvm::MDTuple::get(_ctx, keep));
            _changed = true;
        }
    }
};

} // namespace kairo::dbg
