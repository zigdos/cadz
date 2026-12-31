#include <dirent.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "zdos.h"
#include "zdos_zwin.h"

ZDOS_PROGRAM_FLAGS(ZDOS_PROGRAM_GUI | ZDOS_PROGRAM_DPI_AWARE);

typedef struct {
    int w, h, screen_w, screen_h;
    unsigned dpi;
    uint32_t *px;
} cz_window;
static zwin_client client;
static zwin_window window;
static int screen[2];
static bool opened;

static void show(cz_window *o) {
    *o = (cz_window){window.width, window.height, screen[0], screen[1], window.dpi, window.pixels};
}
bool cz_open(const char *title, int w, int h, cz_window *o) {
    if (!zwin_connect(&client)) return false;
    zwin_reply r;
    if (zwin_info(&client, &r)) {
        int k = r.dpi ? (int)r.dpi : 96;
        screen[0] = r.work[2] - r.work[0];
        screen[1] = r.work[3] - r.work[1];
        w = w * k / 96, h = h * k / 96;
        if (w > screen[0] - 24) w = screen[0] - 24;
        if (h > screen[1] - 56) h = screen[1] - 56;
    }
    if (!zwin_create(&client, &window, title, -1, -1, w, h, 0)) {
        zwin_disconnect(&client);
        return false;
    }
    show(o);
    return opened = true;
}
void cz_close(void) {
    opened = false;
    zwin_destroy(&client, &window);
    zwin_disconnect(&client);
}
bool cz_refresh(cz_window *o) {
    bool ok = zwin_refresh(&client, &window);
    if (ok) show(o);
    return ok;
}
void cz_title(const char *t) { zwin_set_title(&client, &window, t); }
void cz_present(void) { zwin_present(&client, &window, 0, 0, window.width, window.height); }
bool cz_event(zwin_event *e) { return zwin_next_event(&client, e); }
void cz_wait(uint32_t ms) {
    if (opened) zwin_wait(&client, ms);
    else usleep(ms * 1000);
}

uint64_t cz_millis(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
void *cz_read(const char *name, size_t *size) {
    FILE *f = fopen(name, "rb");
    if (!f) return NULL;
    char *all = NULL;
    size_t n = 0, room = 0;
    for (;;) {
        if (n == room) {
            char *more = realloc(all, room = room ? room * 2 : 1 << 16);
            if (!more) break;
            all = more;
        }
        size_t k = fread(all + n, 1, room - n, f);
        if (!k) {
            fclose(f);
            *size = n;
            return all;
        }
        n += k;
    }
    free(all);
    fclose(f);
    return NULL;
}
bool cz_write(const char *name, const void *p, size_t n) {
    FILE *f = fopen(name, "wb");
    if (!f) return false;
    bool ok = fwrite(p, 1, n, f) == n;
    return fclose(f) == 0 && ok;
}
bool cz_replace(const char *name, const void *p, size_t n) {
    char next[1100];
    snprintf(next, sizeof next, "%s.new", name);
    if (!cz_write(next, p, n)) {
        remove(next);
        return false;
    }
    if (rename(next, name) == 0) return true;
    remove(next);
    return false;
}
bool cz_remove(const char *name) { return remove(name) == 0; }
bool cz_own(char *b, size_t n) {
    const char *home = getenv("HOME");
    if (!home) return false;
    snprintf(b, n, "%s\\AppData", home);
    mkdir(b, 0700);
    snprintf(b, n, "%s\\AppData\\CADZ", home);
    mkdir(b, 0700);
    struct stat s;
    return stat(b, &s) == 0 && S_ISDIR(s.st_mode);
}
int cz_hold(const char *name) {
    int f = open(name, O_RDWR | O_CREAT, 0600);
    if (f >= 0 && flock(f, LOCK_EX | LOCK_NB)) {
        close(f);
        return -1;
    }
    return f;
}
void cz_let_go(int f) { close(f); }
int cz_kind(const char *name) {
    struct stat s;
    return stat(name, &s) ? 0 : S_ISDIR(s.st_mode) ? 2 : 1;
}
void cz_list(void *to, void (*add)(void *, const char *, bool, uint64_t)) {
    DIR *d = opendir(".");
    if (!d) return;
    for (struct dirent *e; (e = readdir(d));) {
        struct stat s;
        if (strcmp(e->d_name, ".") && !stat(e->d_name, &s)) add(to, e->d_name, S_ISDIR(s.st_mode), s.st_size);
    }
    closedir(d);
}
bool cz_folder(char *b, size_t n) { return getcwd(b, n) != NULL; }
bool cz_goto(const char *name) { return chdir(name) == 0; }
int cz_cores(void) { return (int)sysconf(_SC_NPROCESSORS_ONLN); }

bool cz_thread(void *(*f)(void *), void *arg, size_t stack, bool wait) {
    pthread_t t;
    pthread_attr_t a;
    pthread_attr_init(&a);
    pthread_attr_setstacksize(&a, stack);
    if (pthread_create(&t, &a, f, arg)) return false;
    return wait ? pthread_join(t, NULL) == 0 : pthread_detach(t) == 0;
}
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t work = PTHREAD_COND_INITIALIZER, done = PTHREAD_COND_INITIALIZER;
void cz_lock(void) { pthread_mutex_lock(&lock); }
void cz_unlock(void) { pthread_mutex_unlock(&lock); }
void cz_sleep_on(int which) { pthread_cond_wait(which ? &done : &work, &lock); }
void cz_rouse(int which) { pthread_cond_broadcast(which ? &done : &work); }
void cz_say(const char *p, size_t n, bool problem) {
    FILE *f = problem ? stderr : stdout;
    fwrite(p, 1, n, f);
    fflush(f);
}
