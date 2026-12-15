// main.cpp: every block crosses once, made by `@cxx::new` and freed by C++'s
// delete or the other way round. `live` sums size and alignment, so it is 0
// again only when each block went back as it was made.
#include "rec.k"
#include <cstdio>

static void show(const char* what) {
    std::printf("%s allocs=%d frees=%d live=%lld dtors=%d\n", what, rec::n_allocs(), rec::n_frees(),
                static_cast<long long>(rec::n_live()), rec::n_dtors());
}

int main() {
    show("start");

    rec::Plain* p = rec::new_plain();
    std::printf("plain %d allocs=%d\n", p->get(), rec::n_allocs());
    delete p;
    show("plain");
    rec::delete_plain(new rec::Plain());
    show("plain-back");
    rec::delete_const_plain(new rec::Plain());
    show("plain-const");
    rec::delete_plain(nullptr);
    show("plain-null");

    p = rec::new_plains(3);
    std::printf("plains %d %d %d\n", p[0].get(), p[1].get(), p[2].get());
    delete[] p;
    show("plains");
    rec::delete_plains(new rec::Plain[3]);
    show("plains-back");

    delete[] rec::new_tracked(3);
    show("tracked");
    rec::delete_tracked(new rec::Tracked[2]);
    show("tracked-back");

    delete rec::new_pair();
    rec::delete_pair(new rec::Pair());
    show("struct");

    delete rec::new_wide();
    rec::delete_wide(new rec::Wide());
    delete[] rec::new_wides(2);
    rec::delete_wides(new rec::Wide[2]);
    show("over-aligned");

    rec::delete_shape(new rec::Shape(rec::circle(2)));
    show("enum");

    auto* b = rec::new_box();
    std::printf("box %lld\n", static_cast<long long>(b->get()));
    delete b;
    rec::delete_box(new rec::Box<std::int64_t>(1));
    show("generic");

    auto* d = rec::new_based();
    std::printf("based %d\n", d->t);
    delete d;
    rec::delete_based(new rec::Based());
    show("cxx-base");

    auto* h = rec::Hidden::many(2);
    std::printf("hidden %d\n", h[1].get());
    delete[] h;
    delete rec::Hidden::one();
    show("hidden");

    delete rec::new_inner();
    rec::delete_inner(new rec::Outer::Inner());
    show("nested");

    delete rec::generic_plain();
    delete[] rec::generic_plains(2);
    rec::generic_delete_plain(rec::new_plain());
    rec::generic_delete_plain(new rec::Plain());
    rec::generic_delete_plains(new rec::Plain[2]);
    rec::generic_delete_box(rec::new_box());
    show("generic-body");

    Gadget* g = rec::new_gadget();
    std::printf("gadget %d\n", g->v);
    delete g;
    rec::delete_gadget(new Gadget());
    delete[] rec::generic_gadgets(2);
    rec::generic_delete_gadget(new Gadget());
    show("cxx-type");
    return 0;
}
