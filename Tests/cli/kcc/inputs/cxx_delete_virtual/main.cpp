// main.cpp: C++ deletes Kairo objects whose class has a virtual destructor;
// every block must go back to poly.k's Counting, the allocator it came from.
#include "poly.k"
#include <cstdint>
#include <cstdio>

static void show(const char* what) {
    std::printf("%s allocs=%d frees=%d size=%zu dtors=%d\n", what, poly::n_allocs(), poly::n_frees(),
                static_cast<std::size_t>(poly::size_seen()), poly::n_dtors());
}

struct CxxDerived : poly::Derived {
    long extra = 5;
};

int main() {
    show("start");

    poly::Base* b = new poly::Derived();
    show("new-derived");
    delete b;
    show("delete-through-base");

    poly::Derived* d = new poly::Derived();
    delete d;
    show("delete-derived");

    poly::Base* l = new poly::Leaf();
    delete l;
    show("delete-leaf");

    auto* h = new poly::Holder<std::int64_t>(7);
    std::printf("holder %lld\n", static_cast<long long>(poly::holder_get(h)));
    poly::Base* hb = h;
    delete hb;
    show("delete-holder");

    poly::Base* k = poly::make_derived();
    show("kairo-made");
    delete k;
    show("delete-kairo-made");

    poly::Base* x = poly::cxx_new_derived();
    show("cxx-new-in-kairo");
    delete x;
    show("delete-cxx-new-in-kairo");

    poly::Base* c = new CxxDerived();
    delete c;
    show("delete-cxx-derived");

    auto* p = new poly::Plain();
    delete p;
    show("delete-plain");
    return 0;
}
