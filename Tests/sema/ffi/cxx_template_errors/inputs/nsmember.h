#pragma once
namespace ns {
struct R {
    int v = 1;
    template <class U> int mt(U u);
};
}
struct G {
    template <class U> int mt(U u);
};
