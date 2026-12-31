#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct cz_shape cz_shape;

typedef struct { double o[3], x[3], n[3]; } cz_frame;

enum { CZ_LINE = 0, CZ_CIRCLE = 1, CZ_ARC = 2, CZ_BEND = 3 };

typedef struct { int32_t kind; int32_t pad; double p[2], q[2], m[2], r; } cz_curve;

enum { CZ_JOIN = 0, CZ_CUT = 1, CZ_INTERSECT = 2, CZ_NEW = 3 };
enum { CZ_PLAIN = 0, CZ_MATTE = 1, CZ_SATIN = 2, CZ_GLOSSY = 3, CZ_METAL = 4, CZ_COLORED = 8 };
enum { CZ_PLANE = 0, CZ_CYLINDER = 1, CZ_CONE = 2, CZ_SPHERE = 3, CZ_TORUS = 4, CZ_OTHER = 5 };

typedef struct {
    uint64_t name;
    int32_t kind;
    int32_t pad;
    double point[3];
    double normal[3];
    double center[3];
    double radius, area;
    uint32_t color;
    int32_t look;
    const char *material;
} cz_face;

typedef struct {
    int32_t kind;
    int32_t smooth;
    int32_t part, first, count, pad;
    int32_t faces[2];
    double center[3], axis[3], radius;
} cz_edge;

typedef struct {
    const float *points, *normals;
    const uint32_t *indices;
    const uint32_t *owners;
    const float *lines;
    size_t vertices, triangles, first_face, first_edge, edges;
    double lo[3], hi[3];
    int32_t closed, placed;
    double at[12];
    const void *own;
    const int32_t *spans;
} cz_part;

typedef struct {
    const cz_part *parts;
    const cz_face *faces;
    const cz_edge *edges;
    size_t part_count, face_count, edge_count, triangles;
    double lo[3], hi[3];
} cz_mesh;

typedef struct { double volume, area, center[3], lo[3], hi[3]; int32_t solids, faces, valid, pad; } cz_props;

typedef struct {
    double diameter, depth;
    double head, head_depth;
    double sink, turn;
    int32_t flat, pad;
} cz_hole;

const char *cz_error(void);
const char *cz_version(void);
void cz_free(cz_shape *);

void cz_begin(void);
void cz_stop(void);
void cz_patience(double seconds);
int cz_late(void);
const char *cz_progress(float *done);

typedef int (*cz_write)(void *ctx, const char *data, size_t size);
int cz_step_write(const cz_shape *, const char *name, cz_write, void *ctx);
int cz_stl_write(const cz_shape *, double within, double angle, cz_write, void *ctx);

cz_shape *cz_regions(const cz_frame *, const cz_curve *, size_t count);

int cz_region_at(const cz_shape *, const cz_frame *, double x, double y);

cz_shape *cz_extrude(const cz_shape *, const int32_t *faces, size_t count, const double dir[3], double start, double end, uint32_t feature);
cz_shape *cz_extrude_to(const cz_shape *, const int32_t *faces, size_t count, const double dir[3], const cz_shape *part, int32_t target, const double at[3], const double *flat, uint32_t feature);

cz_shape *cz_drills(const cz_frame *, const double *xy, size_t count, const cz_hole *, double through, uint32_t feature);
cz_shape *cz_boolean(const cz_shape *, const cz_shape *tool, int op);

cz_shape *cz_revolve(const cz_shape *, const int32_t *faces, size_t count, const double o[3], const double d[3], double start, double end, uint32_t feature);
cz_shape *cz_path(const cz_frame *, const cz_curve *, size_t count);
cz_shape *cz_path_of(const cz_shape *, const int32_t *edges, size_t count);
cz_shape *cz_pipe(const cz_shape *path, double diameter, uint32_t feature);
cz_shape *cz_sweep(const cz_shape *, const int32_t *faces, size_t count, const cz_shape *path, int onto, uint32_t feature);
cz_shape *cz_loft(const cz_shape *const *, const int32_t *faces, size_t count, int ruled, uint32_t feature);
int cz_round_chain(const cz_shape *s, const int32_t *edges, size_t count, void (*tell)(void *ctx, int32_t edge), void *ctx);
cz_shape *cz_fillet(const cz_shape *, const int32_t *edges, size_t count, double radius, int chamfer, uint32_t feature);
cz_shape *cz_draft(const cz_shape *, const int32_t *faces, size_t count, const double o[3], const double n[3], double angle, uint32_t feature);
cz_shape *cz_shell(const cz_shape *, const int32_t *faces, size_t count, int32_t body, double thickness, uint32_t feature);
cz_shape *cz_push(const cz_shape *, const int32_t *faces, size_t count, double distance, uint32_t feature);
typedef struct { double pitch, depth, length, loose; int32_t other_end, left; } cz_screw_of;
cz_shape *cz_screw(const cz_shape *, int32_t face, const cz_screw_of *, int step, uint32_t feature);
cz_shape *cz_split(const cz_shape *, const int32_t *bodies, size_t count, const cz_frame *, int32_t face, int keep, uint32_t feature);
cz_shape *cz_take(const cz_shape *, const int32_t *bodies, size_t count, int others);
cz_shape *cz_group(const cz_shape *const *, size_t count);
cz_shape *cz_placed(const cz_shape *, const double m[12], uint32_t feature);
cz_shape *cz_mirrored(const cz_shape *, const cz_frame *, uint32_t feature);
cz_shape *cz_painted(const cz_shape *, uint32_t color, int32_t look, const char *material);

typedef void (*cz_draw)(void *ctx, const cz_curve *, int hidden);
int cz_face_curves(const cz_shape *, int32_t face, const cz_frame *, cz_draw, void *ctx);
int cz_view_curves(const cz_shape *, const cz_frame *, int hidden, cz_draw, void *ctx);
int cz_offset(const cz_curve *, size_t count, double distance, cz_draw, void *ctx);

typedef struct { double distance, a[3], b[3]; } cz_gap;
int cz_between(const cz_shape *, int kind_a, int32_t a, const cz_shape *, int kind_b, int32_t b, cz_gap *);
double cz_length(const cz_shape *, int32_t edge);
double cz_overlap(const cz_shape *, const double a[12], const cz_shape *, const double b[12]);

typedef struct cz_tree cz_tree;
cz_tree *cz_step_tree(const char *data, size_t size);
#define CZ_NO_COLOR 0xFFFFFFFFu
typedef struct { const char *name; const float *points; size_t count; const uint32_t *corners, *colors; size_t triangles; } cz_soup;
cz_tree *cz_mesh_tree(const cz_soup *, size_t count, double scale, int round);
const char *cz_loose(const cz_shape *);
cz_shape *cz_refined(const cz_shape *, double within, double angle);
void cz_tree_free(cz_tree *);
size_t cz_tree_parts(const cz_tree *);
size_t cz_tree_items(const cz_tree *);
const char *cz_tree_name(const cz_tree *, size_t part);
size_t cz_tree_item(const cz_tree *, size_t item, double m[12], int32_t *group);
size_t cz_tree_groups(const cz_tree *);
const char *cz_tree_group(const cz_tree *, size_t group, int32_t *parent);
cz_shape *cz_tree_part(const cz_tree *, size_t part, uint32_t feature);
cz_shape *cz_tree_whole(const cz_tree *, uint32_t feature);

typedef struct { int32_t part, group; double m[12]; const char *name; } cz_item;
typedef struct { int32_t parent, pad; const char *name; } cz_group_of;
int cz_tree_write(const cz_shape *const *parts, const char *const *names, size_t count, const cz_item *, size_t items, const cz_group_of *, size_t groups, const char *name, cz_write, void *ctx);

const cz_mesh *cz_tessellate(cz_shape *);

typedef struct cz_fine cz_fine;
typedef struct { double right[3], up[3], at[3], wide, high; } cz_sight;
cz_fine *cz_fine_of(const void *own);
void cz_fine_look(cz_fine *, const cz_sight *);
int cz_fine_make(cz_fine *, const cz_fine *was, double within);
void cz_fine_use(const cz_fine *, cz_part *);
size_t cz_fine_triangles(const cz_fine *);
void cz_fine_free(cz_fine *);
void cz_fine_stop(int on);
double cz_area(const cz_shape *, int32_t face);
int cz_measure(const cz_shape *, cz_props *);

#ifdef __cplusplus
}
#endif
