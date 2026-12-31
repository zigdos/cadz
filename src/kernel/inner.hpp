#pragma once
#include "occt.h"
#include <chrono>
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <functional>
#include <istream>
#include <ostream>
#include <streambuf>
#include <string>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <unordered_map>
#include <vector>

#include <BOPAlgo_Tools.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAlgoAPI_Splitter.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <ShapeFix_Shape.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepGProp.hxx>
#include <BRepLib.hxx>
#include <BRepTools.hxx>
#include <BRepLib_ToolTriangulatedShape.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <IMeshTools_Parameters.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <GProp_GProps.hxx>
#include <GeomAPI_IntCS.hxx>
#include <GeomAPI_ProjectPointOnSurf.hxx>
#include <Geom_BezierCurve.hxx>
#include <Geom_Line.hxx>
#include <Message.hxx>
#include <Message_Messenger.hxx>
#include <Message_ProgressIndicator.hxx>
#include <OSD_Parallel.hxx>
#include <OSD_ThreadPool.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <Poly_Triangulation.hxx>
#include <Standard_Failure.hxx>
#include <Standard_Version.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TCollection_HAsciiString.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <gp_Ax2.hxx>
#include <gp_Circ.hxx>
#include <gp_Cone.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Pln.hxx>
#include <gp_Sphere.hxx>
#include <gp_Torus.hxx>

#undef near
#undef far

using Map = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;
using List = NCollection_List<TopoDS_Shape>;

struct Paint {
    uint32_t color = 0;
    int32_t look = 0;
    const char *material = nullptr;
    bool operator<(const Paint &p) const { return std::tie(color, look, material) < std::tie(p.color, p.look, p.material); }
    bool operator==(const Paint &p) const { return color == p.color && look == p.look && material == p.material; }
};
struct Swept {
    TopoDS_Wire path;
    TopoDS_Face face;
    bool middle;
    uint32_t feature;
};
struct Part : std::enable_shared_from_this<Part> {
    TopoDS_Shape shape;
    Map faces;
    std::vector<uint64_t> names;
    std::vector<Paint> paints;
    int sound = -1;
    bool ready = false, closed = false;
    double volume = 0, within = 0, angle = 0;
    std::vector<float> points, normals, lines;
    std::vector<uint32_t> indices, owners;
    std::vector<cz_face> face_info;
    std::vector<cz_edge> edge_info;
    std::vector<TopoDS_Edge> edges;
    std::string loose;
    std::shared_ptr<const Swept> swept;

    explicit Part(const TopoDS_Shape &s) : shape(s) {
        TopExp::MapShapes(s, TopAbs_FACE, faces);
        names.assign(faces.Extent(), 0);
        paints.assign(faces.Extent(), {});
    }
    int size() const { return int(names.size()); }
    void dress() {
        for (size_t i = 0; !loose.empty() && i < face_info.size(); i++) {
            face_info[i].name = names[i];
            face_info[i].color = paints[i].color, face_info[i].look = paints[i].look, face_info[i].material = paints[i].material;
        }
    }
    void follow(const Part &p, const gp_Trsf &by) {
        if (p.loose.empty()) return;
        const TopoDS_Shape own = shape;
        *this = p;
        shape = own;
        if (by.Form() == gp_Identity) return;
        const auto move = [&](std::vector<float> &all, bool turn) {
            for (size_t i = 0; i < all.size(); i += 3) {
                gp_XYZ v(all[i], all[i + 1], all[i + 2]);
                if (turn) v.Multiply(by.HVectorialPart());
                else by.Transforms(v);
                for (int k = 0; k < 3; k++) all[i + k] = float(v.Coord(k + 1));
            }
        };
        move(points, false), move(lines, false), move(normals, true);
        for (cz_face &f : face_info) {
            gp_XYZ v(f.center[0], f.center[1], f.center[2]);
            by.Transforms(v);
            for (int k = 0; k < 3; k++) f.center[k] = v.Coord(k + 1);
        }
    }
    Paint paint() const {
        std::map<Paint, int> seen;
        for (const Paint &p : paints) seen[p]++;
        const auto most = std::max_element(seen.begin(), seen.end(), [](const auto &a, const auto &b) { return a.second < b.second; });
        return most == seen.end() ? Paint{} : most->first;
    }
};
struct cz_shape {
    std::vector<std::shared_ptr<Part>> parts;
    bool ready = false, fine = false;
    cz_mesh mesh{};
    std::vector<cz_part> part_info;
    std::vector<cz_face> face_info;
    std::vector<cz_edge> edge_info;

    int count() const {
        int n = 0;
        for (const auto &p : parts) n += p->size();
        return n;
    }
    std::pair<Part *, int> where(int face) const {
        if (face >= 0)
            for (const auto &p : parts) {
                if (face < p->size()) return {p.get(), face};
                face -= p->size();
            }
        return {nullptr, 0};
    }
    std::pair<Part *, TopoDS_Edge> edge(int i) const {
        if (i >= 0)
            for (const auto &p : parts) {
                if (i < int(p->edges.size())) return {p.get(), p->edges[i]};
                i -= int(p->edges.size());
            }
        return {nullptr, {}};
    }
    TopoDS_Shape whole() const {
        if (parts.size() == 1) return parts[0]->shape;
        BRep_Builder b;
        TopoDS_Compound all;
        b.MakeCompound(all);
        for (const auto &p : parts) b.Add(all, p->shape);
        return all;
    }
};

struct cz_tree {
    struct Item {
        size_t part;
        gp_Trsf at;
        int group;
    };
    struct Group {
        int parent;
        std::string name;
    };
    std::vector<std::unique_ptr<cz_shape>> parts;
    std::vector<std::string> names;
    std::vector<Item> items;
    std::vector<Group> groups;
};
#ifdef __wasm__
inline std::string problem; // not thread_local: Clang turns that into a trap in a catch
#else
inline thread_local std::string problem;
#endif

inline std::atomic<bool> stopping{false};
inline std::atomic<double> deadline{0};
inline double clockNow() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
inline bool late() { return deadline > 0 && clockNow() > deadline; }
inline std::atomic<float> done{0};
inline std::atomic<const char *> stage{""};

#ifdef __wasm__
extern "C" void cz_tick(void);
#else
inline void cz_tick() {}
#endif
inline bool stopped() {
    cz_tick();
    return stopping || late();
}

struct Meter : Message_ProgressIndicator {
    float from, size;
    Meter(const char *what, float a, float b) : from(a), size(b - a) {
        stage = what;
        done = a;
    }
    bool UserBreak() override { return stopped(); }
    void Show(const Message_ProgressScope &, const bool) override { done = from + size * float(GetPosition()); }
};
struct Heard : Meter {
    using Meter::Meter;
    std::atomic<bool> broken{false};
    bool UserBreak() override { return broken || (stopped() && (broken = true)); }
};
struct Stopped : std::exception {
    const char *what() const noexcept override { return "stopped"; }
};
inline void check() {
    if (stopped()) throw Stopped();
}
inline void step(const char *what, float at) {
    check();
    stage = what;
    done = at;
}
inline void prepare() {
    static std::once_flag once;
    std::call_once(once, [] {
        OSD_ThreadPool::DefaultPool(std::max(1, OSD_Parallel::NbLogicalProcessors() - 2));
        Message::DefaultMessenger()->ChangePrinters().Clear();
    });
}
template <class F> void each(size_t n, F f) {
    if (n) OSD_Parallel::For(0, int(n), [&](int i) { if (!stopped()) f(size_t(i)); });
    check();
}

inline uint64_t nameOf(uint32_t feature, size_t i) { return uint64_t(feature) << 16 | (i & 0xFFFF); }
inline gp_Pnt pnt(const double *p) { return gp_Pnt(p[0], p[1], p[2]); }
inline gp_Dir dir(const double *p) { return gp_Dir(p[0], p[1], p[2]); }
inline void put(double *to, const gp_XYZ &v) { to[0] = v.X(), to[1] = v.Y(), to[2] = v.Z(); }
inline gp_Ax2 axes(const cz_frame *f) { return gp_Ax2(pnt(f->o), dir(f->n), dir(f->x)); }
inline gp_Pnt at(const gp_Ax2 &a, double x, double y) {
    return a.Location().Translated(gp_Vec(a.XDirection()) * x + gp_Vec(a.YDirection()) * y);
}

template <class F> auto guard(const char *what, F f) -> decltype(f()) {
    problem.clear();
    try {
        return f();
    } catch (const Stopped &) {
        problem = late() ? "Joining these takes too long, as they cut into each other in many places. Leave them as separate bodies" : "Stopped";
    } catch (const Standard_Failure &e) {
        problem = std::string(what) + ": " + (e.what() && *e.what() ? e.what() : e.ExceptionType());
    } catch (const std::exception &e) {
        problem = std::string(what) + ": " + e.what();
    } catch (...) {
        problem = std::string(what) + " failed";
    }
    return {};
}
inline std::nullptr_t fail(const char *why) {
    problem = why;
    return nullptr;
}

inline cz_shape *make(const TopoDS_Shape &s) {
    auto r = std::make_unique<cz_shape>();
    for (TopExp_Explorer e(s, TopAbs_SOLID); e.More(); e.Next()) r->parts.push_back(std::make_shared<Part>(e.Current()));
    if (r->parts.empty()) r->parts.push_back(std::make_shared<Part>(s));
    return r.release();
}
inline cz_shape *makeNamed(const TopoDS_Shape &s, uint32_t feature) {
    cz_shape *r = make(s);
    size_t i = 0;
    for (auto &p : r->parts)
        for (uint64_t &n : p->names) n = nameOf(feature, ++i);
    return r;
}
struct Index {
    std::vector<std::pair<Part *, int>> at;
    Map faces;
    explicit Index(const cz_shape *s) {
        for (const auto &p : s->parts)
            for (int i = 1; i <= p->faces.Extent(); i++)
                if (faces.Add(p->faces(i)) > int(at.size())) at.push_back({p.get(), i - 1});
    }
    std::pair<Part *, int> find(const TopoDS_Shape &f) const {
        const int i = faces.FindIndex(f);
        return i ? at[i - 1] : std::pair<Part *, int>{nullptr, 0};
    }
};

inline bool valid(const TopoDS_Shape &s) { return BRepCheck_Analyzer(s, true, true).IsValid(); }

inline TopoDS_Shape outward(const TopoDS_Shape &s) {
    GProp_GProps g;
    BRepGProp::VolumeProperties(s, g);
    return g.Mass() < 0 ? s.Reversed() : s;
}

struct Pulled {
    BRep_Builder b;
    TopoDS_Compound all;
    std::vector<std::pair<TopoDS_Shape, uint64_t>> named;
    size_t side = 16;
    uint32_t feature;

    explicit Pulled(uint32_t f) : feature(f) { b.MakeCompound(all); }
    TopoDS_Shape pull(const TopoDS_Shape &from, const gp_Vec &start, const gp_Vec &way) {
        gp_Trsf move;
        move.SetTranslation(start);
        const TopoDS_Shape face = BRepBuilderAPI_Transform(from, move, true).Shape();
        BRepPrimAPI_MakePrism prism(face, way);
        if (!prism.IsDone()) return {};
        named.push_back({prism.FirstShape(), nameOf(feature, 1)});
        named.push_back({prism.LastShape(), nameOf(feature, 2)});
        Map edges;
        TopExp::MapShapes(face, TopAbs_EDGE, edges);
        for (int e = 1; e <= edges.Extent(); e++, side++)
            for (const TopoDS_Shape &g : prism.Generated(edges(e))) named.push_back({g, nameOf(feature, side)});
        return outward(prism.Shape());
    }
    cz_shape *result() {
        auto r = std::unique_ptr<cz_shape>(make(all));
        if (r->count() == 0) return fail("There is nothing to extrude");
        const Index index(r.get());
        for (auto &p : r->parts) std::fill(p->names.begin(), p->names.end(), nameOf(feature, 2));
        for (const auto &n : named)
            if (const auto at = index.find(n.first); at.first) at.first->names[at.second] = n.second;
        return r.release();
    }
};

inline IMeshTools_Parameters finenessOf(const cz_shape *s) {
    Bnd_Box all;
    for (const auto &p : s->parts) BRepBndLib::Add(p->shape, all);
    const double size = all.IsVoid() ? 1 : std::sqrt(all.SquareExtent());
    const int many = s->count();
    IMeshTools_Parameters how;
    how.Deflection = std::exp2(std::round(std::log2(std::clamp(size / 3000, 0.002, 1.0))));
    how.Angle = many > 12000 ? 0.5 : many > 3000 ? 0.35 : 0.2;
    how.InParallel = true;
    return how;
}

// OCCT keeps the half made triangles of a stopped face and takes them for good ones later
inline void draw(const TopoDS_Shape &s, const IMeshTools_Parameters &how, const char *what, float from, float size) {
    Map faces;
    TopExp::MapShapes(s, TopAbs_FACE, faces);
    std::vector<Handle(Poly_Triangulation)> was;
    TopLoc_Location l;
    for (const TopoDS_Shape &f : faces) was.push_back(BRep_Tool::Triangulation(TopoDS::Face(f), l));
    Handle(Heard) meter = new Heard(what, from, size);
    BRepMesh_IncrementalMesh(s, how, meter->Start());
    if (!meter->broken) return check();
    for (int i = 1; i <= faces.Extent(); i++)
        if (BRep_Tool::Triangulation(TopoDS::Face(faces(i)), l) != was[i - 1]) BRepTools::Clean(faces(i));
    throw Stopped();
}

inline double drawnArea(const TopoDS_Face &f) {
    TopLoc_Location l;
    const auto t = BRep_Tool::Triangulation(f, l);
    double sum = 0;
    for (int k = 1; !t.IsNull() && k <= t->NbTriangles(); k++) {
        int a, b, c;
        t->Triangle(k).Get(a, b, c);
        const gp_XYZ o = t->Node(a).XYZ();
        sum += (t->Node(b).XYZ() - o).Crossed(t->Node(c).XYZ() - o).Modulus() / 2;
    }
    return sum;
}

inline double roughVolume(const TopoDS_Shape &s, const IMeshTools_Parameters &how) {
    BRepMesh_IncrementalMesh(s, how);
    double v = 0;
    for (TopExp_Explorer e(s, TopAbs_FACE); e.More(); e.Next()) {
        TopLoc_Location l;
        const auto t = BRep_Tool::Triangulation(TopoDS::Face(e.Current()), l);
        if (t.IsNull()) continue;
        const gp_Trsf &m = l.Transformation();
        double part = 0;
        for (int k = 1; k <= t->NbTriangles(); k++) {
            int a, b, c;
            t->Triangle(k).Get(a, b, c);
            part += t->Node(a).Transformed(m).XYZ().Dot(t->Node(b).Transformed(m).XYZ().Crossed(t->Node(c).Transformed(m).XYZ())) / 6;
        }
        v += (e.Current().Orientation() == TopAbs_REVERSED) != m.IsNegative() ? -part : part;
    }
    return v;
}

inline TopoDS_Shape finely(const TopoDS_Shape &s, double within, double angle, Meter *meter) {
    const TopoDS_Shape own = BRepBuilderAPI_Copy(s, false, false).Shape();
    IMeshTools_Parameters how;
    how.Deflection = how.DeflectionInterior = within;
    how.Angle = angle;
    how.AngleInterior = 2 * angle;
    how.InParallel = true;
    if (meter) BRepMesh_IncrementalMesh(own, how, meter->Start());
    else BRepMesh_IncrementalMesh(own, how);
    check();
    const auto bare = [](const TopoDS_Shape &x) {
        TopLoc_Location l;
        for (TopExp_Explorer e(x, TopAbs_FACE); e.More(); e.Next())
            if (BRep_Tool::Triangulation(TopoDS::Face(e.Current()), l).IsNull()) return true;
        return false;
    };
    for (TopExp_Explorer e(own, TopAbs_SOLID); e.More(); e.Next()) {
        IMeshTools_Parameters rough = how;
        for (int tries = 0; tries < 6 && bare(e.Current()); tries++) {
            check();
            rough.Deflection = rough.DeflectionInterior = rough.Deflection * 1.6;
            rough.Angle = rough.AngleInterior = std::min(rough.Angle * 1.6, 0.6);
            BRepTools::Clean(e.Current());
            BRepMesh_IncrementalMesh(e.Current(), rough);
        }
    }
    return own;
}

inline Bnd_Box boxOf(const TopoDS_Shape &s) {
    Bnd_Box b;
    BRepBndLib::Add(s, b);
    b.Enlarge(1e-3);
    return b;
}

inline TopoDS_Face extended(const TopoDS_Face &f, const gp_Pnt &near, double far) {
    BRepAdaptor_Surface u(f);
    const auto onAxis = [&](const gp_Ax1 &a) { return a.Location().Translated(gp_Vec(a.Direction()) * gp_Vec(a.Location(), near).Dot(a.Direction())); };
    switch (u.GetType()) {
    case GeomAbs_Plane: {
        gp_Pln p = u.Plane();
        p.SetLocation(near.Translated(gp_Vec(p.Axis().Direction()) * -gp_Vec(p.Location(), near).Dot(p.Axis().Direction())));
        return BRepBuilderAPI_MakeFace(p, -far, far, -far, far).Face();
    }
    case GeomAbs_Cylinder: {
        gp_Cylinder c = u.Cylinder();
        c.SetLocation(onAxis(c.Axis()));
        return BRepBuilderAPI_MakeFace(c, 0, 2 * M_PI, -far, far).Face();
    }
    case GeomAbs_Cone: {
        const gp_Cone c = u.Cone();
        const double apex = -c.RefRadius() / std::sin(c.SemiAngle());
        const bool above = (u.FirstVParameter() + u.LastVParameter()) / 2 > apex;
        return BRepBuilderAPI_MakeFace(c, 0, 2 * M_PI, above ? apex : apex - far, above ? apex + far : apex).Face();
    }
    case GeomAbs_Sphere: return BRepBuilderAPI_MakeFace(u.Sphere()).Face();
    case GeomAbs_Torus: return BRepBuilderAPI_MakeFace(u.Torus()).Face();
    default: break;
    }
    try {
        TopoDS_Face big;
        BRepLib::ExtendFace(f, far / 4, true, true, true, true, big);
        if (!big.IsNull()) return big;
    } catch (const Standard_Failure &) {
    }
    return f;
}

inline TopoDS_Edge edgeOf(const gp_Ax2 &a, const cz_curve &c) {
    const gp_Pnt p = at(a, c.p[0], c.p[1]);
    if (c.kind == CZ_CIRCLE) return c.r < 1e-6 ? TopoDS_Edge() : BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(p, a.Direction(), a.XDirection()), c.r)).Edge();
    const gp_Pnt q = at(a, c.q[0], c.q[1]);
    if (p.Distance(q) < 1e-6) return {};
    if (c.kind == CZ_BEND) {
        NCollection_Array1<gp_Pnt> poles(1, 3);
        poles(1) = p, poles(2) = at(a, c.m[0], c.m[1]), poles(3) = q;
        return BRepBuilderAPI_MakeEdge(new Geom_BezierCurve(poles)).Edge();
    }
    if (c.kind != CZ_ARC) return BRepBuilderAPI_MakeEdge(p, q).Edge();
    GC_MakeArcOfCircle arc(p, at(a, c.m[0], c.m[1]), q);
    return arc.IsDone() ? BRepBuilderAPI_MakeEdge(arc.Value()).Edge() : TopoDS_Edge();
}
