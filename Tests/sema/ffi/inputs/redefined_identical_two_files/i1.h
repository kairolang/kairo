struct Base { int a; };
inline int twice(int x) { return 2 * x; }
template <class T> struct Box { T v; };
int declared_only(int);
enum Color { Red, Green };
enum class Mode { On, Off };
static inline int helper(int x) { return x; }
const int K = 1;
namespace { struct A { int a; }; }
