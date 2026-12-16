// The C++ twins of layout_pack_shapes.k's records, under #pragma pack: the
// header's record and the twin agree on the size, the alignment and every
// field's offset.
#include "h/layout_pack_shapes.hh"
namespace k = layout_pack_shapes;
using u8 = unsigned char;
using u16 = unsigned short;
using u32 = unsigned int;
using u64 = unsigned long long;

#pragma pack(push, 2)
template<class T> struct Gen { u8 a; T b; u8 c; u64 d; };
struct Derived : k::Small { u8 a; u64 d; u32 e; };
struct More : k::Derived { u8 f; u64 g; };
struct VirtBase : k::Small { u8 a; u64 d; u16 s; u8 e; virtual u64 get() const; };
struct alignas(16) Wide { u8 a; u64 d; virtual u64 get() const; };
template<class T> struct GenVirt { u8 a; T b; u8 c; virtual u8 get() const; };
#pragma pack(pop)
#pragma pack(push, 4)
template<class T, class U> struct Two { u8 a; T b; U c; };
struct Both : k::Small, k::Mid { u8 a; u64 d; };
struct Virt { u8 a; u64 d; u16 s; virtual u64 get() const; };
#pragma pack(pop)
#pragma pack(push, 8)
template<class T> union Un { u8 a; T b; };
struct Sub : k::Poly { u8 a; u64 d; };
#pragma pack(pop)

#define SAME(K, C) static_assert(sizeof(K) == sizeof(C)); static_assert(alignof(K) == alignof(C))
#define AT(K, C, f) static_assert(__builtin_offsetof(K, f) == __builtin_offsetof(C, f))

template<class T> struct CheckGen {
    using K = k::Gen<T>; using C = Gen<T>;
    SAME(K, C); AT(K, C, a); AT(K, C, b); AT(K, C, c); AT(K, C, d);
    using V = k::GenVirt<T>; using W = GenVirt<T>;
    SAME(V, W); AT(V, W, a); AT(V, W, b); AT(V, W, c);
    using X = k::Two<T, u64>; using Y = Two<T, u64>;
    SAME(X, Y); AT(X, Y, b); AT(X, Y, c);
    using P = k::Two<u8, T>; using Q = Two<u8, T>;
    SAME(P, Q); AT(P, Q, b); AT(P, Q, c);
    using U = k::Un<T>; using R = Un<T>;
    SAME(U, R);
};
template struct CheckGen<u8>;
template struct CheckGen<u16>;
template struct CheckGen<u32>;
template struct CheckGen<u64>;
template struct CheckGen<double>;
template struct CheckGen<__int128>;
template struct CheckGen<u16[3]>;
template struct CheckGen<k::Mid>;

SAME(k::Derived, Derived); AT(k::Derived, Derived, a); AT(k::Derived, Derived, d); AT(k::Derived, Derived, e);
SAME(k::Both, Both); AT(k::Both, Both, a); AT(k::Both, Both, d);
SAME(k::More, More); AT(k::More, More, f); AT(k::More, More, g);
SAME(k::Virt, Virt); AT(k::Virt, Virt, a); AT(k::Virt, Virt, d); AT(k::Virt, Virt, s);
SAME(k::VirtBase, VirtBase); AT(k::VirtBase, VirtBase, a); AT(k::VirtBase, VirtBase, d); AT(k::VirtBase, VirtBase, s); AT(k::VirtBase, VirtBase, e);
SAME(k::Sub, Sub); AT(k::Sub, Sub, a); AT(k::Sub, Sub, d);
SAME(k::Wide, Wide); AT(k::Wide, Wide, a); AT(k::Wide, Wide, d);
