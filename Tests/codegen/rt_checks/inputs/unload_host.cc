// Loads and unloads Kairo libraries while other threads look a panic site up.
// It leaves with _exit while the loader threads still run.
#include "libhost.hh"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <dlfcn.h>
#include <thread>
#include <unistd.h>

int main(int argc, char **argv) {
    std::atomic<long> loads{0}, reads{0}, bad{0};
    for (int i = 1; i < argc; ++i) {
        std::thread([&, i] {
            for (;;) {
                void *h = dlopen(argv[i], RTLD_NOW | RTLD_LOCAL);
                if (h) {
                    ++loads;
                    dlclose(h);
                } else {
                    ++bad;
                }
            }
        }).detach();
    }

    for (int i = 0; i < 4; ++i) {
        std::thread([&] {
            auto e = libhost::go(-2);
            for (;;) {
                auto s = ::builtin::site(e);
                if (!s.file) {
                    ++bad;
                }

                ++reads;
            }
        }).detach();
    }

    std::this_thread::sleep_for(std::chrono::seconds(5));
    std::printf("loads %s reads %s bad %ld\n", loads > 0 ? "yes" : "no", reads > 0 ? "yes" : "no", bad.load());
    std::fflush(stdout);
    _exit(0);
}
