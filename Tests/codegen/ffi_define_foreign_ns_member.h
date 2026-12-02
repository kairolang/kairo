#pragma once
// Members of a C++ struct inside a namespace, declared here and DEFINED in
// Kairo; C++ calls them.
namespace ns {
struct R {
    int v = 1;
    int x();
    static int twice(int a);
};
}
inline int from_cxx(ns::R &r) { return r.x() + ns::R::twice(3); }
