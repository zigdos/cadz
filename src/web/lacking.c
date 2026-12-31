#include "shim.h"
#include "pwd.h"
#include "sys/utsname.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/times.h>

// One thread: locks are always free, and no other thread starts
int pthread_create(pthread_t *t, const pthread_attr_t *a, void *(*f)(void *), void *x) { return EAGAIN; }
int pthread_join(pthread_t t, void **r) { return 0; }
int pthread_detach(pthread_t t) { return 0; }
pthread_t pthread_self(void) { return (pthread_t)1; }
int pthread_mutex_init(pthread_mutex_t *m, const pthread_mutexattr_t *a) { return 0; }
int pthread_mutex_destroy(pthread_mutex_t *m) { return 0; }
int pthread_mutex_lock(pthread_mutex_t *m) { return 0; }
int pthread_mutex_trylock(pthread_mutex_t *m) { return 0; }
int pthread_mutex_unlock(pthread_mutex_t *m) { return 0; }
int pthread_mutexattr_init(pthread_mutexattr_t *a) { return 0; }
int pthread_mutexattr_settype(pthread_mutexattr_t *a, int t) { return 0; }
int pthread_mutexattr_destroy(pthread_mutexattr_t *a) { return 0; }
int pthread_cond_init(pthread_cond_t *c, const pthread_condattr_t *a) { return 0; }
int pthread_cond_destroy(pthread_cond_t *c) { return 0; }
int pthread_cond_signal(pthread_cond_t *c) { return 0; }
int pthread_cond_broadcast(pthread_cond_t *c) { return 0; }
int pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m) { abort(); }
int pthread_cond_timedwait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *t) { return ETIMEDOUT; }
int __cxa_thread_atexit(void (*f)(void *), void *x, void *d) { return 0; }

long timezone;
uid_t getuid(void) { return 0; }
struct passwd *getpwuid(unsigned u) { return 0; }
struct passwd *getpwnam(const char *n) { return 0; }
struct hostent *gethostbyname(const char *n) { return 0; }
int gethostname(char *to, size_t n) {
    strlcpy(to, "web", n);
    return 0;
}
int uname(struct utsname *u) {
    memset(u, 0, sizeof *u);
    strcpy(u->sysname, "Web");
    return 0;
}
clock_t times(struct tms *t) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    memset(t, 0, sizeof *t);
    return t->tms_utime = now.tv_sec * 100 + now.tv_nsec / 10000000;
}
mode_t umask(mode_t m) { return 022; }
char *mkdtemp(char *n) { return errno = ENOSYS, (char *)0; }
int mkstemp(char *n) { return errno = ENOSYS, -1; }
