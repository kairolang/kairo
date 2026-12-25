#include "dash_l_shared.hh"
#include <cstdlib>

extern "C" int twice(int x);

int main(int argc, char **argv) {
    switch (std::atoi(argv[1])) {
    case 0:
        return dash_l_shared::shared_at(5);
    case 1:
        return dash_l_shared::at<int>(0, 9);
    default:
        return twice(5);
    }
}
