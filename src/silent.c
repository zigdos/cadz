void *bz_midi_open(const void *font, int font_size, const void *file, int size) { return 0; }
void bz_midi_restart(void *s) {}
void bz_midi_loop(void *s, int on) {}
void bz_midi_close(void *s) {}
int bz_midi_render(void *s, short *out, int frames) { return 0; }
unsigned bz_mp3_size(void) { return 1; }
void bz_mp3_init(void *d) {}
int bz_mp3_frame(void *d, const unsigned char *b, int n, short *out, int *took, int *channels, int *rate) { return *took = 0; }
