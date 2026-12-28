// The derived class's definition carries `using Base::name;` for every
// method name it shares with a base (InterfaceEmitter::_base_usings): Kairo
// merges a base's overloads with the derived class's, C++ would hide them,
// and the using-declaration makes C++'s overload set Kairo's. Not for a
// constructor, the destructor, or a name only one side has; through a
// generic base by its instance; once per base that answers the name.

class A {
    virtual fn k(self) -> i32 { return 1 }
    fn f(self, x: i32) -> i32 { return 1 }
    fn only_base(self) -> i32 { return 1 }
    fn A(self) { }
    virtual fn op finally(self) { }
}

class D derives A {
    override fn k(self) -> i32 { return 2 }
    fn f(self, x: f64) -> i32 { return 2 }
    fn only_derived(self) -> i32 { return 2 }
    fn D(self) { }
    override fn op finally(self) { }
}

class <T> G {
    fn g(self, t: T) -> i32 { return 1 }
}

class GD derives G<i32> {
    fn g(self, t: f64) -> i32 { return 2 }
}

class L { fn m(self) -> i32 { return 1 } }
class R { fn m(self) -> i32 { return 2 } }
class LR derives L, R {
    fn m(self) -> i32 { return 3 }
}

fn main() -> i32 {
    var d = D()
    var g = GD()
    var lr = LR()
    var i: i32 = 1
    return d.k() + d.f(i) + g.g(i) + lr.m()
}

// --- lit wiring -----------------------------------------------------------

// BEGIN-GENERATED-CHECKS(CXX) mode=cxx args=-finfer-purity focus=A,D,G,GD,L,R,LR dump=--print-ir-no-deps -- regenerate with Tests/gen_checks.py, do not hand-edit
// REQUIRES: clang
// RUN: rm -rf %t.cxx.d
// RUN: { %kairo %s -finfer-purity -c --cache-dir %t.cxx.d --print-ir-no-deps 2>/dev/null || true; } | %FileCheck %s --check-prefix=CXX
// CXX: // ============== CODEGEN C++: {{.*}}oop/base_using_ir.k ==============
// CXX: namespace std {
// CXX-NEXT:     template<class T, class ... A> constexpr T * __kairo_cx_construct_at(T * p, A && ... a) {
// CXX-NEXT:         return::new(static_cast<void *>(p)) T(static_cast<A &&>(a) ...);
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace std {
// CXX-NEXT:     enum class align_val_t: decltype(sizeof(0));
// CXX-NEXT:     struct nothrow_t;
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class A;
// CXX-NEXT:     class D;
// CXX-NEXT:     template<class T> class G;
// CXX-NEXT:     class GD;
// CXX-NEXT:     class L;
// CXX-NEXT:     class R;
// CXX-NEXT:     class LR;
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class A {
// CXX-NEXT:         public: __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, alignof(A)), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n, ::std::align_val_t a) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, alignof(A)), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n, ::std::align_val_t a, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)), void * p) noexcept {
// CXX-NEXT:             return p;
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1,(alignof(A)> 2 * sizeof(void *) ? alignof(A): 2 * sizeof(void *))), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n, ::std::align_val_t a) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1,(alignof(A)> 2 * sizeof(void *) ? alignof(A): 2 * sizeof(void *))), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n, ::std::align_val_t a, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)), void * p) noexcept {
// CXX-NEXT:             return p;
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete(void * p, decltype(sizeof(0)) n) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1, alignof(A));
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete(void * p, decltype(sizeof(0)) n, ::std::align_val_t a) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1, static_cast<decltype(sizeof(0))>(a));
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete[](void * p, decltype(sizeof(0)) n) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1,(alignof(A)> 2 * sizeof(void *) ? alignof(A): 2 * sizeof(void *)));
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete[](void * p, decltype(sizeof(0)) n, ::std::align_val_t a) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1, static_cast<decltype(sizeof(0))>(a));
// CXX-NEXT:         }
// CXX-NEXT:         private: public: virtual signed int k() noexcept;
// CXX-NEXT:         signed int f(signed int x) noexcept;
// CXX-NEXT:         signed int only_base() noexcept;
// CXX-NEXT:         A() noexcept;
// CXX-NEXT:         virtual ~A() noexcept;
// CXX-NEXT:         virtual const decltype(sizeof(0)) * __kairo_layout() const noexcept {
// CXX-NEXT:             static constexpr decltype(sizeof(0)) l[2] = {
// CXX-NEXT:                 sizeof(A), alignof(A)
// CXX-NEXT:             };
// CXX-NEXT:             return l;
// CXX-NEXT:         }
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class D: public::{{[A-Za-z0-9_]+}}::A {
// CXX-NEXT:         public: __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, alignof(D)), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n, ::std::align_val_t a) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, alignof(D)), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)) n, ::std::align_val_t a, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new(decltype(sizeof(0)), void * p) noexcept {
// CXX-NEXT:             return p;
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1,(alignof(D)> 2 * sizeof(void *) ? alignof(D): 2 * sizeof(void *))), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n, ::std::align_val_t a) {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), false);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1,(alignof(D)> 2 * sizeof(void *) ? alignof(D): 2 * sizeof(void *))), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)) n, ::std::align_val_t a, const::std::nothrow_t &) noexcept {
// CXX-NEXT:             return::__kairo_cxx_got( ::kairo_global_alloc(n ? n: 1, static_cast<decltype(sizeof(0))>(a)), true);
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void * operator new[](decltype(sizeof(0)), void * p) noexcept {
// CXX-NEXT:             return p;
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete(void * p, decltype(sizeof(0)) n) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1, alignof(D));
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete(void * p, decltype(sizeof(0)) n, ::std::align_val_t a) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1, static_cast<decltype(sizeof(0))>(a));
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete[](void * p, decltype(sizeof(0)) n) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1,(alignof(D)> 2 * sizeof(void *) ? alignof(D): 2 * sizeof(void *)));
// CXX-NEXT:         }
// CXX-NEXT:         __attribute((exclude_from_explicit_instantiation)) static void operator delete[](void * p, decltype(sizeof(0)) n, ::std::align_val_t a) noexcept {
// CXX-NEXT:             if(p)::kairo_global_free(static_cast<unsigned char *>(p), n ? n: 1, static_cast<decltype(sizeof(0))>(a));
// CXX-NEXT:         }
// CXX-NEXT:         private: public: virtual signed int k() noexcept override;
// CXX-NEXT:         signed int f(double x) noexcept;
// CXX-NEXT:         signed int only_derived() noexcept;
// CXX-NEXT:         D() noexcept;
// CXX-NEXT:         virtual ~D() noexcept override;
// CXX-NEXT:         using::{{[A-Za-z0-9_]+}}::A::k;
// CXX-NEXT:         using::{{[A-Za-z0-9_]+}}::A::f;
// CXX-NEXT:         virtual const decltype(sizeof(0)) * __kairo_layout() const noexcept override {
// CXX-NEXT:             static constexpr decltype(sizeof(0)) l[2] = {
// CXX-NEXT:                 sizeof(D), alignof(D)
// CXX-NEXT:             };
// CXX-NEXT:             return l;
// CXX-NEXT:         }
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     template<class T> class G {
// CXX-NEXT:         public: signed int g(T t) noexcept;
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: template<class T> inline constexpr bool __kairo_zst_mark< ::{{[A-Za-z0-9_]+}}::G<T>> = true;
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class GD: public::{{[A-Za-z0-9_]+}}::G<signed int> {
// CXX-NEXT:         public: __attribute((const)) signed int g(double t) noexcept;
// CXX-NEXT:         using::{{[A-Za-z0-9_]+}}::G<signed int>::g;
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class L {
// CXX-NEXT:         public: __attribute((const)) signed int m() noexcept;
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: template<> inline constexpr bool __kairo_zst_mark< ::{{[A-Za-z0-9_]+}}::L> = true;
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class R {
// CXX-NEXT:         public: __attribute((const)) signed int m() noexcept;
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: template<> inline constexpr bool __kairo_zst_mark< ::{{[A-Za-z0-9_]+}}::R> = true;
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     class LR: public::{{[A-Za-z0-9_]+}}::L, public::{{[A-Za-z0-9_]+}}::R {
// CXX-NEXT:         public: __attribute((const)) signed int m() noexcept;
// CXX-NEXT:         using::{{[A-Za-z0-9_]+}}::L::m;
// CXX-NEXT:         using::{{[A-Za-z0-9_]+}}::R::m;
// CXX-NEXT:     };
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int main() noexcept;
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int A::k() noexcept {
// CXX-NEXT:         return 1;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int A::f(signed int x) noexcept {
// CXX-NEXT:         return 1;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int A::only_base() noexcept {
// CXX-NEXT:         return 1;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     A::A() noexcept {
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     A::~A() noexcept {
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int D::k() noexcept {
// CXX-NEXT:         return 2;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int D::f(double x) noexcept {
// CXX-NEXT:         return 2;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int D::only_derived() noexcept {
// CXX-NEXT:         return 2;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     D::D() noexcept {
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     D::~D() noexcept {
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     template<class T> inline signed int G<T>::g(T t) noexcept {
// CXX-NEXT:         return 1;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     __attribute((const)) signed int GD::g(double t) noexcept {
// CXX-NEXT:         return 2;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     __attribute((const)) signed int L::m() noexcept {
// CXX-NEXT:         return 1;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     __attribute((const)) signed int R::m() noexcept {
// CXX-NEXT:         return 2;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     __attribute((const)) signed int LR::m() noexcept {
// CXX-NEXT:         return 3;
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: namespace {{[A-Za-z0-9_]+}} {
// CXX-NEXT:     signed int main() noexcept {
// CXX-NEXT:         ::{{[A-Za-z0-9_]+}}::D d = ::{{[A-Za-z0-9_]+}}::D();
// CXX-NEXT:         ::{{[A-Za-z0-9_]+}}::GD g = ::{{[A-Za-z0-9_]+}}::GD();
// CXX-NEXT:         ::{{[A-Za-z0-9_]+}}::LR lr = ::{{[A-Za-z0-9_]+}}::LR();
// CXX-NEXT:         signed int i = 1;
// CXX-NEXT:         return({
// CXX-NEXT:             signed int __kairo_ord2 =({
// CXX-NEXT:                 signed int __kairo_ord1 =({
// CXX-NEXT:                     signed int __kairo_ord0 = d.k();
// CXX-NEXT:                     static_cast<signed int>(static_cast<unsigned int>(__kairo_ord0) + static_cast<unsigned int>(d.f(i)));
// CXX-NEXT:                 }
// CXX-NEXT:                 );
// CXX-NEXT:                 static_cast<signed int>(static_cast<unsigned int>(__kairo_ord1) + static_cast<unsigned int>(g.g(i)));
// CXX-NEXT:             }
// CXX-NEXT:             );
// CXX-NEXT:             static_cast<signed int>(static_cast<unsigned int>(__kairo_ord2) + static_cast<unsigned int>(lr.m()));
// CXX-NEXT:         }
// CXX-NEXT:         );
// CXX-NEXT:     }
// CXX-NEXT: }
// CXX: int main() noexcept {
// CXX-NEXT:     return static_cast<int>( ::{{[A-Za-z0-9_]+}}::main());
// CXX-NEXT: }
// CXX: template class::{{[A-Za-z0-9_]+}}::G<signed int>;
// END-GENERATED-CHECKS(CXX)
