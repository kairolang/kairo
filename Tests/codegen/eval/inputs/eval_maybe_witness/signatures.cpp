#if defined(WRITTEN_HEADER)
#include "signatures.hh"
#else
#include "signatures.k"
#endif

struct Src {
    signatures::Log log() const { return signatures::Log(5); }
    int eat(signatures::Log a) const { return a.n; }
    static signatures::Log make(int n) { return signatures::Log(n); }
    template <class U> signatures::Log tag(U, signatures::Log b) const { return b; }
    template <class U> int back(int n, signatures::Two<U>) const { return n; }
};

struct Lump {
    int            n = 0;
    constexpr Lump plus(Lump a) const { return {n + a.n}; }
    constexpr int  count() const { return n; }
};

// Self is the template's own parameter, so the member is constexpr in C++20 too
static_assert(signatures::twice<Lump>(Lump{3}) == 6);
#if __cplusplus >= 202302L && !defined(WRITTEN_HEADER)
static_assert(signatures::twice<signatures::Mass>(signatures::Mass{4}) == 8);
#endif

int main() {
    // A C++ call deduces the requirement's type parameter from the argument
    signatures::Unit u{1};
    int back = signatures::Logged_witness<signatures::Unit>::back(&u, 1, signatures::Two<int>{1, 2});
    if (back != 2) {
        return 2;
    }

    return signatures::check() + (signatures::logs<Src>(Src{}) == 14 ? 0 : 1);
}
