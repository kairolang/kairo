#include "words.k"
#include <cstdio>

int main() {
    std::string s = words::owned("there and");
    std::vector<int> v = words::listed(3);
    std::printf("%s, %d, %zu\n", s.c_str(), words::viewed(), v.size());
}
