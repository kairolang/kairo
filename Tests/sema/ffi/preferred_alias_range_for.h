#include <string>
#include <vector>

inline int sum(const std::vector<int> &v) {
    int t = 0;
    for (int x : v) { t += x; }
    return t;
}
