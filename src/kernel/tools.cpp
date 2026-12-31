#include "inner.hpp"

#include <BRepAdaptor_CompCurve.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <gp_Quaternion.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepOffsetAPI_DraftAngle.hxx>
#include <BRepOffsetAPI_MakeOffset.hxx>
#include <ChFi2d_FilletAPI.hxx>
#include <ShapeFix_Face.hxx>
#include <GeomAPI_Interpolate.hxx>
#include <chrono>
#include <ChFi3d.hxx>
#include <ElCLib.hxx>
#include <IntAna2d_AnaIntersection.hxx>
#include <IntAna2d_IntPoint.hxx>
#include <BRepTools_ReShape.hxx>
#include <GeomLib_IsPlanarSurface.hxx>
#include <BRepGProp_Face.hxx>
#include <BOPTools_AlgoTools3D.hxx>
#include <IntTools_Context.hxx>
#include <BRepOffsetAPI_MakeOffsetShape.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffset_MakeOffset.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <Geom2d_Line.hxx>
#include <Geom_Plane.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <GCPnts_AbscissaPoint.hxx>
#include <GCPnts_TangentialDeflection.hxx>
#include <HLRAlgo_Projector.hxx>
#include <HLRBRep_Algo.hxx>
#include <HLRBRep_HLRToShape.hxx>
#include <ShapeAnalysis_FreeBounds.hxx>
#include <TopoDS_Wire.hxx>

#undef near
#undef far

using Clock = std::chrono::steady_clock;
struct Timed : Meter {
    Clock::time_point end;
    Timed(Clock::time_point t) : Meter(stage, 0, 0.7f), end(t) {}
    bool UserBreak() override { return stopped() || Clock::now() > end; }
};
static Message_ProgressRange heard(Clock::time_point end = Clock::time_point::max()) {
    static thread_local Handle(Timed) meter;
    meter = new Timed(end);
    return meter->Start();
}

static gp_Trsf rigid(const double *m) {
    gp_Trsf t;
    t.SetValues(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11]);
    return t;
}
static double volumeOf(const TopoDS_Shape &s) {
    GProp_GProps g;
    BRepGProp::VolumeProperties(s, g);
    return g.Mass();
}
static TopoDS_Shape sound(const TopoDS_Shape &s, Handle(ShapeFix_Shape) &fix) {
    if (s.IsNull() || valid(s)) return s;
    fix = new ShapeFix_Shape(s);
    fix->Perform();
    return valid(fix->Shape()) ? fix->Shape() : TopoDS_Shape();
}

struct Changes {
    std::unique_ptr<cz_shape> out = std::make_unique<cz_shape>();
    uint32_t feature;
    size_t fresh = 0;
    explicit Changes(uint32_t f) : feature(f) {}

    template <class F> bool take(const Part &was, const TopoDS_Shape &made, F after, bool untouched) {
        Handle(ShapeFix_Shape) fix;
        const TopoDS_Shape good = sound(made, fix);
        if (good.IsNull()) return false;
        const auto now = std::unique_ptr<cz_shape>(make(good));
        const Index index(now.get());
        const auto kept = [&](const TopoDS_Shape &f) { return fix.IsNull() ? f : fix->Context()->Apply(f); };
        const Paint most = was.paint();
        for (const auto &p : now->parts) std::fill(p->paints.begin(), p->paints.end(), most);
        const auto give = [&](const TopoDS_Shape &f, int i) {
            const auto at = index.find(kept(f));
            if (!at.first) return;
            at.first->names[at.second] = was.names[i];
            at.first->paints[at.second] = was.paints[i];
        };
        for (int i = 1; i <= was.faces.Extent(); i++) {
            const List &many = after(was.faces(i));
            for (const TopoDS_Shape &f : many) give(f, i - 1);
            if (many.IsEmpty() || untouched) give(was.faces(i), i - 1);
        }
        for (const auto &p : now->parts) {
            for (uint64_t &n : p->names)
                if (!n) n = nameOf(feature, ++fresh);
            p->sound = 1;
            out->parts.push_back(p);
        }
        return true;
    }
    cz_shape *done() {
        if (out->parts.empty()) return fail("Nothing would be left");
        return out.release();
    }
};

static std::map<const Part *, std::vector<TopoDS_Shape>> byPart(const cz_shape *s, const int32_t *which, size_t count, bool edges) {
    std::map<const Part *, std::vector<TopoDS_Shape>> all;
    for (size_t i = 0; i < count; i++) {
        if (edges) {
            const auto [part, edge] = s->edge(which[i]);
            if (part) all[part].push_back(edge);
        } else if (const auto [part, face] = s->where(which[i]); part) {
            all[part].push_back(part->faces(face + 1));
        }
    }
    return all;
}
template <class F> static cz_shape *changing(const cz_shape *s, const std::map<const Part *, std::vector<TopoDS_Shape>> &some, uint32_t feature, F change) {
    Changes c(feature);
    for (const auto &p : s->parts) {
        check();
        const auto mine = some.find(p.get());
        if (mine == some.end()) c.out->parts.push_back(p);
        else if (!change(c, *p, mine->second)) return nullptr;
    }
    return c.done();
}

static cz_shape *remembering(cz_shape *s, const std::shared_ptr<const Swept> &how) {
    if (s && s->parts.size() == 1) s->parts[0]->swept = how;
    return s;
}
extern "C" cz_shape *cz_revolve(const cz_shape *s, const int32_t *which, size_t count, const double o[3], const double d[3], double start, double end, uint32_t feature) {
    return guard("Revolve", [&]() -> cz_shape * {
        const double turn = std::min(std::abs(end - start), 2 * M_PI);
        if (turn < 1e-6) return fail("The angle is zero");
        const gp_Ax1 axis(pnt(o), end < start ? dir(d).Reversed() : dir(d));
        Pulled p(feature);
        std::shared_ptr<const Swept> how;
        for (size_t i = 0; i < count; i++) {
            const auto [part, index] = s->where(which[i]);
            if (!part) continue;
            gp_Trsf by;
            by.SetRotation(gp_Ax1(pnt(o), dir(d)), start);
            const TopoDS_Shape face = BRepBuilderAPI_Transform(part->faces(index + 1), by, true).Shape();
            BRepAdaptor_Surface u(TopoDS::Face(face));
            if (u.GetType() == GeomAbs_Plane && std::abs(u.Plane().Axis().Direction().Dot(axis.Direction())) > 1e-6) return fail("The axis has to lie in the plane of the shape");
            const gp_Dir across = u.GetType() == GeomAbs_Plane ? u.Plane().Axis().Direction() : axis.Direction();
            double lo = 0, hi = 0;
            for (TopExp_Explorer e(face, TopAbs_EDGE); e.More(); e.Next()) {
                BRepAdaptor_Curve c(TopoDS::Edge(e.Current()));
                for (int k = 0; k <= 16; k++) {
                    const gp_Vec off(axis.Location(), c.Value(c.FirstParameter() + (c.LastParameter() - c.FirstParameter()) * k / 16));
                    const double side = gp_Vec(axis.Direction()).Crossed(off).Dot(across);
                    lo = std::min(lo, side), hi = std::max(hi, side);
                }
            }
            if (lo < -1e-6 && hi > 1e-6) return fail("The axis cuts through the shape: move it to the edge or outside");
            const bool whole = turn > 2 * M_PI - 1e-9;
            BRepPrimAPI_MakeRevol mk = whole ? BRepPrimAPI_MakeRevol(face, axis, true) : BRepPrimAPI_MakeRevol(face, axis, turn, true);
            mk.Build(heard());
            check();
            if (!mk.IsDone() || mk.Shape().IsNull()) return fail("This can't be revolved around that axis");
            if (!whole) {
                p.named.push_back({mk.FirstShape(), nameOf(feature, 1)});
                p.named.push_back({mk.LastShape(), nameOf(feature, 2)});
                GProp_GProps g;
                BRepGProp::SurfaceProperties(face, g);
                const gp_Pnt from = g.CentreOfMass();
                const gp_Pnt foot = axis.Location().Translated(gp_Vec(axis.Direction()) * gp_Vec(axis.Location(), from).Dot(axis.Direction()));
                if (count == 1 && foot.Distance(from) > 1e-3) {
                    const gp_Circ round(gp_Ax2(foot, axis.Direction(), gp_Vec(foot, from)), foot.Distance(from));
                    how = std::make_shared<Swept>(Swept{BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(round, 0, turn).Edge()).Wire(), TopoDS::Face(face), false, feature});
                }
            }
            Map edges;
            TopExp::MapShapes(face, TopAbs_EDGE, edges);
            for (int e = 1; e <= edges.Extent(); e++, p.side++)
                for (const TopoDS_Shape &g : mk.Generated(edges(e))) p.named.push_back({g, nameOf(feature, p.side)});
            p.b.Add(p.all, outward(mk.Shape()));
        }
        return remembering(p.result(), how);
    });
}

static cz_shape *pathFrom(List &edges) {
    TopoDS_Compound all;
    BRep_Builder b;
    b.MakeCompound(all);
    int n = 0;
    for (const TopoDS_Shape &e : edges) b.Add(all, e), n++;
    if (!n) return fail("There is no path");
    TopoDS_Shape wires;
    if (BOPAlgo_Tools::EdgesToWires(all, wires, false, 1e-4) != 0) return fail("The path has gaps");
    TopoDS_Wire found;
    for (TopExp_Explorer e(wires, TopAbs_WIRE); e.More(); e.Next()) {
        if (!found.IsNull()) return fail("The path has gaps, or it branches");
        found = TopoDS::Wire(e.Current());
    }
    if (found.IsNull()) return fail("The path has gaps");
    return make(found);
}
extern "C" cz_shape *cz_path(const cz_frame *frame, const cz_curve *c, size_t count) {
    return guard("The path", [&]() -> cz_shape * {
        List edges;
        for (size_t i = 0; i < count; i++)
            if (const TopoDS_Edge e = edgeOf(axes(frame), c[i]); !e.IsNull()) edges.Append(e);
        return pathFrom(edges);
    });
}
extern "C" cz_shape *cz_path_of(const cz_shape *s, const int32_t *which, size_t count) {
    return guard("The path", [&]() -> cz_shape * {
        List edges;
        for (size_t i = 0; i < count; i++)
            if (const auto e = s->edge(which[i]); e.first) edges.Append(e.second);
        return pathFrom(edges);
    });
}

static TopoDS_Shape swept(const TopoDS_Wire &path, const TopoDS_Shape &profile, BRepBuilderAPI_TransitionMode corner, std::vector<std::pair<TopoDS_Shape, uint64_t>> *named, uint32_t feature, size_t &side) {
    BRepOffsetAPI_MakePipeShell mk(path);
    mk.SetMode(false);
    mk.SetTransitionMode(corner);
    mk.Add(profile);
    if (!mk.IsReady()) return {};
    mk.Build(heard());
    check();
    if (!mk.IsDone() || !mk.MakeSolid()) return {};
    if (named) {
        named->push_back({mk.FirstShape(), nameOf(feature, 1)});
        named->push_back({mk.LastShape(), nameOf(feature, 2)});
        Map edges;
        TopExp::MapShapes(profile, TopAbs_EDGE, edges);
        for (int e = 1; e <= edges.Extent(); e++, side++)
            for (const TopoDS_Shape &g : mk.Generated(edges(e))) named->push_back({g, nameOf(feature, side)});
    }
    return outward(mk.Shape());
}
static TopoDS_Wire startingAt(const TopoDS_Wire &path, const TopoDS_Shape &profile) {
    struct Piece {
        Handle(Geom_Curve) c;
        double a, b;
        gp_Pnt p, q;
    };
    std::vector<Piece> all;
    Map edges;
    TopExp::MapShapes(path, TopAbs_EDGE, edges);
    for (int i = 1; i <= edges.Extent(); i++) {
        double a, b;
        const Handle(Geom_Curve) c = BRep_Tool::Curve(TopoDS::Edge(edges(i)), a, b);
        if (!c.IsNull()) all.push_back({c, a, b, c->Value(a), c->Value(b)});
    }
    const double close = 1e-4;
    gp_Pnt at;
    double best = 1e300;
    for (const Piece &x : all)
        for (const gp_Pnt &p : {x.p, x.q}) {
            int touching = 0;
            for (const Piece &y : all) touching += (y.p.Distance(p) < close) + (y.q.Distance(p) < close);
            BRepExtrema_DistShapeShape d(BRepBuilderAPI_MakeVertex(p).Vertex(), profile);
            const double away = (d.IsDone() ? d.Value() : 0) + (touching > 1 ? 1e6 : 0);
            if (away < best) best = away, at = p;
        }
    BRepBuilderAPI_MakeWire out;
    while (!all.empty()) {
        size_t i = 0;
        while (i < all.size() && all[i].p.Distance(at) >= close && all[i].q.Distance(at) >= close) i++;
        if (i == all.size()) return path;
        Piece x = all[i];
        all.erase(all.begin() + i);
        if (x.p.Distance(at) >= close) {
            const double a = x.c->ReversedParameter(x.b), b = x.c->ReversedParameter(x.a);
            x = {x.c->Reversed(), a, b, x.q, x.p};
        }
        out.Add(BRepBuilderAPI_MakeEdge(x.c, x.a, x.b).Edge());
        if (!out.IsDone()) return path;
        at = x.q;
    }
    return out.Wire();
}

static bool startOf(const TopoDS_Wire &path, gp_Pnt &p, gp_Dir &way, double *length = nullptr) {
    BRepAdaptor_CompCurve c(path);
    gp_Vec d;
    c.D1(c.FirstParameter(), p, d);
    if (d.Magnitude() < 1e-12) return false;
    way = d;
    if (length) *length = GCPnts_AbscissaPoint::Length(c);
    return true;
}
static gp_Trsf ontoPath(const TopoDS_Face &face, const gp_Pnt &start, const gp_Dir &way) {
    GProp_GProps g;
    BRepGProp::SurfaceProperties(face, g);
    gp_Dir n = BRepAdaptor_Surface(face).Plane().Axis().Direction();
    if (n.Dot(way) < 0) n.Reverse();
    gp_Trsf turn, move;
    if (!n.IsParallel(way, 1e-9)) turn.SetRotation(gp_Quaternion(gp_Vec(n), gp_Vec(way)));
    move.SetTranslation(g.CentreOfMass().Transformed(turn), start);
    return move * turn;
}
static std::vector<TopoDS_Wire> pieces(const TopoDS_Wire &path) {
    std::vector<TopoDS_Wire> all;
    BRepBuilderAPI_MakeWire now;
    gp_Vec was;
    for (BRepTools_WireExplorer e(path); e.More(); e.Next()) {
        BRepAdaptor_Curve c(e.Current());
        gp_Pnt p;
        gp_Vec a, b;
        c.D1(c.FirstParameter(), p, a), c.D1(c.LastParameter(), p, b);
        if (e.Current().Orientation() == TopAbs_REVERSED) std::swap(a, b), a.Reverse(), b.Reverse();
        if (now.IsDone() && a.Angle(was) > 1e-3) all.push_back(now.Wire()), now = BRepBuilderAPI_MakeWire();
        now.Add(e.Current());
        was = b;
    }
    if (now.IsDone()) all.push_back(now.Wire());
    return all;
}
static bool wellDrawn(const TopoDS_Shape &s) {
    const auto one = std::unique_ptr<cz_shape>(make(s));
    const IMeshTools_Parameters how = finenessOf(one.get());
    draw(s, how, "Checking the result", 0.7f, 0.9f);
    for (TopExp_Explorer e(s, TopAbs_FACE); e.More(); e.Next()) {
        GProp_GProps g;
        BRepGProp::SurfaceProperties(e.Current(), g);
        const double area = std::abs(g.Mass());
        if (std::abs(area - drawnArea(TopoDS::Face(e.Current()))) > 0.1 * area + 4 * how.Deflection * std::sqrt(area)) return false;
    }
    return true;
}
static const char *const tight = "The shape can't follow this path: make the shape smaller, or the bends of the path wider";

static const double slight = 0.2;
struct Leg {
    bool round;
    gp_Lin line;
    gp_Circ arc;
    gp_Pnt from, to;

    static bool of(const TopoDS_Edge &e, Leg &l) {
        const BRepAdaptor_Curve c(e);
        const bool back = e.Orientation() == TopAbs_REVERSED;
        l.from = c.Value(back ? c.LastParameter() : c.FirstParameter());
        l.to = c.Value(back ? c.FirstParameter() : c.LastParameter());
        l.round = c.GetType() == GeomAbs_Circle;
        if (l.round) l.arc = c.Circle();
        if (l.round && back) l.arc.SetAxis(l.arc.Axis().Reversed());
        if (c.GetType() == GeomAbs_Line) l.line = gp_Lin(l.from, gp_Vec(l.from, l.to));
        return l.round || c.GetType() == GeomAbs_Line;
    }
    gp_Pnt foot(const gp_Pnt &p) const { return round ? ElCLib::Value(ElCLib::Parameter(arc, p), arc) : ElCLib::Value(ElCLib::Parameter(line, p), line); }
    double before(const gp_Pnt &p) const {
        if (!round) return gp_Vec(from, p).Dot(line.Direction());
        const double a = ElCLib::Parameter(arc, p) - ElCLib::Parameter(arc, from);
        return (a < -1e-9 ? a + 2 * M_PI : a) * arc.Radius();
    }
    TopoDS_Edge edge() const { return round ? BRepBuilderAPI_MakeEdge(arc, from, to).Edge() : BRepBuilderAPI_MakeEdge(from, to).Edge(); }
};
// The bend of this radius that touches both, near where they meet
static TopoDS_Edge bent(Leg &a, Leg &b, const gp_Dir &up, double radius) {
    for (const Leg *l : {&a, &b})
        if (l->round && l->arc.Axis().Direction().Dot(up) > 0) radius = std::min(radius, 0.9 * l->arc.Radius());
    const gp_Pnt meet = a.to;
    const gp_Ax2 flat(meet, up);
    const gp_Trsf in = [&] { gp_Trsf m; m.SetTransformation(gp_Ax3(flat)); return m; }();
    const auto spot = [&](const gp_Pnt &p) { const gp_Pnt q = p.Transformed(in); return gp_Pnt2d(q.X(), q.Y()); };
    IntAna2d_AnaIntersection cross;
    const auto rail = [&](const Leg &l, gp_Lin2d &line, gp_Circ2d &circle) {
        if (!l.round) {
            line = gp_Lin2d(spot(l.from.Translated(gp_Vec(up.Crossed(l.line.Direction())) * radius)), gp_Vec2d(spot(l.from), spot(l.to)));
            return false;
        }
        const double way = l.arc.Axis().Direction().Dot(up) > 0 ? -radius : radius;
        circle = gp_Circ2d(gp_Ax2d(spot(l.arc.Location()), gp_Dir2d(1, 0)), l.arc.Radius() + way);
        return true;
    };
    gp_Lin2d l, m;
    gp_Circ2d c, d;
    const bool x = rail(a, l, c), y = rail(b, m, d);
    if (x && y) cross.Perform(c, d);
    else if (x) cross.Perform(m, c);
    else if (y) cross.Perform(l, d);
    else cross.Perform(l, m);
    if (!cross.IsDone() || cross.NbPoints() < 1) return {};
    gp_Pnt middle;
    double least = 1e9;
    for (int i = 1; i <= cross.NbPoints(); i++) {
        const gp_Pnt2d q = cross.Point(i).Value();
        const gp_Pnt at = gp_Pnt(q.X(), q.Y(), 0).Transformed(in.Inverted());
        const double off = std::abs(at.Distance(meet) - radius);
        if (off < least) least = off, middle = at;
    }
    const gp_Pnt p = a.foot(middle), q = b.foot(middle);
    if (least > 0.1 * radius || std::abs(p.Distance(middle) - radius) > 1e-6 || std::abs(q.Distance(middle) - radius) > 1e-6) return {};
    if (a.before(p) < 1e-3 || a.before(p) >= a.before(a.to) || b.before(q) < 1e-9 || b.before(q) > b.before(b.to) - 1e-3) return {};
    a.to = p, b.from = q;
    return BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(middle, up, gp_Vec(middle, p)), radius), p, q).Edge();
}
// Slight kinks in a hand-drawn path get a tiny tangent bend
static TopoDS_Wire smoothed(const TopoDS_Wire &path, const gp_Pnt &start, double radius) {
    std::vector<TopoDS_Edge> all;
    for (BRepTools_WireExplorer e(path); e.More(); e.Next()) {
        TopoDS_Edge now = e.Current();
        if (!all.empty()) {
            const auto end = [](const TopoDS_Edge &x, bool last, gp_Pnt &p) {
                const BRepAdaptor_Curve c(x);
                const bool back = x.Orientation() == TopAbs_REVERSED;
                gp_Vec d;
                c.D1(last != back ? c.LastParameter() : c.FirstParameter(), p, d);
                return back ? d.Reversed() : d;
            };
            gp_Pnt p;
            const gp_Vec a = end(all.back(), true, p), b = end(now, false, p);
            const double turn = a.Angle(b);
            if (turn > 1e-3 && turn < slight) {
                Leg one, two;
                if (Leg::of(all.back(), one) && Leg::of(now, two)) {
                    const TopoDS_Edge bend = bent(one, two, gp_Dir(a.Crossed(b)), radius);
                    if (bend.IsNull()) return {};
                    all.back() = one.edge(), all.push_back(bend), all.push_back(two.edge());
                    continue;
                }
                ChFi2d_FilletAPI mk(all.back(), now, gp_Pln(p, gp_Dir(a.Crossed(b))));
                if (!mk.Perform(radius)) return {};
                TopoDS_Edge x, y;
                const TopoDS_Edge bend = mk.Result(p, x, y);
                if (bend.IsNull() || x.IsNull() || y.IsNull()) return {};
                all.back() = x, all.push_back(bend), now = y;
            }
        }
        all.push_back(now);
    }
    BRepBuilderAPI_MakeWire out;
    for (const TopoDS_Edge &e : all) {
        out.Add(e);
        if (!out.IsDone()) return {};
    }
    return startingAt(out.Wire(), BRepBuilderAPI_MakeVertex(start).Vertex());
}

static TopoDS_Shape along(TopoDS_Wire &path, const TopoDS_Face &face, bool middle, Pulled &p, uint32_t feature) {
    const TopoDS_Wire outer = BRepTools::OuterWire(face);
    GProp_GProps flat;
    BRepGProp::SurfaceProperties(BRepBuilderAPI_MakeFace(BRepAdaptor_Surface(face).Surface().Surface(), outer, true).Face(), flat);
    double length = 0;
    gp_Pnt start;
    gp_Dir way;
    if (!startOf(path, start, way, &length)) return {};
    const auto parts = pieces(path);
    const auto good = [&](const TopoDS_Shape &s) {
        if (s.IsNull() || !valid(s) || !wellDrawn(s)) return false;
        const double full = std::abs(flat.Mass()) * length, off = std::sqrt(std::abs(flat.Mass())) * std::abs(flat.Mass()) * double(parts.size() - 1);
        return !middle || std::abs(volumeOf(s) - full) < 0.05 * full + 2 * off;
    };
    const size_t was = p.named.size();
    TopoDS_Shape made;
    BRepBuilderAPI_TransitionMode corner{};
    const TopoDS_Wire drawn = path;
    bool curved = false;
    for (TopExp_Explorer e(drawn, TopAbs_EDGE); e.More(); e.Next()) curved = curved || BRepAdaptor_Curve(TopoDS::Edge(e.Current())).GetType() != GeomAbs_Line;
    const int ways[2][4] = {{0, 1, 2, 3}, {2, 0, 1, 3}};
    for (int i = 0; i < (parts.size() < 2 ? 1 : 4); i++) {
        const int n = parts.size() < 2 ? 0 : ways[curved][i];
        corner = n % 2 ? BRepBuilderAPI_RoundCorner : BRepBuilderAPI_RightCorner;
        try {
            path = drawn;
            if (n >= 2) {
                Bnd_Box size;
                BRepBndLib::Add(face, size);
                path = smoothed(drawn, start, 1.25 * std::sqrt(size.SquareExtent()));
            }
            if (path.IsNull()) continue;
            made = swept(path, outer, corner, &p.named, feature, p.side);
            if (good(made)) break;
        } catch (const Standard_Failure &) {
        }
        p.named.resize(was);
        made.Nullify();
    }
    if (made.IsNull()) return path = drawn, TopoDS_Shape();
    for (TopoDS_Iterator w(face); w.More(); w.Next()) {
        if (w.Value().ShapeType() != TopAbs_WIRE || w.Value().IsSame(outer)) continue;
        const TopoDS_Shape core = swept(path, w.Value(), corner, nullptr, feature, p.side);
        if (core.IsNull()) return {};
        BRepAlgoAPI_Cut cut(made, core);
        if (!cut.IsDone()) return {};
        for (size_t n = 0, end = p.named.size(); n < end; n++) {
            const auto old = p.named[n];
            if (old.first.IsNull()) continue;
            for (const TopoDS_Shape &m : cut.Modified(old.first)) p.named.push_back({m, old.second});
        }
        made = cut.Shape();
    }
    return made;
}

static TopoDS_Face grown(const TopoDS_Face &face, double by) {
    int loops = 0;
    for (TopoDS_Iterator w(face); w.More(); w.Next()) loops++;
    if (loops != 1 || BRepAdaptor_Surface(face).GetType() != GeomAbs_Plane) return {};
    BRepOffsetAPI_MakeOffset mk(face, GeomAbs_Intersection);
    mk.Perform(by);
    if (!mk.IsDone() || mk.Shape().IsNull()) return {};
    TopoDS_Wire wire;
    for (TopExp_Explorer e(mk.Shape(), TopAbs_WIRE); e.More(); e.Next()) {
        if (!wire.IsNull()) return {};
        wire = TopoDS::Wire(e.Current());
    }
    if (wire.IsNull()) return {};
    BRepBuilderAPI_MakeFace made(wire, true);
    if (!made.IsDone()) return {};
    GProp_GProps was, now;
    BRepGProp::SurfaceProperties(face, was), BRepGProp::SurfaceProperties(made.Face(), now);
    return (std::abs(now.Mass()) > std::abs(was.Mass())) == (by > 0) ? made.Face() : TopoDS_Face();
}
static bool sleeve(Changes &c, const Part &p, const std::vector<TopoDS_Shape> &open, double wall, uint32_t feature) {
    if (!p.swept || p.swept->path.Closed()) return false;
    const Swept &s = *p.swept;
    TopoDS_Face caps[2];
    for (int i = 0; i < 2; i++)
        for (size_t n = 0; n < p.names.size(); n++)
            if (p.names[n] == nameOf(s.feature, i + 1)) caps[i] = TopoDS::Face(p.faces(int(n) + 1));
    bool closed[2] = {true, true};
    for (const TopoDS_Shape &f : open) {
        const int i = f.IsSame(caps[0]) ? 0 : 1;
        if (!f.IsSame(caps[i])) return false;
        closed[i] = false;
    }
    BRepAdaptor_CompCurve path(s.path);
    gp_Pnt at;
    gp_Vec out[2];
    path.D1(path.FirstParameter(), at, out[0]), path.D1(path.LastParameter(), at, out[1]);
    out[0].Reverse();
    for (int i = 0; i < 2; i++) {
        if (caps[i].IsNull() || out[i].Magnitude() < 1e-12) return false;
        const BRepAdaptor_Surface u(caps[i]);
        if (u.GetType() != GeomAbs_Plane || !u.Plane().Axis().Direction().IsParallel(gp_Dir(out[i]), 1e-4)) return false;
        out[i].Normalize();
    }
    const TopoDS_Face profile = grown(s.face, -wall);
    if (profile.IsNull()) return false;
    Pulled made(feature);
    TopoDS_Wire way = s.path;
    TopoDS_Shape other = along(way, profile, s.middle, made, feature);
    if (other.IsNull()) return false;
    for (int i = 0; i < 2; i++) {
        if (!closed[i]) continue;
        TopoDS_Shape cap = caps[i];
        if (wall < 0)
            for (const auto &n : made.named)
                if (n.second == nameOf(feature, i + 1)) cap = n.first;
        const TopoDS_Shape slab = outward(BRepPrimAPI_MakePrism(cap, out[i] * -wall).Shape());
        if (wall > 0) {
            BRepAlgoAPI_Cut cut(other, slab, heard());
            if (!cut.IsDone()) return false;
            other = cut.Shape();
        } else {
            BRepAlgoAPI_Fuse fuse(other, slab, heard());
            if (!fuse.IsDone()) return false;
            fuse.SimplifyResult();
            other = fuse.Shape();
        }
        check();
    }
    BRepAlgoAPI_Cut cut(wall > 0 ? p.shape : other, wall > 0 ? other : p.shape, heard());
    check();
    if (!cut.IsDone() || cut.HasErrors() || std::abs(volumeOf(cut.Shape()) - std::abs(volumeOf(p.shape) - volumeOf(other))) > 1e-3 * volumeOf(p.shape)) return false;
    return c.take(p, cut.Shape(), [&](const TopoDS_Shape &f) -> const List & { return cut.Modified(f); }, true);
}

extern "C" cz_shape *cz_sweep(const cz_shape *s, const int32_t *which, size_t count, const cz_shape *path, int onto, uint32_t feature) {
    return guard("Sweep", [&]() -> cz_shape * {
        const TopoDS_Wire whole = TopoDS::Wire(path->parts.at(0)->shape);
        Pulled p(feature);
        std::shared_ptr<const Swept> how;
        for (size_t i = 0; i < count; i++) {
            const auto [part, index] = s->where(which[i]);
            if (!part) continue;
            TopoDS_Face face = TopoDS::Face(part->faces(index + 1));
            TopoDS_Wire way = startingAt(whole, face);
            gp_Pnt start;
            gp_Dir to;
            if (!startOf(way, start, to)) return fail("There is no path");
            bool middle = false;
            if (onto && BRepExtrema_DistShapeShape(BRepBuilderAPI_MakeVertex(start).Vertex(), face).Value() > 1e-4) {
                if (count > 1) return fail("Choose one shape, or draw them at the start of the path");
                if (BRepAdaptor_Surface(face).GetType() != GeomAbs_Plane) return fail("Choose a flat shape");
                face = TopoDS::Face(BRepBuilderAPI_Transform(face, ontoPath(face, start, to), true).Shape());
                middle = true;
            }
            const TopoDS_Shape made = along(way, face, middle, p, feature);
            if (made.IsNull()) return fail(tight);
            p.b.Add(p.all, made);
            how = std::make_shared<Swept>(Swept{way, face, middle, feature});
        }
        return remembering(p.result(), how);
    });
}

static double tightest(const TopoDS_Wire &path) {
    double least = 1e300;
    for (TopExp_Explorer e(path, TopAbs_EDGE); e.More(); e.Next()) {
        BRepAdaptor_Curve c(TopoDS::Edge(e.Current()));
        for (int i = 0; i <= 64 && c.GetType() != GeomAbs_Line; i++) {
            gp_Pnt p;
            gp_Vec d, dd;
            c.D2(c.FirstParameter() + (c.LastParameter() - c.FirstParameter()) * i / 64, p, d, dd);
            const double k = d.Crossed(dd).Magnitude(), v = d.Magnitude();
            if (k > 1e-12) least = std::min(least, v * v * v / k);
        }
    }
    return least;
}

extern "C" cz_shape *cz_pipe(const cz_shape *path, double diameter, uint32_t feature) {
    return guard("Sweep", [&]() -> cz_shape * {
        if (diameter < 1e-4) return fail("The size is zero");
        const TopoDS_Wire whole = TopoDS::Wire(path->parts.at(0)->shape);
        if (diameter / 2 > tightest(whole) * 0.999) return fail(tight);
        gp_Pnt start;
        gp_Dir way;
        TopoDS_Wire one = startingAt(whole, BRepBuilderAPI_MakeVertex(BRep_Tool::Pnt(TopoDS::Vertex(TopExp_Explorer(whole, TopAbs_VERTEX).Current()))).Vertex());
        if (!startOf(one, start, way)) return fail("There is no path");
        const TopoDS_Wire ring = BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(start, way), diameter / 2)).Edge()).Wire();
        Pulled p(feature);
        const TopoDS_Face face = BRepBuilderAPI_MakeFace(ring, true).Face();
        const TopoDS_Shape made = along(one, face, true, p, feature);
        if (made.IsNull()) return fail(tight);
        p.b.Add(p.all, made);
        return remembering(p.result(), std::make_shared<Swept>(Swept{one, face, true, feature}));
    });
}

static bool within(const TopoDS_Face &f, gp_Pnt &at) {
    gp_Pnt2d uv;
    Handle(IntTools_Context) with = new IntTools_Context;
    return BOPTools_AlgoTools3D::PointInFace(f, at, uv, with) == 0;
}
static bool normalAt(const TopoDS_Face &f, const gp_Pnt &at, gp_Dir &n) {
    GeomAPI_ProjectPointOnSurf q(at, BRep_Tool::Surface(f));
    if (q.NbPoints() < 1) return false;
    double u, v;
    q.LowerDistanceParameters(u, v);
    BRepGProp_Face g(f);
    gp_Pnt p;
    gp_Vec w;
    g.Normal(u, v, p, w);
    if (w.Magnitude() < 1e-12) return false;
    n = w;
    return true;
}
// Free-form faces that are in fact flat become planes
static TopoDS_Shape flattened(const TopoDS_Shape &s, Handle(BRepTools_ReShape) &to) {
    to = new BRepTools_ReShape;
    NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> sides;
    TopExp::MapShapesAndAncestors(s, TopAbs_EDGE, TopAbs_FACE, sides);
    Map faces;
    TopExp::MapShapes(s, TopAbs_FACE, faces);
    std::map<int, gp_Pln> flat;
    for (int i = 1; i <= faces.Extent(); i++) {
        const TopoDS_Face f = TopoDS::Face(faces(i));
        if (BRepAdaptor_Surface(f).GetType() == GeomAbs_Plane) continue;
        const GeomLib_IsPlanarSurface is(BRep_Tool::Surface(f), 1e-6);
        if (is.IsPlanar()) flat[i] = is.Plan();
    }
    if (flat.empty()) return s;
    for (int i = 1; i <= sides.Extent(); i++) {
        const TopoDS_Edge e = TopoDS::Edge(sides.FindKey(i).Oriented(TopAbs_FORWARD));
        if (BRep_Tool::Degenerated(e)) return s;
        bool all = true;
        for (const TopoDS_Shape &f : sides(i)) all = all && (flat.count(faces.FindIndex(f)) || BRepAdaptor_Surface(TopoDS::Face(f)).GetType() == GeomAbs_Plane);
        double a, b;
        const Handle(Geom_Curve) c = BRep_Tool::Curve(e, a, b);
        if (!all || c.IsNull() || BRepAdaptor_Curve(e).GetType() == GeomAbs_Line) continue;
        const gp_Pnt p = c->Value(a), q = c->Value(b);
        if (p.Distance(q) < 1e-6) continue;
        const gp_Lin line(p, gp_Vec(p, q));
        bool straight = true;
        for (int k = 1; k < 16; k++) straight = straight && line.Distance(c->Value(a + (b - a) * k / 16)) < 1e-6;
        if (straight) to->Replace(e, BRepBuilderAPI_MakeEdge(line, TopExp::FirstVertex(e), TopExp::LastVertex(e)).Edge());
    }
    for (int i = 1; i <= faces.Extent(); i++) {
        const TopoDS_Face f = TopoDS::Face(faces(i).Oriented(TopAbs_FORWARD));
        const auto at = flat.find(i);
        if (at == flat.end()) continue;
        TopoDS_Face now;
        BRep_Builder b;
        b.MakeFace(now, new Geom_Plane(at->second), BRep_Tool::Tolerance(f));
        gp_Pnt q;
        gp_Dir n;
        if (!within(f, q) || !normalAt(f, q, n)) return s;
        const bool turned = n.Dot(at->second.Axis().Direction()) < 0;
        for (TopoDS_Iterator w(f); w.More(); w.Next()) {
            const TopoDS_Shape wire = to->Apply(w.Value());
            b.Add(now, turned ? wire.Reversed() : wire);
        }
        to->Replace(f, turned ? now.Reversed() : now);
    }
    const TopoDS_Shape made = to->Apply(s);
    if (valid(made) && std::abs(volumeOf(made) - volumeOf(s)) < 1e-5 * std::abs(volumeOf(s))) return made;
    to = new BRepTools_ReShape;
    return s;
}

extern "C" cz_shape *cz_loft(const cz_shape *const *from, const int32_t *which, size_t count, int ruled, uint32_t feature) {
    return guard("Loft", [&]() -> cz_shape * {
        if (count < 2) return fail("A loft needs two shapes or more");
        BRepOffsetAPI_ThruSections mk(true, ruled != 0, 1e-5);
        std::vector<TopoDS_Wire> wires;
        for (size_t i = 0; i < count; i++) {
            const auto [part, index] = from[i]->where(which[i]);
            if (!part) return fail("One of the shapes is gone");
            const TopoDS_Face face = TopoDS::Face(part->faces(index + 1));
            int loops = 0;
            for (TopoDS_Iterator w(face); w.More(); w.Next()) loops += w.Value().ShapeType() == TopAbs_WIRE;
            if (loops > 1) return fail("Shapes with holes can't be lofted: cut the hole afterward");
            wires.push_back(BRepTools::OuterWire(face));
            mk.AddWire(wires.back());
        }
        mk.CheckCompatibility(true);
        mk.Build(heard());
        check();
        if (!mk.IsDone() || mk.Shape().IsNull() || !valid(mk.Shape())) return fail("No clean shape fits between these");
        Handle(BRepTools_ReShape) flat;
        const TopoDS_Shape made = flattened(mk.Shape(), flat);
        Pulled p(feature);
        p.named.push_back({flat->Apply(mk.FirstShape()), nameOf(feature, 1)});
        p.named.push_back({flat->Apply(mk.LastShape()), nameOf(feature, 2)});
        Map edges;
        TopExp::MapShapes(wires[0], TopAbs_EDGE, edges);
        for (int e = 1; e <= edges.Extent(); e++, p.side++)
            for (const TopoDS_Shape &g : mk.Generated(edges(e))) p.named.push_back({flat->Apply(g), nameOf(feature, p.side)});
        p.b.Add(p.all, outward(made));
        return p.result();
    });
}

static bool neat(const TopoDS_Shape &was, const TopoDS_Shape &now, const IMeshTools_Parameters &how) {
    draw(was, how, "Checking the result", 0.7f, 0.8f);
    draw(now, how, "Checking the result", 0.8f, 0.9f);
    const auto room = [](const TopoDS_Shape &s) {
        Bnd_Box b;
        TopLoc_Location l;
        for (TopExp_Explorer e(s, TopAbs_FACE); e.More(); e.Next()) {
            const auto t = BRep_Tool::Triangulation(TopoDS::Face(e.Current()), l);
            for (int k = 1; !t.IsNull() && k <= t->NbNodes(); k++) b.Add(t->Node(k).Transformed(l.Transformation()));
        }
        return b;
    };
    Bnd_Box all = room(was);
    all.Enlarge(2 * how.Deflection);
    const Bnd_Box made = room(now);
    if (made.IsVoid() || all.IsOut(made.CornerMin()) || all.IsOut(made.CornerMax())) return false;
    Map old, faces;
    TopExp::MapShapes(was, TopAbs_FACE, old), TopExp::MapShapes(now, TopAbs_FACE, faces);
    for (const TopoDS_Shape &f : faces) {
        if (old.Contains(f)) continue;
        GProp_GProps g;
        BRepGProp::SurfaceProperties(f, g);
        const double area = std::abs(g.Mass());
        if (std::abs(area - drawnArea(TopoDS::Face(f))) > 0.1 * area + 4 * how.Deflection * std::sqrt(area)) return false;
    }
    return true;
}

static double loosest(const TopoDS_Shape &s) {
    double most = 0;
    for (TopExp_Explorer e(s, TopAbs_EDGE); e.More(); e.Next()) most = std::max(most, BRep_Tool::Tolerance(TopoDS::Edge(e.Current())));
    return most;
}

extern "C" int cz_round_chain(const cz_shape *s, const int32_t *which, size_t count, void (*tell)(void *, int32_t), void *ctx) {
    return guard("Fillet", [&]() -> int {
        for (const auto &[part, some] : byPart(s, which, count, true)) {
            int first = 0;
            for (const auto &p : s->parts) {
                if (p.get() == part) break;
                first += int(p->edges.size());
            }
            Map chain;
            BRepFilletAPI_MakeFillet mk(part->shape);
            for (const TopoDS_Shape &e : some)
                if (!mk.Contour(TopoDS::Edge(e))) mk.Add(TopoDS::Edge(e));
            for (int c = 1; c <= mk.NbContours(); c++)
                for (int k = 1; k <= mk.NbEdges(c); k++) chain.Add(mk.Edge(c, k));
            for (size_t i = 0; i < part->edges.size(); i++)
                if (chain.Contains(part->edges[i])) tell(ctx, first + int32_t(i));
        }
        return 1;
    });
}

extern "C" cz_shape *cz_fillet(const cz_shape *s, const int32_t *which, size_t count, double r, int chamfer, uint32_t feature) {
    return guard(chamfer ? "Chamfer" : "Fillet", [&]() -> cz_shape * {
        if (r < 1e-4) return fail("The size is zero");
        const auto some = byPart(s, which, count, true);
        if (some.empty()) return fail("Its edges are gone");
        const char *const no = chamfer ? "The chamfer doesn't fit: make it smaller, or pick fewer edges" : "The rounding doesn't fit: make it smaller, or pick fewer edges";
        return changing(s, some, feature, [&](Changes &c, const Part &p, const std::vector<TopoDS_Shape> &edges) {
            NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> now;
            const auto pass = [&](TopoDS_Shape &shape, const std::vector<TopoDS_Shape> &some) {
                const auto finish = [&](auto &mk) {
                    mk.Build(heard());
                    check();
                    if (!mk.IsDone() || mk.Shape().IsNull()) return false;
                    for (int i = 1; i <= now.Extent(); i++) {
                        List next;
                        for (const TopoDS_Shape &f : now(i)) {
                            const List &many = mk.Modified(f);
                            if (many.IsEmpty() && !mk.IsDeleted(f)) next.Append(f);
                            for (const TopoDS_Shape &g : many) next.Append(g);
                        }
                        now(i) = next;
                    }
                    shape = mk.Shape();
                    return true;
                };
                if (chamfer) {
                    BRepFilletAPI_MakeChamfer mk(shape);
                    for (const TopoDS_Shape &e : some)
                        if (!mk.Contour(TopoDS::Edge(e))) mk.Add(r, TopoDS::Edge(e));
                    return finish(mk);
                }
                BRepFilletAPI_MakeFillet mk(shape);
                for (const TopoDS_Shape &e : some)
                    if (!mk.Contour(TopoDS::Edge(e))) mk.Add(r, TopoDS::Edge(e));
                return finish(mk);
            };
            NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> sides;
            TopExp::MapShapesAndAncestors(p.shape, TopAbs_EDGE, TopAbs_FACE, sides);
            const auto left = [&](const TopoDS_Shape &shape, const std::vector<TopoDS_Shape> &some) {
                std::vector<TopoDS_Shape> all;
                NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> beside;
                TopExp::MapShapesAndAncestors(shape, TopAbs_EDGE, TopAbs_FACE, beside);
                const auto from = [&](const TopoDS_Shape &f, const TopoDS_Shape &old) {
                    return now.Contains(old) && std::any_of(now.FindFromKey(old).begin(), now.FindFromKey(old).end(), [&](const TopoDS_Shape &g) { return g.IsSame(f); });
                };
                for (const TopoDS_Shape &e : some) {
                    const List &two = sides.FindFromKey(e);
                    if (two.Extent() != 2) continue;
                    for (int i = 1; i <= beside.Extent(); i++) {
                        const List &here = beside(i);
                        if (here.Extent() != 2 || !(from(here.First(), two.First()) && from(here.Last(), two.Last()) || from(here.First(), two.Last()) && from(here.Last(), two.First()))) continue;
                        const BRepAdaptor_Curve c(TopoDS::Edge(beside.FindKey(i)));
                        const gp_Pnt q = c.Value((c.FirstParameter() + c.LastParameter()) / 2);
                        BRepExtrema_DistShapeShape near(BRepBuilderAPI_MakeVertex(q).Vertex(), e);
                        if (near.IsDone() && near.Value() < 1e-4) all.push_back(beside.FindKey(i));
                    }
                }
                return all;
            };
            using Edges = std::vector<TopoDS_Shape>;
            std::vector<std::vector<Edges>> orders{{edges}};
            Edges in, out;
            for (const TopoDS_Shape &e : edges) {
                const List &two = sides.FindFromKey(e);
                const bool hollow = two.Extent() == 2 && ChFi3d::DefineConnectType(TopoDS::Edge(e), TopoDS::Face(two.First()), TopoDS::Face(two.Last()), 1e-4, true) == ChFiDS_Concave;
                (hollow ? in : out).push_back(e);
            }
            if (!in.empty() && !out.empty()) orders.push_back({in, out}), orders.push_back({out, in});
            if (edges.size() > 1 && edges.size() <= 24) {
                std::vector<Edges> one;
                for (const Edges *some : {&in, &out})
                    for (const TopoDS_Shape &e : *some) one.push_back({e});
                orders.push_back(one);
            }
            for (const auto &order : orders) {
                now.Clear();
                for (const TopoDS_Shape &f : p.faces) {
                    List own;
                    own.Append(f);
                    now.Add(f, own);
                }
                TopoDS_Shape made = p.shape;
                try {
                    bool well = true;
                    for (size_t i = 0; well && i < order.size(); i++) {
                        const Edges some = i ? left(made, order[i]) : order[i];
                        well = (i && some.empty() && order.size() > 2) || (!some.empty() && pass(made, some));
                    }
                    if (well && loosest(made) <= std::max(r / 10, 2 * loosest(p.shape)) && neat(p.shape, made, finenessOf(s)) && valid(made) && c.take(p, made, [&](const TopoDS_Shape &f) -> const List & { return now.FindFromKey(f); }, false)) return true;
                } catch (const Standard_Failure &) {
                }
            }
            return fail(no), false;
        });
    });
}

static bool facing(const TopoDS_Edge &e, const TopoDS_Face &f, gp_Dir &n) {
    double a, b;
    const auto line = BRep_Tool::CurveOnSurface(e, f, a, b);
    if (line.IsNull()) return false;
    const gp_Pnt2d p = line->Value((a + b) / 2);
    gp_Pnt o;
    gp_Vec u, v;
    BRepAdaptor_Surface(f, false).D1(p.X(), p.Y(), o, u, v);
    const gp_Vec w = u.Crossed(v);
    if (w.Magnitude() < 1e-12) return false;
    n = f.Orientation() == TopAbs_REVERSED ? w.Reversed() : w;
    return true;
}
static bool runsOn(const Part &p, const std::vector<TopoDS_Shape> &faces) {
    NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> sides;
    TopExp::MapShapesAndAncestors(p.shape, TopAbs_EDGE, TopAbs_FACE, sides);
    const auto chosen = [&](const TopoDS_Shape &f) { return std::any_of(faces.begin(), faces.end(), [&](const TopoDS_Shape &g) { return g.IsSame(f); }); };
    for (const TopoDS_Shape &f : faces)
        for (TopExp_Explorer e(f, TopAbs_EDGE); e.More(); e.Next())
            for (const TopoDS_Shape &g : sides.FindFromKey(e.Current())) {
                gp_Dir m, n;
                if (!chosen(g) && facing(TopoDS::Edge(e.Current()), TopoDS::Face(f), m) && facing(TopoDS::Edge(e.Current()), TopoDS::Face(g), n) && m.Dot(n) > 0.9998) return true;
            }
    return false;
}
static double tiltedAway(const std::vector<TopoDS_Shape> &faces, const gp_Pln &from, double angle) {
    double most = 0;
    for (const TopoDS_Shape &f : faces) {
        double far = 0;
        for (TopExp_Explorer v(f, TopAbs_VERTEX); v.More(); v.Next()) far = std::max(far, from.Distance(BRep_Tool::Pnt(TopoDS::Vertex(v.Current()))));
        GProp_GProps g;
        BRepGProp::SurfaceProperties(f, g);
        most += std::abs(g.Mass()) * far * std::tan(std::abs(angle));
    }
    return most;
}

extern "C" cz_shape *cz_draft(const cz_shape *s, const int32_t *which, size_t count, const double o[3], const double n[3], double angle, uint32_t feature) {
    return guard("Tilt", [&]() -> cz_shape * {
        const auto some = byPart(s, which, count, false);
        if (some.empty()) return fail("Its faces are gone");
        return changing(s, some, feature, [&](Changes &c, const Part &p, const std::vector<TopoDS_Shape> &faces) {
            const bool smooth = runsOn(p, faces);
            const char *const no = smooth ? "This face runs smoothly into the rounded ones beside it, so it can't be tilted alone: tilt first, then round the edges" : "The faces can't be tilted that far";
            BRepBuilderAPI_Copy own(p.shape); // a failed draft spoils the shape it was given
            BRepOffsetAPI_DraftAngle mk(own.Shape());
            for (const TopoDS_Shape &f : faces) {
                mk.Add(TopoDS::Face(own.ModifiedShape(f)), dir(n), angle, gp_Pln(pnt(o), dir(n)));
                if (!mk.AddDone()) return fail(smooth ? no : "This face can't be tilted: pick flat, round, or conical sides that stand on the plane"), false;
            }
            mk.Build(heard());
            check();
            if (!mk.IsDone() || mk.Shape().IsNull()) return fail(no), false;
            if (smooth && std::abs(volumeOf(mk.Shape()) - volumeOf(p.shape)) > 1.5 * tiltedAway(faces, gp_Pln(pnt(o), dir(n)), angle)) return fail(no), false;
            List now;
            const auto after = [&](const TopoDS_Shape &f) -> const List & {
                const TopoDS_Shape copy = own.ModifiedShape(f);
                now = mk.Modified(copy);
                if (now.IsEmpty()) now.Append(copy);
                return now;
            };
            if (!c.take(p, mk.Shape(), after, false)) return fail(no), false;
            return true;
        });
    });
}

using Pairs = NCollection_DataMap<TopoDS_Shape, TopoDS_Shape, TopTools_ShapeMapHasher>;

static bool faceted(const Part &p) {
    if (p.faces.Extent() < 60) return false;
    for (int i = 1; i <= p.faces.Extent(); i++)
        if (BRepAdaptor_Surface(TopoDS::Face(p.faces(i)), false).GetType() != GeomAbs_Plane) return false;
    return true;
}

template <class F> static TopoDS_Shape slid(const TopoDS_Shape &s, F by, Pairs &made) {
    BRep_Builder b;
    struct Side {
        gp_XYZ n;
        double off;
    };
    NCollection_DataMap<TopoDS_Shape, std::vector<Side>, TopTools_ShapeMapHasher> around;
    for (TopExp_Explorer f(s, TopAbs_FACE); f.More(); f.Next()) {
        const gp_Pln flat = BRepAdaptor_Surface(TopoDS::Face(f.Current()), true).Plane();
        gp_XYZ n = flat.Axis().Direction().XYZ();
        if ((f.Current().Orientation() == TopAbs_REVERSED) == flat.Direct()) n.Reverse();
        const double off = by(f.Current());
        for (TopExp_Explorer v(f.Current(), TopAbs_VERTEX); v.More(); v.Next()) {
            if (!around.IsBound(v.Current())) around.Bind(v.Current(), {});
            around.ChangeFind(v.Current()).push_back({n, off});
        }
    }
    const auto corner = [&](const TopoDS_Shape &was) -> TopoDS_Shape {
        if (made.IsBound(was)) return made.Find(was);
        const std::vector<Side> &sides = around.Find(was);
        gp_XYZ d(0, 0, 0), base[3];
        for (int k = 0; k < 3; k++) {
            double most = 1e-3;
            gp_XYZ way;
            const Side *next = nullptr;
            for (const Side &x : sides) {
                gp_XYZ q = x.n;
                for (int j = 0; j < k; j++) q -= base[j] * base[j].Dot(x.n);
                if (q.Modulus() > most) most = q.Modulus(), way = q, next = &x;
            }
            if (!next) break;
            base[k] = way / most;
            d += base[k] * ((next->off - next->n.Dot(d)) / most);
        }
        double left = 0;
        for (const Side &x : sides) left = std::max(left, std::abs(x.n.Dot(d) - x.off));
        const TopoDS_Vertex v = TopoDS::Vertex(was);
        if (left > 2e-3) return {};
        TopoDS_Vertex o;
        b.MakeVertex(o, BRep_Tool::Pnt(v).XYZ() + d, BRep_Tool::Tolerance(v) + left);
        made.Bind(was, o);
        return o;
    };
    const auto line = [&](const TopoDS_Edge &was) -> TopoDS_Shape {
        if (made.IsBound(was)) return made.Find(was);
        const TopoDS_Vertex p = TopExp::FirstVertex(was), q = TopExp::LastVertex(was);
        const TopoDS_Shape a = corner(p), z = corner(q);
        if (a.IsNull() || z.IsNull()) return {};
        const gp_Pnt from = BRep_Tool::Pnt(TopoDS::Vertex(a)), to = BRep_Tool::Pnt(TopoDS::Vertex(z));
        if (gp_Vec(from, to).Dot(gp_Vec(BRep_Tool::Pnt(p), BRep_Tool::Pnt(q))) <= 0) return {};
        BRepBuilderAPI_MakeEdge mk(TopoDS::Vertex(a.Oriented(TopAbs_FORWARD)), TopoDS::Vertex(z.Oriented(TopAbs_FORWARD)));
        if (!mk.IsDone()) return {};
        b.UpdateEdge(mk.Edge(), std::max(BRep_Tool::Tolerance(was), std::max(BRep_Tool::Tolerance(TopoDS::Vertex(a)), BRep_Tool::Tolerance(TopoDS::Vertex(z)))));
        made.Bind(was, mk.Edge());
        return mk.Edge();
    };
    TopoDS_Compound all;
    b.MakeCompound(all);
    for (TopExp_Explorer x(s, TopAbs_SOLID); x.More(); x.Next()) {
        TopoDS_Solid solid;
        b.MakeSolid(solid);
        for (TopExp_Explorer h(x.Current(), TopAbs_SHELL); h.More(); h.Next()) {
            TopoDS_Shell shell;
            b.MakeShell(shell);
            for (TopExp_Explorer f(h.Current(), TopAbs_FACE); f.More(); f.Next()) {
                const TopoDS_Face was = TopoDS::Face(f.Current());
                gp_Pln flat = BRepAdaptor_Surface(was, true).Plane();
                gp_XYZ n = flat.Axis().Direction().XYZ();
                if ((was.Orientation() == TopAbs_REVERSED) == flat.Direct()) n.Reverse();
                flat.Translate(gp_Vec(n * by(was)));
                TopoDS_Face face;
                b.MakeFace(face, new Geom_Plane(flat), BRep_Tool::Tolerance(was));
                for (TopoDS_Iterator w(was.Oriented(TopAbs_FORWARD)); w.More(); w.Next()) {
                    TopoDS_Wire wire;
                    b.MakeWire(wire);
                    for (TopoDS_Iterator e(w.Value().Oriented(TopAbs_FORWARD)); e.More(); e.Next()) {
                        const TopoDS_Shape now = line(TopoDS::Edge(e.Value().Oriented(TopAbs_FORWARD)));
                        if (now.IsNull()) return {};
                        b.Add(wire, now.Oriented(e.Value().Orientation()));
                    }
                    wire.Closed(true);
                    b.Add(face, wire.Oriented(w.Value().Orientation()));
                }
                made.Bind(was, face);
                b.Add(shell, face.Oriented(was.Orientation()));
            }
            shell.Closed(true);
            b.Add(solid, shell);
        }
        b.Add(all, solid);
    }
    return valid(all) ? TopoDS_Shape(all) : TopoDS_Shape();
}

// Whether the walls are as thick as asked, and only where asked
static bool walled(const Part &p, const Map &open, const TopoDS_Shape &made, double wall) {
    const double thick = std::abs(wall), slack = 1e-3 + 0.02 * thick;
    TopoDS_Compound kept, away;
    BRep_Builder b;
    b.MakeCompound(kept), b.MakeCompound(away);
    for (const TopoDS_Shape &f : p.faces) b.Add(open.Contains(f) ? away : kept, f);
    const auto far = [](const gp_Pnt &q, const TopoDS_Shape &s) {
        BRepExtrema_DistShapeShape d(BRepBuilderAPI_MakeVertex(q).Vertex(), s);
        return d.IsDone() ? d.Value() : 1e9;
    };
    const auto rim = [&](const TopoDS_Shape &f, const gp_Pnt &q) {
        const BRepAdaptor_Surface u(TopoDS::Face(f));
        return u.GetType() == GeomAbs_Plane && std::any_of(open.begin(), open.end(), [&](const TopoDS_Shape &g) {
            const BRepAdaptor_Surface v(TopoDS::Face(g));
            return v.GetType() == GeomAbs_Plane && v.Plane().Axis().IsParallel(u.Plane().Axis(), 1e-6) && v.Plane().Distance(q) < 1e-4;
        });
    };
    // Where an open face ran smoothly into a round one, the opening ends straight
    const auto lip = [&](const gp_Pnt &q, double k) {
        return std::any_of(open.begin(), open.end(), [&](const TopoDS_Shape &g) {
            const BRepAdaptor_Surface v(TopoDS::Face(g));
            return v.GetType() == GeomAbs_Plane && std::abs(v.Plane().Distance(q) - k) < slack;
        });
    };
    Map faces;
    TopExp::MapShapes(made, TopAbs_FACE, faces);
    const int most = 80;
    if (faces.Extent() > 4 * p.faces.Extent() + 8) return false;
    BRepClass3d_SolidClassifier was(p.shape), now(made);
    for (int i = 1; i <= std::min(faces.Extent(), most); i++) {
        check();
        if (p.faces.Contains(faces(i))) {
            if (open.Contains(faces(i))) return false;
            continue;
        }
        gp_Pnt q;
        if (!within(TopoDS::Face(faces(i)), q)) continue;
        const double k = far(q, kept);
        if (k < slack) continue;
        if (k > 3 * thick) return false;
        if (rim(faces(i), q)) continue;
        if (k < thick - slack && !lip(q, k)) return false;
        was.Perform(q, 1e-6);
        if (was.State() == (wall > 0 ? TopAbs_OUT : TopAbs_IN)) return false;
    }
    for (int i = 1; i <= std::min(p.faces.Extent(), most); i++) {
        check();
        gp_Pnt q;
        gp_Dir n;
        const TopoDS_Face f = TopoDS::Face(p.faces(i));
        if (!within(f, q) || !normalAt(f, q, n)) continue;
        if (!open.Contains(f)) {
            now.Perform(q.Translated(gp_Vec(n) * (-wall / 2)), 1e-6);
            if (now.State() == TopAbs_OUT && (wall > 0 || !open.Extent() || far(q, away) > thick)) return false;
        } else {
            if (far(q, kept) < 3 * thick) continue;
            now.Perform(q.Translated(gp_Vec(n) * (-wall / 2)), 1e-6);
            if (now.State() == TopAbs_IN) return false;
        }
    }
    return true;
}
static TopoDS_Shape solidOf(const TopoDS_Shape &s) {
    if (s.IsNull() || s.ShapeType() == TopAbs_SOLID) return s.IsNull() ? s : outward(s);
    TopExp_Explorer only(s, TopAbs_SOLID);
    if (only.More()) {
        const TopoDS_Shape one = only.Current();
        only.Next();
        return only.More() ? TopoDS_Shape() : outward(one);
    }
    TopoDS_Shape shell;
    for (TopExp_Explorer e(s, TopAbs_SHELL); e.More(); e.Next()) {
        if (!shell.IsNull()) return {};
        shell = e.Current();
    }
    if (shell.IsNull()) return {};
    TopoDS_Solid q;
    BRep_Builder b;
    b.MakeSolid(q);
    b.Add(q, shell);
    return outward(q);
}
static TopoDS_Shape resized(const TopoDS_Shape &s, double by, const Map &open, double other, Clock::time_point end) {
    BRepOffset_MakeOffset mk;
    mk.Initialize(s, by, 1e-4, BRepOffset_Skin, false, false, GeomAbs_Intersection);
    for (const TopoDS_Shape &f : open) mk.SetOffsetOnFace(TopoDS::Face(f), other);
    mk.MakeOffsetShape(heard(end));
    check();
    return mk.IsDone() ? solidOf(mk.Shape()) : TopoDS_Shape();
}
static bool upright(const Part &p, const TopoDS_Face &f) {
    NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> sides;
    TopExp::MapShapesAndAncestors(p.shape, TopAbs_EDGE, TopAbs_FACE, sides);
    for (TopExp_Explorer e(f, TopAbs_EDGE); e.More(); e.Next())
        for (const TopoDS_Shape &g : sides.FindFromKey(e.Current())) {
            gp_Dir m, n;
            if (g.IsSame(f) || BRep_Tool::Degenerated(TopoDS::Edge(e.Current()))) continue;
            if (!facing(TopoDS::Edge(e.Current()), f, m) || !facing(TopoDS::Edge(e.Current()), TopoDS::Face(g), n) || (std::abs(m.Dot(n)) > 1e-4 && m.Dot(n) < 1 - 1e-6)) return false;
        }
    return true;
}
// The hollow, or the grown body, carried through the open faces
static TopoDS_Shape carried(const Part &p, const Map &open, TopoDS_Shape s, double wall) {
    for (const TopoDS_Shape &x : open) {
        const TopoDS_Face f = TopoDS::Face(x);
        const BRepAdaptor_Surface u(f);
        gp_Pnt q;
        gp_Dir n;
        if (u.GetType() != GeomAbs_Plane || !within(f, q) || !normalAt(f, q, n) || !upright(p, f)) return {};
        const gp_Pln level(q.Translated(gp_Vec(n) * -wall), n);
        List all, tools;
        all.Append(s);
        for (TopExp_Explorer e(s, TopAbs_FACE); e.More(); e.Next()) {
            const BRepAdaptor_Surface v(TopoDS::Face(e.Current()));
            gp_Pnt at;
            gp_Dir m;
            if (v.GetType() != GeomAbs_Plane || !v.Plane().Axis().Direction().IsParallel(n, 1e-6) || level.Distance(v.Plane().Location()) > 1e-4) continue;
            if (!within(TopoDS::Face(e.Current()), at) || !normalAt(TopoDS::Face(e.Current()), at, m) || m.Dot(n) < 0) continue;
            BRepExtrema_DistShapeShape over(BRepBuilderAPI_MakeVertex(at.Translated(gp_Vec(n) * wall)).Vertex(), f);
            if (!over.IsDone() || over.Value() > 2 * std::abs(wall)) continue;
            tools.Append(outward(BRepPrimAPI_MakePrism(e.Current(), gp_Vec(n) * (wall > 0 ? 2 * wall : wall)).Shape()));
        }
        if (tools.IsEmpty()) return {};
        const auto run = [&](auto &op) {
            op.SetArguments(all);
            op.SetTools(tools);
            op.Build(heard());
            check();
            if (!op.IsDone() || op.HasErrors()) return TopoDS_Shape();
            op.SimplifyResult();
            return op.Shape();
        };
        if (wall > 0) {
            BRepAlgoAPI_Fuse op;
            s = run(op);
        } else {
            BRepAlgoAPI_Cut op;
            s = run(op);
        }
        if (s.IsNull()) return {};
    }
    return s;
}

// One side of a duct: s runs around it, t from one end to the other
struct Side {
    BRepAdaptor_Surface u;
    bool flat = false, swapped = false, back_s = false, back_t = false;
    double lo[2], hi[2], sign = 1, by = 0;
    gp_Pnt corner[4];

    void at(double s, double t, gp_Pnt &p, gp_Vec &n) const {
        gp_Vec a, b;
        if (flat) {
            const gp_XYZ x = corner[0].XYZ() * (1 - s) + corner[1].XYZ() * s, y = corner[2].XYZ() * (1 - s) + corner[3].XYZ() * s;
            p = gp_Pnt(x * (1 - t) + y * t);
            n = gp_Vec(u.Plane().Axis().Direction()) * sign;
            return;
        }
        double q[2] = {back_s ? 1 - s : s, back_t ? 1 - t : t};
        if (swapped) std::swap(q[0], q[1]);
        u.D1(lo[0] + (hi[0] - lo[0]) * q[0], lo[1] + (hi[1] - lo[1]) * q[1], p, a, b);
        n = a.Crossed(b);
        if (n.Magnitude() < 1e-14) throw Standard_Failure("No normal");
        n = n.Normalized() * sign;
    }
    bool fit(const TopoDS_Face &f) {
        u.Initialize(f);
        gp_Pnt q, p;
        gp_Dir out;
        gp_Vec n;
        if (!within(f, q) || !normalAt(f, q, out)) return false;
        flat = u.GetType() == GeomAbs_Plane;
        if (flat) {
            sign = u.Plane().Axis().Direction().Dot(out) > 0 ? 1 : -1;
            return true;
        }
        BRepTools::UVBounds(f, lo[0], hi[0], lo[1], hi[1]);
        for (int k = 0; k < 8; k++) {
            swapped = k & 1, back_s = k & 2, back_t = k & 4;
            bool all = true;
            for (int c = 0; all && c < 4; c++) at(c & 1, c >> 1, p, n), all = p.Distance(corner[c]) < 1e-4;
            if (!all) continue;
            GeomAPI_ProjectPointOnSurf near(q, BRep_Tool::Surface(f));
            if (near.NbPoints() < 1) return false;
            double a, b;
            near.LowerDistanceParameters(a, b);
            gp_Vec x, y;
            u.D1(a, b, p, x, y);
            sign = x.Crossed(y).Dot(out) > 0 ? 1 : -1;
            return true;
        }
        return false;
    }
};
// The hollow of a duct between two flat ends, slice by slice
static TopoDS_Shape funnel(const Part &p, const Map &open, double wall, NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> &rings, bool &core) {
    const int around = 17, slices = 13;
    NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> beside, corners;
    TopExp::MapShapesAndAncestors(p.shape, TopAbs_EDGE, TopAbs_FACE, beside);
    TopExp::MapShapesAndAncestors(p.shape, TopAbs_VERTEX, TopAbs_EDGE, corners);
    bool free = false;
    for (const TopoDS_Shape &f : p.faces) free = free || BRepAdaptor_Surface(TopoDS::Face(f)).GetType() >= GeomAbs_BezierSurface;
    if (!free || p.faces.Extent() < 3 || p.faces.Extent() > 40) return {};
    TopoDS_Face ends[2];
    std::vector<Side> sides;
    gp_Pnt o, q;
    gp_Dir n, m;
    for (const TopoDS_Shape &x : p.faces) {
        const TopoDS_Face f = TopoDS::Face(x);
        if (BRepAdaptor_Surface(f).GetType() != GeomAbs_Plane) continue;
        std::vector<Side> all;
        TopoDS_Face other;
        bool aside = false;
        int loops = 0;
        for (TopoDS_Iterator w(f); w.More(); w.Next()) loops++;
        bool fits = loops == 1;
        for (BRepTools_WireExplorer e(BRepTools::OuterWire(f), f); fits && e.More(); e.Next()) {
            const TopoDS_Edge edge = e.Current();
            const List &two = beside.FindFromKey(edge);
            fits = two.Extent() == 2;
            if (!fits) break;
            const TopoDS_Face g = TopoDS::Face(two.First().IsSame(f) ? two.Last() : two.First());
            const TopoDS_Vertex a = TopExp::FirstVertex(edge, true), b = TopExp::LastVertex(edge, true);
            TopoDS_Edge far;
            int count = 0;
            TopoDS_Vertex c, d;
            for (TopExp_Explorer i(g, TopAbs_EDGE); i.More(); i.Next(), count++) {
                const TopoDS_Edge h = TopoDS::Edge(i.Current());
                const TopoDS_Vertex v = TopExp::FirstVertex(h), w = TopExp::LastVertex(h);
                if (h.IsSame(edge)) continue;
                if (v.IsSame(a) || w.IsSame(a)) c = v.IsSame(a) ? w : v;
                else if (v.IsSame(b) || w.IsSame(b)) d = v.IsSame(b) ? w : v;
                else far = h;
            }
            if (a.IsSame(b)) d = c;
            fits = count == 4 && !far.IsNull() && !c.IsNull() && !d.IsNull();
            if (!fits) break;
            const List &there = beside.FindFromKey(far);
            fits = there.Extent() == 2;
            if (!fits) break;
            const TopoDS_Face last = TopoDS::Face(there.First().IsSame(g) ? there.Last() : there.First());
            fits = other.IsNull() || other.IsSame(last);
            other = last;
            Side s;
            const TopoDS_Vertex *at[] = {&a, &b, &c, &d};
            for (int i = 0; i < 4; i++) s.corner[i] = BRep_Tool::Pnt(*at[i]);
            fits = fits && s.fit(g);
            s.by = !open.Contains(g) ? wall : wall > 0 ? -0.3 * wall : 0;
            aside = aside || open.Contains(g);
            all.push_back(s);
        }
        if (!fits || other.IsNull() || int(all.size()) != p.faces.Extent() - 2 || BRepAdaptor_Surface(other).GetType() != GeomAbs_Plane) continue;
        if (!within(f, o) || !normalAt(f, o, n) || !within(other, q) || !normalAt(other, q, m) || !n.IsOpposite(m, 1e-6)) continue;
        ends[0] = f, ends[1] = other, sides = all, core = aside;
        break;
    }
    if (sides.empty()) return {};
    const gp_Vec up = gp_Vec(n).Reversed(), x = gp_Ax2(o, up).XDirection(), y = up.Crossed(x);
    const double tall = gp_Vec(o, q).Dot(up), past = core && wall > 0 ? -0.3 * wall : 0, from = open.Contains(ends[0]) ? past : wall, to = tall - (open.Contains(ends[1]) ? past : wall);
    if (to - from < 1e-3) return {};

    const auto on = [&](const Side &side, double s, double h) {
        const auto high = [&](double t, gp_Pnt &at) {
            gp_Vec out;
            side.at(s, t, at, out);
            at.Translate(out * -side.by);
            return gp_Vec(o, at).Dot(up) - h;
        };
        gp_Pnt at;
        double t0 = h / tall, t1 = t0 + 1e-3, a = high(t0, at), b = high(t1, at);
        for (int i = 0; i < 40 && std::abs(b) > 1e-9; i++) {
            if (std::abs(b - a) < 1e-15) throw Standard_Failure("Level");
            const double t2 = std::clamp(t1 - b * (t1 - t0) / (b - a), -1.0, 2.0);
            t0 = t1, a = b, t1 = t2, b = high(t1, at);
        }
        if (std::abs(b) > 1e-7) throw Standard_Failure("Level");
        return at;
    };
    const size_t count = sides.size();
    BRepOffsetAPI_ThruSections mk(true, false, 1e-5);
    mk.CheckCompatibility(false);
    for (int k = 0; k < slices; k++) {
        check();
        const double h = from + (to - from) * (1 - std::cos(M_PI * k / (slices - 1))) / 2;
        std::vector<gp_Pnt> knots(count);
        std::vector<double> first(count), last(count);
        for (size_t i = 0; i < count; i++) {
            const Side &a = sides[i], &b = sides[(i + 1) % count];
            double s = 1, r = 0;
            const double step = 1e-5;
            for (int turn = 0;; turn++) {
                const gp_Pnt pa = on(a, s, h), pb = on(b, r, h);
                const gp_Vec gap(pa, pb), da = gp_Vec(pa, on(a, s + step, h)) / step, db = gp_Vec(pb, on(b, r + step, h)) / step;
                const double e = gap.Dot(x), f = gap.Dot(y), ax = da.Dot(x), ay = da.Dot(y), bx = db.Dot(x), by = db.Dot(y);
                const double det = ay * bx - ax * by;
                knots[i] = pa.Translated(gap / 2);
                if (gap.Magnitude() < 1e-7) break;
                if (std::abs(det) < 1e-4 * da.Magnitude() * db.Magnitude()) {
                    if (gap.Magnitude() > 1e-3) return {};
                    break;
                }
                if (turn > 30) return {};
                s += (bx * f - by * e) / det, r += (ax * f - ay * e) / det;
                if (std::abs(s - 1) > 3 || std::abs(r) > 3) return {};
            }
            last[i] = s, first[(i + 1) % count] = r;
        }
        std::vector<TopoDS_Vertex> v;
        for (const gp_Pnt &a : knots) v.push_back(BRepBuilderAPI_MakeVertex(a));
        BRepBuilderAPI_MakeWire wire;
        for (size_t i = 0; i < count; i++) {
            const size_t before = (i + count - 1) % count;
            if (last[i] - first[i] < 0.02) return {};
            Handle(NCollection_HArray1<gp_Pnt>) all = new NCollection_HArray1<gp_Pnt>(1, around);
            Handle(NCollection_HArray1<double>) when = new NCollection_HArray1<double>(1, around);
            for (int j = 0; j < around; j++) {
                const double f = double(j) / (around - 1);
                all->SetValue(j + 1, j == 0 ? knots[before] : j == around - 1 ? knots[i] : on(sides[i], first[i] + (last[i] - first[i]) * f, h));
                when->SetValue(j + 1, f);
            }
            GeomAPI_Interpolate line(all, when, false, 1e-7);
            line.Perform();
            if (!line.IsDone()) return {};
            wire.Add(BRepBuilderAPI_MakeEdge(line.Curve(), v[before], v[i], 0, 1).Edge());
        }
        if (!wire.IsDone()) return {};
        mk.AddWire(wire.Wire());
    }
    mk.Build(heard());
    check();
    if (!mk.IsDone()) return {};
    const TopoDS_Shape other = solidOf(mk.Shape());
    if (other.IsNull() || !valid(other)) return {};
    if (core) return other;
    const TopoDS_Shape &outer = wall > 0 ? p.shape : other, &inner = wall > 0 ? other : p.shape;
    TopoDS_Face caps[2] = {TopoDS::Face(mk.FirstShape()), TopoDS::Face(mk.LastShape())};
    BRep_Builder b;
    TopoDS_Shell shells[2];
    b.MakeShell(shells[0]), b.MakeShell(shells[1]);
    const auto opened = [&](const TopoDS_Shape &f) {
        for (int i = 0; i < 2; i++)
            if (open.Contains(ends[i]) && (f.IsSame(ends[i]) || f.IsSame(caps[i]))) return true;
        return false;
    };
    for (TopExp_Explorer e(outer, TopAbs_FACE); e.More(); e.Next())
        if (!opened(e.Current())) b.Add(shells[0], e.Current());
    TopoDS_Shell &inside = open.IsEmpty() ? shells[1] : shells[0];
    for (TopExp_Explorer e(inner, TopAbs_FACE); e.More(); e.Next())
        if (!opened(e.Current())) b.Add(inside, e.Current().Reversed());
    for (int i = 0; i < 2; i++) {
        if (!open.Contains(ends[i])) continue;
        const gp_Pln level = i ? gp_Pln(q, m) : gp_Pln(o, n);
        BRepBuilderAPI_MakeFace ring(level, BRepTools::OuterWire(wall > 0 ? ends[i] : caps[i]));
        if (!ring.IsDone()) return {};
        ring.Add(BRepTools::OuterWire(wall > 0 ? caps[i] : ends[i]));
        ShapeFix_Face fix(ring.Face());
        fix.FixOrientation();
        TopoDS_Face face = fix.Face();
        gp_Pnt at;
        gp_Dir out;
        if (!within(face, at) || !normalAt(face, at, out)) return {};
        if (out.Dot(level.Axis().Direction()) < 0) face.Reverse();
        b.Add(shells[0], face);
        List one;
        one.Append(face);
        rings.Add(ends[i], one);
    }
    TopoDS_Solid made;
    b.MakeSolid(made);
    shells[0].Closed(true);
    b.Add(made, shells[0]);
    if (open.IsEmpty()) shells[1].Closed(true), b.Add(made, shells[1]);
    return made;
}

extern "C" cz_shape *cz_shell(const cz_shape *s, const int32_t *which, size_t count, int32_t body, double wall, uint32_t feature) {
    return guard("Shell", [&]() -> cz_shape * {
        if (std::abs(wall) < 1e-4) return fail("The wall has no thickness");
        auto some = byPart(s, which, count, false);
        if (some.empty() && body >= 0 && size_t(body) < s->parts.size()) some[s->parts[body].get()] = {};
        if (some.empty()) return fail("Its faces are gone");
        return changing(s, some, feature, [&](Changes &c, const Part &p, const std::vector<TopoDS_Shape> &faces) {
            const bool round = std::any_of(faces.begin(), faces.end(), [](const TopoDS_Shape &f) { return BRepAdaptor_Surface(TopoDS::Face(f)).GetType() != GeomAbs_Plane; });
            const char *const no = round ? "This curved side can't be left open. Choose a flat face, such as an end" : "The walls don't fit: make them thinner, or leave other faces open";
            try {
                if (sleeve(c, p, faces, wall, feature)) return true;
            } catch (const Standard_Failure &) {
            }
            if (faceted(p)) {
                Map open;
                for (const TopoDS_Shape &f : faces) open.Add(f);
                Pairs made;
                const TopoDS_Shape other = slid(p.shape, [&](const TopoDS_Shape &f) { return open.Contains(f) ? 0 : -wall; }, made);
                const double was = volumeOf(p.shape), now = other.IsNull() ? 0 : volumeOf(other);
                if (now > 1e-9 && (wall > 0) == (now < was)) {
                    BRepAlgoAPI_Cut cut(wall > 0 ? p.shape : other, wall > 0 ? other : p.shape, heard());
                    check();
                    if (cut.IsDone() && c.take(p, cut.Shape(), [&](const TopoDS_Shape &f) -> const List & { return cut.Modified(f); }, false)) return true;
                }
                if (p.faces.Extent() >= 300) return fail("This shape has too many flat faces for walls of this thickness"), false;
            }
            Map open;
            for (const TopoDS_Shape &f : faces) open.Add(f);
            const double was = volumeOf(p.shape);
            bool loose = false;
            const auto good = [&](const TopoDS_Shape &made) {
                if (made.IsNull()) return false;
                const double now = std::abs(volumeOf(made));
                if (solidOf(made).IsNull()) return loose = valid(made), false;
                if (now < 1e-9 || (wall > 0 && now > was * (1 - 1e-6)) || !valid(made)) return false;
                const auto shown = std::unique_ptr<cz_shape>(make(made));
                draw(made, finenessOf(shown.get()), "Checking the result", 0.7f, 0.9f);
                // Some faults show only once meshed
                return valid(made) && walled(p, open, made, wall);
            };
            const auto apart = [&](const TopoDS_Shape &other) {
                if (other.IsNull() || !valid(other)) return false;
                BRepAlgoAPI_Cut cut(wall > 0 ? p.shape : other, wall > 0 ? other : p.shape, heard());
                check();
                return cut.IsDone() && !cut.HasErrors() && good(cut.Shape()) && c.take(p, cut.Shape(), [&](const TopoDS_Shape &f) -> const List & { return cut.Modified(f); }, false);
            };
            const auto end = Clock::now() + std::chrono::milliseconds(1000 + 200 * p.faces.Extent());
            try {
                NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> rings;
                const List none;
                bool core = false;
                const TopoDS_Shape made = funnel(p, open, wall, rings, core);
                if (core ? apart(made) : good(made) && c.take(p, made, [&](const TopoDS_Shape &f) -> const List & { return rings.Contains(f) ? rings.FindFromKey(f) : none; }, true)) return true;
            } catch (const Standard_Failure &) {
            }
            for (int way = faces.empty() ? 1 : 0; way < 4; way++) {
                try {
                    if (way == 0) {
                        List some;
                        for (const TopoDS_Shape &f : faces) some.Append(f);
                        BRepOffsetAPI_MakeThickSolid mk;
                        mk.MakeThickSolidByJoin(p.shape, some, -wall, 1e-4, BRepOffset_Skin, false, false, GeomAbs_Intersection, false, heard(end));
                        check();
                        if (mk.IsDone() && !mk.Shape().IsNull() && good(outward(mk.Shape())) && c.take(p, outward(mk.Shape()), [&](const TopoDS_Shape &f) -> const List & { return mk.Modified(f); }, true)) return true;
                    } else if (way == 1) {
                        if (apart(resized(p.shape, -wall, open, wall > 0 ? wall : 0, end))) return true;
                    } else if (way == 2) {
                        if (wall > 0 && !faces.empty() && apart(resized(p.shape, -wall, open, 0, end))) return true;
                    } else if (!faces.empty()) {
                        const TopoDS_Shape other = resized(p.shape, -wall, {}, 0, end);
                        if (!other.IsNull() && apart(carried(p, open, other, wall))) return true;
                    }
                } catch (const Standard_Failure &) {
                }
                if (Clock::now() > end) break;
            }
            return fail(loose && !round ? "With this face open, the walls would come apart. Leave another face open" : no), false;
        });
    });
}

static bool straightHoles(const Part &p, const std::vector<TopoDS_Shape> &faces) {
    NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> sides;
    TopExp::MapShapesAndAncestors(p.shape, TopAbs_EDGE, TopAbs_FACE, sides);
    for (const TopoDS_Shape &f : faces) {
        const BRepAdaptor_Surface u(TopoDS::Face(f), true);
        if (u.GetType() != GeomAbs_Cylinder) return false;
        for (TopExp_Explorer e(f, TopAbs_EDGE); e.More(); e.Next())
            for (const TopoDS_Shape &g : sides.FindFromKey(e.Current())) {
                if (g.IsSame(f)) continue;
                const BRepAdaptor_Surface v(TopoDS::Face(g), true);
                if (v.GetType() != GeomAbs_Plane || !v.Plane().Axis().IsParallel(u.Cylinder().Axis(), 1e-6)) return false;
            }
    }
    return true;
}

extern "C" cz_shape *cz_push(const cz_shape *s, const int32_t *which, size_t count, double by, uint32_t feature) {
    return guard("Push/pull", [&]() -> cz_shape * {
        if (std::abs(by) < 1e-6) return fail("The distance is zero");
        const auto some = byPart(s, which, count, false);
        if (some.empty()) return fail("Its faces are gone");
        return changing(s, some, feature, [&](Changes &c, const Part &p, const std::vector<TopoDS_Shape> &faces) {
            const double was = volumeOf(p.shape);
            double area = 0;
            for (const TopoDS_Shape &f : faces) {
                GProp_GProps g;
                BRepGProp::SurfaceProperties(f, g);
                area += std::abs(g.Mass());
            }
            const auto likely = [&](const TopoDS_Shape &x) {
                if (x.IsNull() || !TopExp_Explorer(x, TopAbs_SOLID).More()) return false;
                const double off = volumeOf(x) - was;
                return off * by > 0 && std::abs(off) < 4 * area * std::abs(by) + 1e-6;
            };
            const bool flat = faceted(p);
            if (flat) {
                Map moved;
                for (const TopoDS_Shape &f : faces) moved.Add(f);
                Pairs made;
                const TopoDS_Shape now = slid(p.shape, [&](const TopoDS_Shape &f) { return moved.Contains(f) ? by : 0; }, made);
                List one;
                const auto after = [&](const TopoDS_Shape &f) -> const List & {
                    one.Clear();
                    if (made.IsBound(f)) one.Append(made.Find(f));
                    return one;
                };
                if (likely(now) && c.take(p, now, after, false)) return true;
            }
            if (!straightHoles(p, faces) && (!flat || p.faces.Extent() < 300)) try {
                BRepOffset_MakeOffset mk(p.shape, 0, 1e-4, BRepOffset_Skin, false, false, GeomAbs_Intersection);
                for (const TopoDS_Shape &f : faces) mk.SetOffsetOnFace(TopoDS::Face(f), by);
                mk.MakeOffsetShape(heard());
                check();
                if (mk.IsDone() && !mk.Shape().IsNull()) {
                    TopoDS_Shape made = mk.Shape();
                    if (made.ShapeType() == TopAbs_SHELL) {
                        TopoDS_Solid q;
                        BRep_Builder b;
                        b.MakeSolid(q);
                        b.Add(q, made);
                        made = q;
                    }
                    made = outward(made);
                    const auto after = [&](const TopoDS_Shape &f) -> const List & {
                        const List &m = mk.Modified(f);
                        return m.IsEmpty() ? mk.Generated(f) : m;
                    };
                    if (likely(made) && c.take(p, made, after, false)) return true;
                }
            } catch (const Standard_Failure &) {
            }
            TopoDS_Shape now = p.shape;
            List args, tools;
            args.Append(p.shape);
            for (const TopoDS_Shape &f : faces) {
                BRepOffset_MakeOffset mk;
                mk.Initialize(f, by, 1e-4, BRepOffset_Skin, false, false, GeomAbs_Intersection, true);
                mk.MakeOffsetShape(heard());
                check();
                if (!mk.IsDone() || mk.Shape().IsNull()) return fail("This face can't be moved that far"), false;
                tools.Append(outward(mk.Shape()));
            }
            std::unique_ptr<BRepAlgoAPI_BooleanOperation> o;
            if (by > 0) o = std::make_unique<BRepAlgoAPI_Fuse>();
            else o = std::make_unique<BRepAlgoAPI_Cut>();
            o->SetArguments(args);
            o->SetTools(tools);
            o->Build(heard());
            check();
            if (!o->IsDone() || o->HasErrors()) return fail("This face can't be moved that far"), false;
            o->SimplifyResult(true, true, 1e-4);
            if (!likely(o->Shape()) || !c.take(p, o->Shape(), [&](const TopoDS_Shape &f) -> const List & { return o->Modified(f); }, false)) return fail("This face can't be moved that far"), false;
            return true;
        });
    });
}

extern "C" cz_shape *cz_split(const cz_shape *s, const int32_t *bodies, size_t count, const cz_frame *frame, int32_t face, int keep, uint32_t feature) {
    return guard("Split", [&]() -> cz_shape * {
        TopoDS_Face curved;
        if (face >= 0) {
            const auto [part, index] = s->where(face);
            if (!part) return fail("The face to cut with is gone");
            curved = TopoDS::Face(part->faces(index + 1));
        }
        const std::set<int32_t> some(bodies, bodies + count);
        Changes c(feature);
        bool any = false;
        for (size_t i = 0; i < s->parts.size(); i++) {
            check();
            const auto &p = s->parts[i];
            if (count && !some.count(int32_t(i))) {
                c.out->parts.push_back(p);
                continue;
            }
            Bnd_Box box = boxOf(p->shape);
            const double far = 2 * std::sqrt(box.SquareExtent()) + 10;
            double lo[3], hi[3];
            box.Get(lo[0], lo[1], lo[2], hi[0], hi[1], hi[2]);
            const gp_Pnt middle((lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2);
            TopoDS_Face knife;
            gp_Pln plane(pnt(frame->o), dir(frame->n));
            if (curved.IsNull()) {
                plane.SetLocation(middle.Translated(gp_Vec(plane.Axis().Direction()) * -gp_Vec(plane.Location(), middle).Dot(plane.Axis().Direction())));
                knife = BRepBuilderAPI_MakeFace(plane, -far, far, -far, far).Face();
            } else {
                knife = extended(curved, middle, far);
            }
            List args, tools;
            args.Append(p->shape);
            tools.Append(knife);
            BRepAlgoAPI_Splitter split;
            split.SetArguments(args);
            split.SetTools(tools);
            split.SetNonDestructive(true);
            split.Build(heard());
            check();
            if (!split.IsDone() || split.HasErrors()) return fail("This body can't be split there");
            BRep_Builder b;
            TopoDS_Compound kept;
            b.MakeCompound(kept);
            int pieces = 0, left = 0;
            for (TopExp_Explorer e(split.Shape(), TopAbs_SOLID); e.More(); e.Next(), pieces++) {
                bool front = true;
                if (keep) {
                    GProp_GProps g;
                    BRepGProp::VolumeProperties(e.Current(), g);
                    if (curved.IsNull()) {
                        front = gp_Vec(plane.Location(), g.CentreOfMass()).Dot(gp_Vec(plane.Axis().Direction())) > 0;
                    } else {
                        double at = 0, size = 0;
                        const Handle(Geom_Surface) u = BRep_Tool::Surface(knife);
                        for (TopExp_Explorer q(e.Current(), TopAbs_VERTEX); q.More(); q.Next()) {
                            const gp_Pnt v = BRep_Tool::Pnt(TopoDS::Vertex(q.Current()));
                            GeomAPI_ProjectPointOnSurf on(v, u);
                            if (on.NbPoints() < 1 || on.LowerDistance() < std::abs(size)) continue;
                            double a, d;
                            on.LowerDistanceParameters(a, d);
                            gp_Pnt w;
                            gp_Vec x, y;
                            u->D1(a, d, w, x, y);
                            size = on.LowerDistance();
                            at = gp_Vec(w, v).Dot(x.Crossed(y));
                        }
                        front = (at > 0) != (curved.Orientation() == TopAbs_REVERSED);
                    }
                    if (front != (keep == 1)) continue;
                }
                b.Add(kept, e.Current());
                left++;
            }
            any = any || pieces > 1;
            if (!left) continue;
            if (pieces < 2) {
                c.out->parts.push_back(p);
                continue;
            }
            if (!c.take(*p, kept, [&](const TopoDS_Shape &f) -> const List & { return split.Modified(f); }, false)) return fail("This body can't be split there");
        }
        if (!any) return fail("The cut doesn't go through the body");
        return c.done();
    });
}

extern "C" cz_shape *cz_take(const cz_shape *s, const int32_t *bodies, size_t count, int others) {
    return guard("Bodies", [&]() -> cz_shape * {
        const std::set<int32_t> some(bodies, bodies + count);
        auto r = std::make_unique<cz_shape>();
        for (size_t i = 0; i < s->parts.size(); i++)
            if ((some.count(int32_t(i)) != 0) != (others != 0)) r->parts.push_back(s->parts[i]);
        if (r->parts.empty()) return fail("Nothing would be left");
        return r.release();
    });
}
extern "C" cz_shape *cz_group(const cz_shape *const *all, size_t count) {
    return guard("Bodies", [&]() -> cz_shape * {
        auto r = std::make_unique<cz_shape>();
        for (size_t i = 0; i < count; i++) r->parts.insert(r->parts.end(), all[i]->parts.begin(), all[i]->parts.end());
        return r.release();
    });
}
static cz_shape *moved(const cz_shape *s, uint32_t feature, const std::function<TopoDS_Shape(const TopoDS_Shape &)> &move) {
    auto r = std::make_unique<cz_shape>();
    size_t n = 0;
    for (const auto &p : s->parts) {
        auto q = std::make_shared<Part>(move(p->shape));
        q->follow(*p, (q->shape.Location() * p->shape.Location().Inverted()).Transformation());
        if (q->names.size() != p->names.size()) return fail("This shape can't be moved");
        q->paints = p->paints;
        q->sound = p->sound;
        for (size_t i = 0; i < q->names.size(); i++) q->names[i] = feature ? nameOf(feature, ++n) : p->names[i];
        q->dress();
        r->parts.push_back(q);
    }
    return r.release();
}
extern "C" cz_shape *cz_placed(const cz_shape *s, const double m[12], uint32_t feature) {
    return guard("Move", [&]() -> cz_shape * {
        const TopLoc_Location to(rigid(m));
        return moved(s, feature, [&](const TopoDS_Shape &x) { return x.Moved(to); });
    });
}
extern "C" cz_shape *cz_mirrored(const cz_shape *s, const cz_frame *frame, uint32_t feature) {
    return guard("Mirror", [&]() -> cz_shape * {
        gp_Trsf t;
        t.SetMirror(gp_Ax2(pnt(frame->o), dir(frame->n)));
        return moved(s, feature, [&](const TopoDS_Shape &x) { return outward(BRepBuilderAPI_Transform(x, t, true).Shape()); });
    });
}

static void emit(const TopoDS_Edge &e, const gp_Trsf &to, int id, int hidden, cz_draw draw, void *ctx) {
    if (BRep_Tool::Degenerated(e)) return;
    BRepAdaptor_Curve u(e);
    const auto spot = [&](double t, double *p) {
        const gp_Pnt q = u.Value(t).Transformed(to);
        p[0] = q.X(), p[1] = q.Y();
    };
    const double a = u.FirstParameter(), b = u.LastParameter();
    cz_curve c{};
    if (u.GetType() == GeomAbs_Line) {
        c.kind = CZ_LINE;
        spot(a, c.p), spot(b, c.q);
        return draw(ctx, &c, hidden);
    }
    if (u.GetType() == GeomAbs_Circle && std::abs(u.Circle().Axis().Direction().Transformed(to).Z()) > 1 - 1e-9) {
        c.r = u.Circle().Radius();
        if (b - a > 2 * M_PI - 1e-9) {
            c.kind = CZ_CIRCLE;
            const gp_Pnt q = u.Circle().Location().Transformed(to);
            c.p[0] = q.X(), c.p[1] = q.Y();
        } else {
            c.kind = CZ_ARC;
            spot(a, c.p), spot((a + b) / 2, c.m), spot(b, c.q);
        }
        return draw(ctx, &c, hidden);
    }
    GCPnts_TangentialDeflection points(u, a, b, 0.1, 0.01, 2, 1e-7);
    c.kind = CZ_LINE;
    c.pad = id;
    for (int i = 1; i < points.NbPoints(); i++) {
        spot(points.Parameter(i), c.p), spot(points.Parameter(i + 1), c.q);
        draw(ctx, &c, hidden);
    }
}
extern "C" int cz_face_curves(const cz_shape *s, int32_t face, const cz_frame *frame, cz_draw draw, void *ctx) {
    return guard("The outline", [&]() -> int {
        const auto [part, index] = s->where(face);
        if (!part || !part->loose.empty()) return 0;
        gp_Trsf to;
        to.SetTransformation(gp_Ax3(axes(frame)));
        int id = 0;
        Map edges;
        TopExp::MapShapes(part->faces(index + 1), TopAbs_EDGE, edges);
        for (int i = 1; i <= edges.Extent(); i++) emit(TopoDS::Edge(edges(i)), to, ++id, 0, draw, ctx);
        return 1;
    });
}
extern "C" int cz_view_curves(const cz_shape *s, const cz_frame *frame, int hidden, cz_draw draw, void *ctx) {
    return guard("The view", [&]() -> int {
        prepare();
        step("Looking for hidden lines", 0);
        if (!TopExp_Explorer(s->whole(), TopAbs_FACE).More()) return fail("Loose triangles have no lines to draw"), 0;
        Handle(HLRBRep_Algo) hlr = new HLRBRep_Algo;
        hlr->Add(s->whole());
        hlr->Projector(HLRAlgo_Projector(axes(frame)));
        hlr->Update();
        step("Looking for hidden lines", 0.4f);
        hlr->Hide();
        step("Drawing the lines", 0.9f);
        HLRBRep_HLRToShape out(hlr);
        int id = 0;
        const auto put = [&](TopoDS_Shape some, int layer) {
            if (some.IsNull()) return;
            BRepLib::BuildCurves3d(some);
            for (TopExp_Explorer e(some, TopAbs_EDGE); e.More(); e.Next()) emit(TopoDS::Edge(e.Current()), gp_Trsf(), ++id, layer, draw, ctx);
        };
        put(out.VCompound(), 0);
        put(out.OutLineVCompound(), 0);
        if (hidden) {
            put(out.HCompound(), 1);
            put(out.OutLineHCompound(), 1);
        }
        return 1;
    });
}
extern "C" int cz_offset(const cz_curve *c, size_t count, double by, cz_draw draw, void *ctx) {
    return guard("Offset", [&]() -> int {
        const gp_Ax2 flat(gp_Pnt(0, 0, 0), gp_Dir(0, 0, 1), gp_Dir(1, 0, 0));
        List edges;
        for (size_t i = 0; i < count; i++)
            if (const TopoDS_Edge e = edgeOf(flat, c[i]); !e.IsNull()) edges.Append(e);
        const std::unique_ptr<cz_shape> path(pathFrom(edges));
        if (!path) return 0;
        const TopoDS_Wire wire = TopoDS::Wire(path->parts[0]->shape);
        BRepOffsetAPI_MakeOffset mk;
        if (BRep_Tool::IsClosed(wire)) {
            mk.Init(BRepBuilderAPI_MakeFace(gp_Pln(flat), wire).Face(), GeomAbs_Intersection);
        } else {
            mk.Init(GeomAbs_Intersection, true);
            mk.AddWire(wire);
        }
        mk.Perform(by);
        if (!mk.IsDone() || mk.Shape().IsNull()) {
            problem = "Nothing is left at this distance";
            return 0;
        }
        int id = 0;
        for (TopExp_Explorer e(mk.Shape(), TopAbs_EDGE); e.More(); e.Next()) emit(TopoDS::Edge(e.Current()), gp_Trsf(), ++id, 0, draw, ctx);
        if (!id) problem = "Nothing is left at this distance";
        return id > 0;
    });
}

extern "C" int cz_between(const cz_shape *s, int kind_a, int32_t a, const cz_shape *t, int kind_b, int32_t b, cz_gap *to) {
    return guard("Measure", [&]() -> int {
        const auto of = [](const cz_shape *q, int kind, int32_t i) -> TopoDS_Shape {
            if (kind == 1) return q->edge(i).second;
            const auto [part, face] = q->where(i);
            return part && part->loose.empty() ? part->faces(face + 1) : TopoDS_Shape();
        };
        const TopoDS_Shape p = of(s, kind_a, a), q = of(t, kind_b, b);
        if (p.IsNull() || q.IsNull()) return 0;
        BRepExtrema_DistShapeShape gap(p, q);
        if (!gap.IsDone() || gap.NbSolution() < 1) return 0;
        to->distance = gap.Value();
        put(to->a, gap.PointOnShape1(1).XYZ());
        put(to->b, gap.PointOnShape2(1).XYZ());
        return 1;
    });
}
extern "C" double cz_length(const cz_shape *s, int32_t i) {
    return guard("Length", [&]() -> double {
        const auto e = s->edge(i);
        if (!e.first) return 0;
        BRepAdaptor_Curve u(e.second);
        return GCPnts_AbscissaPoint::Length(u);
    });
}
extern "C" double cz_overlap(const cz_shape *s, const double a[12], const cz_shape *t, const double b[12]) {
    return guard("Overlap", [&]() -> double {
        const TopLoc_Location x(rigid(a)), y(rigid(b));
        double all = 0;
        for (const auto &p : s->parts)
            for (const auto &q : t->parts) {
                check();
                const TopoDS_Shape one = p->shape.Moved(x), two = q->shape.Moved(y);
                Bnd_Box u, v;
                BRepBndLib::Add(one, u);
                BRepBndLib::Add(two, v);
                if (u.IsOut(v)) continue;
                BRepAlgoAPI_Common both(one, two);
                if (both.IsDone() && !both.Shape().IsNull()) all += std::abs(volumeOf(both.Shape()));
            }
        return all;
    });
}

extern "C" cz_shape *cz_screw(const cz_shape *s, int32_t face, const cz_screw_of *t, int step, uint32_t feature) {
    return guard("Thread", [&]() -> cz_shape * {
        const double pitch = t->pitch, depth = t->depth, loose = t->loose / 2;
        if (pitch < 0.05) return fail("The pitch is too small");
        const auto [part, index] = s->where(face);
        if (!part) return fail("Its faces are gone");
        const TopoDS_Face f = TopoDS::Face(part->faces(index + 1));
        BRepAdaptor_Surface u(f);
        if (u.GetType() != GeomAbs_Cylinder) return fail("Only round shafts and holes can be threaded");
        const gp_Cylinder c = u.Cylinder();
        const double r = c.Radius();
        const bool inside = (f.Orientation() == TopAbs_REVERSED) == c.Direct();
        if (r - (inside ? 0 : depth + loose) < 0.1 * r) return fail("The pitch is too large for this shaft");

        double lo = u.FirstVParameter(), hi = u.LastVParameter();
        const gp_Ax2 axis(c.Location(), c.Axis().Direction(), c.XAxis().Direction().Rotated(c.Axis(), 0.4));
        BRepClass3d_SolidClassifier in(part->shape);
        const auto open = [&](double z) {
            const double q = inside ? r + loose + depth / 2 : r - loose - depth / 2;
            for (int k = 0; k < 4; k++) {
                const double w = 0.4 + k * M_PI / 2;
                in.Perform(at(axis, q * std::cos(w), q * std::sin(w)).Translated(gp_Vec(axis.Direction()) * z), 1e-6);
                if (in.State() != TopAbs_OUT) return false;
            }
            return true;
        };
        bool low = open(lo - pitch), high = open(hi + pitch);
        if (t->length > 0 && t->length < hi - lo) {
            const bool top = (high && !low) != (t->other_end != 0);
            if (top) lo = hi - t->length, low = false;
            else hi = lo + t->length, high = false;
        }
        if (hi - lo < pitch) return fail("There is no room for a single turn");
        const auto ring = [&](double z, double q) { return at(axis, q, 0).Translated(gp_Vec(axis.Direction()) * z); };
        const double out = 0.05 * pitch, bottom = lo - (low ? pitch : 0), above = hi + (high ? pitch : 0);
        if (step == 0) {
            const double a = inside ? r / 2 : r - loose, b = inside ? r + loose : r + out;
            BRepBuilderAPI_MakePolygon w(ring(bottom, a), ring(bottom, b), ring(above, b), ring(above, a), true);
            return makeNamed(outward(BRepPrimAPI_MakeRevol(BRepBuilderAPI_MakeFace(w.Wire()).Face(), gp_Ax1(axis.Location(), axis.Direction())).Shape()), feature);
        }
        const double skin = inside ? r + loose : r - loose;
        const double root = inside ? skin + depth : skin - depth, mouth = inside ? skin - out : skin + out;
        const double narrow = inside ? pitch / 16 : 7 * pitch / 16 - depth * std::tan(M_PI / 6);
        if (narrow < 0) return fail("The thread is too deep for its pitch");
        const double wide = narrow + std::abs(mouth - root) * std::tan(M_PI / 6);
        const double from = bottom + (low ? 0 : wide), to = above - (high ? 0 : wide);
        if (to - from < pitch / 4) return fail("There is no room for a single turn");

        const Handle(Geom_CylindricalSurface) wall = new Geom_CylindricalSurface(gp_Ax3(axis), skin);
        const double turn = t->left ? -2 * M_PI : 2 * M_PI;
        const Handle(Geom2d_Line) line = new Geom2d_Line(gp_Pnt2d(0, from), gp_Dir2d(turn, pitch));
        // One long spiral face breaks the cut, half turns do not
        const int halves = int(std::ceil((to - from) / pitch * 2 - 1e-6));
        const double each = (to - from) / pitch * std::hypot(turn, pitch) / halves;
        const auto corner = [&](int i) {
            const gp_Pnt2d q = line->Value(i * each);
            return TopoDS_Vertex(BRepBuilderAPI_MakeVertex(wall->Value(q.X(), q.Y())).Vertex());
        };
        BRepBuilderAPI_MakeWire helix;
        TopoDS_Vertex last = corner(0);
        for (int i = 0; i < halves; i++) {
            const TopoDS_Vertex next = corner(i + 1);
            const TopoDS_Edge e = BRepBuilderAPI_MakeEdge(line, wall, last, next, i * each, (i + 1) * each).Edge();
            BRepLib::BuildCurves3d(e);
            helix.Add(e);
            last = next;
        }
        BRepBuilderAPI_MakePolygon w(ring(from - wide, mouth), ring(from - narrow, root), ring(from + narrow, root), ring(from + wide, mouth), true);
        BRepOffsetAPI_MakePipeShell mk(helix.Wire());
        mk.SetMode(axis.Direction());
        mk.SetTolerance(1e-4, 1e-4, 1e-2);
        mk.Add(w.Wire());
        mk.Build(heard());
        check();
        if (!mk.IsDone() || !mk.MakeSolid()) return fail("This thread can't be made");
        return makeNamed(outward(mk.Shape()), feature);
    });
}

#if defined(_WIN32) && defined(__aarch64__)
#include <cerrno>
#include <cstdlib>
extern "C" int posix_memalign(void** at, size_t align, size_t size) {
    if (align > 16) return EINVAL;
    *at = malloc(size);
    return *at ? 0 : ENOMEM;
}
#endif
