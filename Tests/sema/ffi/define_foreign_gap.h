struct Probe {
    Probe();
    ~Probe();
    int f();
    int g();
    int h();
};

namespace ns {
template <class T> int tf(T x);
}

template <class T> struct Q {
    static int s();
};
