#include "ffi_define_foreign_friend.h"

int boom(int x) {
    if (x < 0) {
        throw x;
    }
    return x;
}

template <class F> static bool caught(F f) {
    try {
        (void)f();
    } catch (int) {
        return true;
    }
    return false;
}

int check() {
    lib::W w;
    static_assert(!noexcept(lib::plain(1)) && !noexcept(lib::maybe(1)) && !noexcept(lib::W::make(1)));
    static_assert(noexcept(lib::sure(1)) && noexcept(lib::W::hold(1)));
    if (!caught([] { return lib::plain(-1); })) return 1;
    if (!caught([] { return lib::item(Item{-1}); })) return 2;
    if (!caught([] { return lib::maybe(-1); })) return 3;
    if (!caught([&] { return w.get(-1); })) return 4;
    if (!caught([&] { return w + -1; })) return 5;
    if (!caught([] { return lib::W::make(-1); })) return 6;
    if (lib::plain(1) + lib::item(Item{2}) + lib::maybe(3) + w.get(4) + (w + 5) + lib::W::make(6) != 21) return 7;
    if (lib::sure(1) + w.keep(2) + lib::W::hold(3) != 6) return 8;
    return 0;
}

int abort_free() { return caught([] { return lib::sure(-1); }); }
int abort_member() { return caught([] { return lib::W().keep(-1); }); }
int abort_static() { return caught([] { return lib::W::hold(-1); }); }
