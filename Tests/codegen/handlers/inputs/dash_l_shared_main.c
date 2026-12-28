#include <stdlib.h>

int shared_at(size_t i);
#ifdef CHECKS
int twice(int x);
#endif

int main(int argc, char **argv) {
#ifdef CHECKS
    if (argc > 1)
        return twice(atoi(argv[1]));
#endif
    (void)argv;
    return shared_at(argc == 1 ? 5 : 0);
}
