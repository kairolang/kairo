// tables no code names: retain keeps one in a link that drops what is unused
__attribute__((used)) const unsigned table_dropped[2] = {1, 2};
__attribute__((used, retain)) const unsigned table_kept[2] = {3, 4};
