#include "forms.k"

struct V {
    int         n = 0;
    constexpr V operator+(const V &o) const { return {n + o.n}; }
    constexpr bool operator==(const V &) const = default;
    constexpr V    twice() const { return {n * 2}; }
    static constexpr int unit() { return 42; }
    template <class U>
    constexpr U pick(U a, U) const { return a; }
};

#if !defined(NOT_EVAL)
// A C++ class: an operator, a named method, a generic one and a static one
static_assert(forms::all<V>(V{1}, V{2}) == V{3});
static_assert(forms::all<V>(V{2}, V{2}) == V{4});
static_assert(forms::unit<V>() == 42);

// The operators of a builtin type
static_assert(forms::top<int>(1, 2) == 3);
static_assert(forms::top<int>(7, 2) == 4);
static_assert(forms::top<long>(1L, 2L) == 3);
static_assert(forms::top<__int128>(7, 2) == 4);

// A Kairo class's own method, an extension of a struct and of a builtin type
static_assert(forms::weigh<forms::Own>(forms::Own{1}) == 1);
static_assert(forms::weigh<forms::Ext>(forms::Ext{1}) == 10);
static_assert(forms::weigh<int>(3) == 4);

// An extension of a generic type, declared to conform
static_assert(forms::weigh<forms::Box<int>>(forms::Box<int>{1}) == 5);
#else
// The requirement is not eval, so its member is not constexpr, though the
// method it calls is
static constexpr forms::Own own{1};
static_assert(own.noise() == 1);
static_assert(forms::Loud_witness<forms::Own>::noise(&own) == 1);
#endif

int main() { return forms::keep() == 30 ? 0 : 1; }
