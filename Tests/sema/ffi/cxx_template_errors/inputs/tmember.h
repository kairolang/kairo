template <class T> struct Q {
    Q();
    ~Q();
    int f();
    static int s();
};

namespace tns {
template <class T> int tf(T x);
}
