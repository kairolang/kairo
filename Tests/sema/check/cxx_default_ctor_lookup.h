#pragma once
#include <string>

// no default: the only constructor is a template that needs an argument
struct TmplOnly {
    int n;
    template <class U> TmplOnly(U) : n(1) {}
};

// no default: the implicit one is deleted, a reference member has no value.
// clang warns that nothing initializes `r`, which is the point here.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wuninitialized"
class RefPriv {
    int& r;

public:
    int get() const { return r; }
};
#pragma clang diagnostic pop

struct NeedsArg {
    explicit NeedsArg(int) {}
};

// no default: the implicit one is deleted, a member has no default
class NoDefPriv {
    NeedsArg m;

public:
    int get() const { return 1; }
};

// no default: the default constructor is not public
struct PrivDef {
    int n;
    PrivDef(int v) : n(v) {}

private:
    PrivDef() : n(0) {}
};

// has a default: the implicit one builds every member
struct Fine {
    int x;
};

// has a default: a constructor template whose argument has a default
struct DefaultedTmpl {
    int n;
    template <class U = int> DefaultedTmpl(U = 0) : n(2) {}
};

// has a default: a variadic constructor template takes no arguments
struct Variadic {
    int n = 3;
    template <class... A> Variadic(A&&...) {}
};

// has a default: the implicit one, members with defaults of their own
class ImplicitOk {
    std::string s;
    int k = 4;

public:
    int get() const { return k; }
};
