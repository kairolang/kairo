#pragma once
struct NoDef {
    int n;
    explicit NoDef(int v) : n(v) {}
};
struct CxxNumber { const int n; int x; };
struct CxxOuter { CxxNumber c; int z; };
struct CxxRow { const int n[2]; };
struct CxxDerived : CxxNumber { const bool b; };
template <class T> struct CxxBox { const T v; };
class CxxHidden { CxxHidden() = default; };
struct CxxHolds { const int n; CxxHidden h; };
struct CxxBound { const int n; int& r; };
