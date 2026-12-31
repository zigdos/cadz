#pragma once
struct passwd {
    char *pw_name, *pw_gecos;
};
#ifdef __cplusplus
extern "C" {
#endif
struct passwd *getpwuid(unsigned);
struct passwd *getpwnam(const char *);
#ifdef __cplusplus
}
#endif
