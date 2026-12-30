int lib_at(unsigned long i);

int main(int argc, char **argv) {
    (void)argv;
    return lib_at(argc == 1 ? 5 : 0) - 1;
}
