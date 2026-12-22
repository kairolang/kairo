// A C++ host reads and writes Kairo's one-byte `bool?`: the bytes are 0, 1 and
// 2 for null, and no `bool` is read where null is stored.
#include "flags.k"
#include <cstdio>
#include <cstring>
#include <utility>

using B = ::builtin::Null<bool>;
using BB = ::builtin::Null<B>;

static_assert(sizeof(B) == 1 && sizeof(BB) == 1 && sizeof(flags::Flags) == 2);
static_assert(sizeof(flags::Tri) == 1 && sizeof(flags::Opt<bool>) == 1);
static_assert(__is_trivially_copyable(B) && __is_standard_layout(B));

// Null and a value, built, copied and compared at compile time.
constexpr bool folded() {
    B n{}, t{true}, f{false};
    if (!n.is_null() || t.is_null() || f.is_null() || !t.__value() || f.__value()) return false;
    if (!(n == B{::builtin::null}) || n == f || t == f) return false;
    f = n;
    n = t;
    BB nn{}, ns{B{}};
    return f.is_null() && n.__value() && nn.is_null() && !ns.is_null() && ns.__value().is_null() && !(nn == ns);
}
static_assert(folded());

static unsigned raw(const void* p) {
    unsigned char c;
    std::memcpy(&c, p, 1);
    return c;
}

int main() {
    B n = flags::make(0), t = flags::make(1), f = flags::make(2);
    std::printf("bytes %u %u %u\n", raw(&n), raw(&t), raw(&f));
    BB a = flags::twice(3), b = flags::twice(0), c = flags::twice(2);
    std::printf("twice %u %u %u %d %d\n", raw(&a), raw(&b), raw(&c), a == b, b.__value().is_null());
    B arr[3] = {n, f, t};
    std::swap(arr[0], arr[2]);
    flags::put(&arr[1], ::builtin::null);
    std::printf("array %d %d %d\n", flags::code(arr[0]), flags::code(arr[1]), flags::code(arr[2]));
    flags::Flags s = flags::flags();
    s.a = false;
    std::printf("fields %d %d\n", flags::code(s.a), flags::code(s.b));
    bool& inner = s.a.__value();
    inner = true;
    std::printf("through %d\n", flags::code(s.a));
    flags::Opt<bool> o = flags::some();
    flags::Tri k = flags::known(false);
    std::printf("adt %u %u\n", raw(&o), raw(&k));
    return 0;
}
