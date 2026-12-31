#pragma once
struct utsname {
    char sysname[8], nodename[8], release[8], version[8], machine[8];
};
#ifdef __cplusplus
extern "C"
#endif
int uname(struct utsname *);
