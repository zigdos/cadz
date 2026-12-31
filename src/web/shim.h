#pragma once
#include <fcntl.h>
#include <pthread.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <time.h>
#ifdef __cplusplus
extern "C" {
#endif
#define CLOCK_THREAD_CPUTIME_ID CLOCK_MONOTONIC
#define F_RDLCK 0
#define F_WRLCK 1
#define F_UNLCK 2
#define F_GETLK 5
#define F_SETLK 6
#define F_SETLKW 7
mode_t umask(mode_t);
char *mkdtemp(char *);
int mkstemp(char *);
uid_t getuid(void);
extern long timezone;
#ifdef __cplusplus
}
#endif
