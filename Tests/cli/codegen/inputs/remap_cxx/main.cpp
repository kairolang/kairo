extern "C" const char *tag();
extern "C" int puts(const char *);
int main() { return puts(tag()) < 0; }
