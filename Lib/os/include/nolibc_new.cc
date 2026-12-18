/* --- The Kairo Project ------------------- Lib/os/include/nolibc_new.cc --- *
 *
 *   The C++ runtime of a target whose os layer stands in for a C library
 *   (UEFI, x86 with no OS) and has no libc++abi: the allocation functions
 *   over the runtime's heap (nolibc_rt.c), and the class type_info objects
 *   with __dynamic_cast, so a class with a virtual method links and a
 *   checked downcast works. A coroutine frame is allocated with the nothrow
 *   form. The plain form cannot report a failure without exceptions, so it
 *   crashes.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <new>
#include <stdlib.h>

extern "C" [[noreturn]] void kairo_rt_crash(const unsigned char *msg, size_t len) noexcept;

static void *os_nolibc_new(size_t size) {
    void *p = malloc(size ? size : 1);
    if (!p) {
        static const char msg[] = "kairo: out of memory";
        kairo_rt_crash(reinterpret_cast<const unsigned char *>(msg), sizeof msg - 1);
    }
    return p;
}

void *operator new(std::size_t size) { return os_nolibc_new(size); }
void *operator new[](std::size_t size) { return os_nolibc_new(size); }
void *operator new(std::size_t size, const std::nothrow_t &) noexcept { return malloc(size ? size : 1); }
void *operator new[](std::size_t size, const std::nothrow_t &) noexcept { return malloc(size ? size : 1); }
void  operator delete(void *p) noexcept { free(p); }
void  operator delete[](void *p) noexcept { free(p); }
void  operator delete(void *p, std::size_t) noexcept { free(p); }
void  operator delete[](void *p, std::size_t) noexcept { free(p); }

/* --- RTTI -----------------------------------------------------------------
 * The type_info objects clang emits for a polymorphic class name the vtables
 * of these classes (Itanium C++ ABI 2.9.5), and a downcast calls
 * __dynamic_cast. Pointer, function and fundamental type_info (typeid of a
 * non-class, catch) are not here: nothing on these targets throws. */

namespace std {
class type_info {
public:
    virtual ~type_info();
    const char *__type_name;
};
type_info::~type_info() {}
} // namespace std

namespace __cxxabiv1 {

class __class_type_info : public std::type_info {
public:
    ~__class_type_info() override;
    // The direct bases, which the dynamic_cast walk visits. offset_flags
    // is the ABI's: bit 0 virtual base, bit 1 public, the rest the offset
    // (a virtual base: the vtable offset of its offset).
    virtual unsigned kairo_bases() const { return 0; }
    virtual const __class_type_info *kairo_base(unsigned, long &) const { return nullptr; }
};
__class_type_info::~__class_type_info() {}

class __si_class_type_info : public __class_type_info {
public:
    ~__si_class_type_info() override;
    const __class_type_info *__base_type;
    unsigned kairo_bases() const override { return 1; }
    const __class_type_info *kairo_base(unsigned, long &flags) const override {
        flags = 2; // public, non-virtual, offset 0
        return __base_type;
    }
};
__si_class_type_info::~__si_class_type_info() {}

struct __base_class_type_info {
    const __class_type_info *__base_type;
    long __offset_flags;
};

class __vmi_class_type_info : public __class_type_info {
public:
    ~__vmi_class_type_info() override;
    unsigned int __flags;
    unsigned int __base_count;
    __base_class_type_info __base_info[1];
    unsigned kairo_bases() const override { return __base_count; }
    const __class_type_info *kairo_base(unsigned i, long &flags) const override {
        flags = (&__base_info[0])[i].__offset_flags;
        return (&__base_info[0])[i].__base_type;
    }
};
__vmi_class_type_info::~__vmi_class_type_info() {}

// Two type_info of one type can differ in address (a type reached from two
// objects the linker did not merge): compare the names, except a local
// type's, which start with '*' and are unique by address.
static bool same_type(const std::type_info *a, const std::type_info *b) {
    if (a == b) return true;
    const char *x = a->__type_name, *y = b->__type_name;
    if (x == y) return true;
    if (x[0] == '*' || y[0] == '*') return false;
    while (*x && *x == *y) {
        ++x;
        ++y;
    }
    return *x == *y;
}

static const char *base_at(const char *obj, long flags) {
    long off = flags >> 8;
    if (flags & 1) off = *reinterpret_cast<const __PTRDIFF_TYPE__ *>(*reinterpret_cast<const char *const *>(obj) + off);
    return obj + off;
}

// Whether (ti, obj) is, or has through public bases only, the subobject of
// type s at sp.
static bool public_path(const __class_type_info *ti, const char *obj, const __class_type_info *s, const char *sp) {
    if (obj == sp && same_type(ti, s)) return true;
    for (unsigned i = 0, n = ti->kairo_bases(); i < n; ++i) {
        long fl;
        const __class_type_info *b = ti->kairo_base(i, fl);
        if ((fl & 2) && public_path(b, base_at(obj, fl), s, sp)) return true;
    }
    return false;
}

// One subobject of the target type inside the most derived object.
struct Hit {
    const char *p;
    bool pub;     // every base on the way from the most derived object is public
    bool has_src; // the source subobject is its public base
};

// shortcut: 32 distinct subobjects of the target type, past that the cast is null; raise when a real hierarchy needs more.
struct Search {
    const __class_type_info *dst, *src;
    const char *src_ptr;
    Hit hit[32];
    unsigned n;
    bool over;
};

static void collect(Search &s, const __class_type_info *ti, const char *obj, bool pub) {
    if (same_type(ti, s.dst)) {
        unsigned i = 0;
        while (i < s.n && s.hit[i].p != obj) ++i;
        if (i < s.n) {
            s.hit[i].pub |= pub; // a virtual base reached by a second path
        } else if (s.n == 32) {
            s.over = true;
        } else {
            s.hit[s.n++] = {obj, pub, public_path(ti, obj, s.src, s.src_ptr)};
        }
    }
    for (unsigned i = 0, n = ti->kairo_bases(); i < n; ++i) {
        long fl;
        const __class_type_info *b = ti->kairo_base(i, fl);
        collect(s, b, base_at(obj, fl), pub && (fl & 2));
    }
}

} // namespace __cxxabiv1

// [expr.dynamic.cast]: the one dst object that has the source as a public
// base, else the unique public dst base of the most derived object when the
// source is a public base of it. The ABI's hint is not used.
extern "C" void *__dynamic_cast(const void *src_ptr, const __cxxabiv1::__class_type_info *src,
                                const __cxxabiv1::__class_type_info *dst, __PTRDIFF_TYPE__) {
    using namespace __cxxabiv1;
    if (!src_ptr) return nullptr;
    const char *vt = *static_cast<const char *const *>(src_ptr);
    const char *dyn_ptr = static_cast<const char *>(src_ptr) + reinterpret_cast<const __PTRDIFF_TYPE__ *>(vt)[-2];
    const __class_type_info *dyn = reinterpret_cast<const __class_type_info *const *>(vt)[-1];
    if (!dyn) return nullptr; // built with -fno-rtti
    Search s{dst, src, static_cast<const char *>(src_ptr), {}, 0, false};
    collect(s, dyn, dyn_ptr, true);
    if (s.over) return nullptr;
    const char *found = nullptr;
    unsigned holders = 0;
    for (unsigned i = 0; i < s.n; ++i)
        if (s.hit[i].has_src) {
            found = s.hit[i].p;
            ++holders;
        }
    if (holders == 1) return const_cast<char *>(found);
    if (s.n == 1 && s.hit[0].pub && public_path(dyn, dyn_ptr, src, static_cast<const char *>(src_ptr)))
        return const_cast<char *>(s.hit[0].p);
    return nullptr;
}
