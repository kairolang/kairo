#include "../cxx_caller.k"

int use(int n) {
    return cxx_caller::c_pair(n).b + cxx_caller::c_plain(n).b + cxx_caller::k_pair(n).b;
}

int main() {
    return use(4) == 5 + 6 + 5 ? 0 : 1;
}
