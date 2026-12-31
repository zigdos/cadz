#include <BRepGProp_Domain.hxx>
#include <BRepGProp_Face.hxx>
#include <BRepGProp_Vinert.hxx>
#include "inner.hpp"

#include <ShapeBuild_ReShape.hxx>
#include <ShapeExtend.hxx>
#include <ShapeProcess_OperLibrary.hxx>
#include <ShapeProcess_ShapeContext.hxx>
#include <DESTEP_Parameters.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <Interface_Static.hxx>
#include <STEPConstruct.hxx>
#include <STEPConstruct_UnitContext.hxx>
#include <STEPControl_ActorWrite.hxx>
#include <STEPControl_Controller.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <StepGeom_GeomRepContextAndGlobUnitAssCtxAndGlobUncertaintyAssCtx.hxx>
#include <StepBasic_Product.hxx>
#include <StepBasic_ProductDefinition.hxx>
#include <StepBasic_ProductDefinitionFormation.hxx>
#include <StepData_Factors.hxx>
#include <StepRepr_NextAssemblyUsageOccurrence.hxx>
#include <StepShape_ShapeDefinitionRepresentation.hxx>
#include <StepRepr_PropertyDefinition.hxx>
#include <TransferBRep.hxx>
#include <TransferBRep_ShapeMapper.hxx>
#include <StepRepr_GlobalUncertaintyAssignedContext.hxx>
#include <StepRepr_GlobalUnitAssignedContext.hxx>
#include <StepRepr_RepresentationContext.hxx>
#include <StepShape_ShapeRepresentation.hxx>
#include <StepData_StepModel.hxx>
#include <StepVisual_ColourRgb.hxx>
#include <StepVisual_DraughtingPreDefinedColour.hxx>
#include <StepVisual_FillAreaStyle.hxx>
#include <StepVisual_FillAreaStyleColour.hxx>
#include <StepVisual_FillStyleSelect.hxx>
#include <StepVisual_MechanicalDesignGeometricPresentationRepresentation.hxx>
#include <StepVisual_OverRidingStyledItem.hxx>
#include <StepVisual_PreDefinedItem.hxx>
#include <StepVisual_PresentationStyleAssignment.hxx>
#include <StepVisual_PresentationStyleSelect.hxx>
#include <StepVisual_StyledItem.hxx>
#include <StepVisual_SurfaceSideStyle.hxx>
#include <StepVisual_SurfaceStyleElementSelect.hxx>
#include <StepVisual_SurfaceStyleFillArea.hxx>
#include <StepVisual_SurfaceStyleRendering.hxx>
#include <StepVisual_SurfaceStyleUsage.hxx>
#include <Transfer_TransientProcess.hxx>
#include <XSAlgo_ShapeProcessor.hxx>
#include <XSControl_TransferReader.hxx>
#include <XSControl_TransferWriter.hxx>
#include <XSControl_WorkSession.hxx>

#undef near
#undef far

extern "C" const char *cz_error(void) { return problem.c_str(); }
extern "C" const char *cz_version(void) { return OCC_VERSION_COMPLETE; }
extern "C" void cz_free(cz_shape *s) { delete s; }
extern "C" void cz_begin(void) {
    stopping = false;
    done = 0;
    stage = "";
}
extern "C" void cz_stop(void) { stopping = true; }
extern "C" int cz_late(void) { return late(); }
extern "C" void cz_patience(double seconds) { deadline = seconds > 0 ? clockNow() + seconds : 0; }
extern "C" const char *cz_progress(float *at) {
    *at = done;
    return stage;
}

struct Bytes : std::streambuf {
    std::streamsize xsgetn(char *to, std::streamsize n) override {
        n = stopped() ? 0 : std::min<std::streamsize>(n, egptr() - gptr());
        std::memcpy(to, gptr(), n);
        setg(eback(), gptr() + n, egptr());
        done = 0.25f * float(gptr() - eback()) / float(egptr() - eback() + 1);
        return n;
    }
    Bytes(const char *p, size_t n) {
        char *q = const_cast<char *>(p);
        setg(q, q, q + n);
    }
    pos_type seekoff(off_type off, std::ios_base::seekdir way, std::ios_base::openmode) override {
        char *to = way == std::ios_base::beg ? eback() + off : way == std::ios_base::cur ? gptr() + off : egptr() + off;
        if (to < eback() || to > egptr()) return pos_type(off_type(-1));
        setg(eback(), to, egptr());
        return pos_type(to - eback());
    }
    pos_type seekpos(pos_type p, std::ios_base::openmode m) override { return seekoff(off_type(p), std::ios_base::beg, m); }
};
struct Sink : std::streambuf {
    cz_write write;
    void *ctx;
    char room[1 << 14];
    size_t all, sent = 0;
    Sink(cz_write w, void *c, size_t likely) : write(w), ctx(c), all(likely + 1) { setp(room, room + sizeof room); }
    int sync() override {
        size_t n = pptr() - pbase();
        if (n && !write(ctx, pbase(), n)) return -1;
        sent += n;
        done = 0.7f + 0.3f * std::min(1.0f, float(sent) / float(all));
        setp(room, room + sizeof room);
        return 0;
    }
    int_type overflow(int_type c) override {
        if (sync() != 0) return traits_type::eof();
        if (c != traits_type::eof()) sputc(char(c));
        return traits_type::not_eof(c);
    }
};

static const char *keep(const char *s) {
    static std::mutex lock;
    static std::set<std::string> all;
    std::lock_guard<std::mutex> hold(lock);
    return all.insert(s).first->c_str();
}
static int lookOf(std::string s) {
    for (char &c : s) c = char(std::tolower((unsigned char)c));
    const auto has = [&](std::initializer_list<const char *> words) {
        for (const char *w : words)
            if (s.find(w) != std::string::npos) return true;
        return false;
    };
    int look = CZ_PLAIN;
    if (has({"gloss", "polish", "mirror", "chrome"})) look = CZ_GLOSSY;
    else if (has({"satin", "brushed"})) look = CZ_SATIN;
    else if (has({"matte", "rough", "rubber", "textured"})) look = CZ_MATTE;
    if (has({"steel", "alumin", "brass", "bronze", "copper", "chrome", "metal", "iron", "titanium", "zinc", "nickel", "gold", "silver"})) look |= CZ_METAL;
    return look;
}
static bool paintOf(const Handle(StepVisual_Colour) &c, Paint &to) {
    double v[3] = {0, 0, 0};
    if (const auto rgb = occ::down_cast<StepVisual_ColourRgb>(c); !rgb.IsNull()) {
        v[0] = rgb->Red(), v[1] = rgb->Green(), v[2] = rgb->Blue();
        if (!rgb->Name().IsNull() && rgb->Name()->Length() > 0) to.material = keep(rgb->Name()->ToCString());
    } else if (const auto named = occ::down_cast<StepVisual_PreDefinedColour>(c); !named.IsNull() && !named->GetPreDefinedItem().IsNull()) {
        static const std::pair<const char *, int> known[] = {{"red", 4}, {"green", 2}, {"blue", 1}, {"yellow", 6}, {"magenta", 5}, {"cyan", 3}, {"black", 0}, {"white", 7}};
        const std::string name = named->GetPreDefinedItem()->Name()->ToCString();
        const auto k = std::find_if(std::begin(known), std::end(known), [&](const auto &p) { return name == p.first; });
        if (k == std::end(known)) return false;
        for (int i = 0; i < 3; i++) v[i] = k->second >> (2 - i) & 1;
    } else {
        return false;
    }
    const double most = std::max({1.0, v[0], v[1], v[2]});
    to.color = 0;
    for (const double x : v) to.color = to.color << 8 | uint32_t(std::lround(std::max(0.0, x / most) * 255));
    to.look = CZ_COLORED | (to.material ? lookOf(to.material) : CZ_PLAIN);
    return true;
}
static bool paintOf(const Handle(StepVisual_StyledItem) &item, Paint &to) {
    for (int i = 1; i <= item->NbStyles(); i++) {
        const auto a = item->StylesValue(i);
        if (a.IsNull() || a->Styles().IsNull()) continue;
        for (int j = 1; j <= a->NbStyles(); j++) {
            const auto use = a->StylesValue(j).SurfaceStyleUsage();
            if (use.IsNull() || use->Style().IsNull()) continue;
            for (int k = 1; k <= use->Style()->NbStyles(); k++) {
                const auto style = use->Style()->StylesValue(k);
                if (const auto r = style.SurfaceStyleRendering(); !r.IsNull() && paintOf(r->SurfaceColour(), to)) return true;
                const auto fill = style.SurfaceStyleFillArea();
                if (fill.IsNull() || fill->FillArea().IsNull()) continue;
                for (int n = 1; n <= fill->FillArea()->NbFillStyles(); n++) {
                    const auto c = fill->FillArea()->FillStylesValue(n).FillAreaStyleColour();
                    if (!c.IsNull() && paintOf(c->FillColour(), to)) return true;
                }
            }
        }
    }
    return false;
}

using Paints = std::unordered_map<const TopoDS_TShape *, Paint>;
static Paints paintsOf(STEPControl_Reader &reader) {
    Paints out;
    const auto model = reader.StepModel();
    const auto made = reader.WS()->TransferReader()->TransientProcess();
    for (int i = 1; i <= model->NbEntities(); i++) {
        const auto style = occ::down_cast<StepVisual_StyledItem>(model->Value(i));
        Paint p;
        if (style.IsNull() || style->Item().IsNull() || !paintOf(style, p)) continue;
        const TopoDS_Shape s = STEPConstruct::FindShape(made, style->Item());
        if (s.IsNull()) continue;
        if (style->IsKind(STANDARD_TYPE(StepVisual_OverRidingStyledItem))) out[s.TShape().get()] = p;
        else out.emplace(s.TShape().get(), p);
    }
    return out;
}
static void collect(const TopoDS_Shape &s, const Paints &paints, Paint now, cz_shape &to, Part *part) {
    if (const auto p = paints.find(s.TShape().get()); p != paints.end()) now = p->second;
    if (s.ShapeType() == TopAbs_FACE) {
        if (part)
            if (const int i = part->faces.FindIndex(s)) part->paints[i - 1] = now;
        return;
    }
    if (!part && s.ShapeType() == TopAbs_SOLID) {
        to.parts.push_back(std::make_shared<Part>(s));
        part = to.parts.back().get();
    }
    for (TopoDS_Iterator i(s); i.More(); i.Next()) collect(i.Value(), paints, now, to, part);
}

struct Mended {
    TopoDS_Shape shape;
    std::vector<int> from;
    bool sound = false;
};
static double precisionOf(STEPControl_Reader &reader) {
    const auto model = reader.StepModel();
    for (int i = 1; i <= model->NbEntities(); i++) {
        const auto c = occ::down_cast<StepGeom_GeomRepContextAndGlobUnitAssCtxAndGlobUncertaintyAssCtx>(model->Value(i));
        if (c.IsNull()) continue;
        STEPConstruct_UnitContext unit;
        StepData_Factors factors;
        factors.SetCascadeUnit(model->LocalLengthUnit());
        unit.ComputeFactors(c->GlobalUnitAssignedContext(), factors);
        unit.ComputeTolerance(c->GlobalUncertaintyAssignedContext());
        if (unit.HasUncertainty()) return unit.Uncertainty() * unit.LengthFactor();
    }
    return model->InternalParameters.ReadPrecisionVal;
}
static Mended mend(const TopoDS_Shape &was, const XSAlgo_ShapeProcessor::ParameterMap &how) {
    ShapeProcess::OperationsFlags fix;
    fix.set(ShapeProcess::Operation::FixShape);
    Map before;
    TopExp::MapShapes(was, TopAbs_FACE, before);
    std::vector<TopoDS_Shape> now(before.begin(), before.end());
    const auto follow = [&](auto next) { for (TopoDS_Shape &f : now) if (!f.IsNull()) f = next(f); };

    Mended r;
    XSAlgo_ShapeProcessor p(how);
    r.shape = p.ProcessShape(was, fix, Message_ProgressRange());
    const auto &changed = p.GetContext()->Map();
    follow([&](const TopoDS_Shape &f) { return changed.IsBound(f) ? changed.Find(f) : f; });
    r.sound = BRepCheck_Analyzer(r.shape).IsValid();
    if (!r.sound) {
        ShapeFix_Shape again(r.shape);
        again.Perform();
        if (!again.Shape().IsNull()) {
            r.shape = again.Shape();
            follow([&](const TopoDS_Shape &f) { return again.Context()->Apply(f); });
            r.sound = BRepCheck_Analyzer(r.shape).IsValid();
        }
    }
    Map after;
    TopExp::MapShapes(r.shape, TopAbs_FACE, after);
    r.from.assign(after.Extent(), -1);
    for (size_t i = 0; i < now.size(); i++)
        if (!now[i].IsNull())
            for (TopExp_Explorer e(now[i], TopAbs_FACE); e.More(); e.Next())
                if (const int k = after.FindIndex(e.Current())) r.from[k - 1] = int(i);
    return r;
}
static void mendAll(cz_shape &s, double precision) {
    XSAlgo_ShapeProcessor::ParameterMap how;
    XSAlgo_ShapeProcessor::SetShapeFixParameters(DESTEP_Parameters::GetDefaultShapeFixParameters(), {}, how);
    XSAlgo_ShapeProcessor::SetParameter("FixShape.Tolerance3d", precision, true, how);
    XSAlgo_ShapeProcessor::SetParameter("FixShape.MaxTolerance3d", std::max(1.0, precision), true, how);
    ShapeProcess_OperLibrary::Init();
    ShapeExtend::Init();

    std::map<const TopoDS_TShape *, size_t> known;
    std::vector<TopoDS_Shape> todo;
    for (const auto &p : s.parts)
        if (known.emplace(p->shape.TShape().get(), todo.size()).second) todo.push_back(p->shape.Located({}).Oriented(TopAbs_FORWARD));
    std::vector<Mended> mended(todo.size());
    std::vector<size_t> order(todo.size()), weight(todo.size());
    size_t all = 1;
    for (size_t i = 0; i < todo.size(); i++) {
        order[i] = i;
        for (TopExp_Explorer e(todo[i], TopAbs_EDGE); e.More(); e.Next()) weight[i]++;
        all += weight[i];
    }
    std::sort(order.begin(), order.end(), [&](size_t a, size_t b) { return weight[a] > weight[b]; });
    std::atomic<size_t> ready{0};
    each(todo.size(), [&](size_t n) {
        const size_t i = order[n];
        try {
            mended[i] = mend(todo[i], how);
        } catch (...) {
            mended[i] = {};
        }
        done = 0.4f + 0.3f * float(ready += weight[i]) / float(all);
    });
    for (auto &p : s.parts) {
        const Mended &m = mended[known[p->shape.TShape().get()]];
        if (m.shape.IsNull() || m.from.empty()) continue;
        TopoDS_Shape placed = m.shape.Moved(p->shape.Location());
        if (p->shape.Orientation() == TopAbs_REVERSED) placed.Reverse();
        auto q = std::make_shared<Part>(placed);
        const Paint most = p->paint();
        for (size_t i = 0; i < q->paints.size() && i < m.from.size(); i++) q->paints[i] = m.from[i] < 0 ? most : p->paints[m.from[i]];
        q->sound = m.sound;
        p = q;
    }
}

using Names = std::unordered_map<const TopoDS_TShape *, std::string>;
static Names namesOf(STEPControl_Reader &reader) {
    Names out;
    const auto model = reader.StepModel();
    const auto made = reader.WS()->TransferReader()->TransientProcess();
    for (int i = 1; i <= model->NbEntities(); i++) {
        const auto d = occ::down_cast<StepBasic_ProductDefinition>(model->Value(i));
        if (d.IsNull() || d->Formation().IsNull() || d->Formation()->OfProduct().IsNull()) continue;
        const TopoDS_Shape s = TransferBRep::ShapeResult(made, d);
        if (s.IsNull()) continue;
        const auto p = d->Formation()->OfProduct();
        std::string name = p->Name().IsNull() ? "" : p->Name()->ToCString();
        if (name.empty() && !p->Id().IsNull()) name = p->Id()->ToCString();
        out.emplace(s.TShape().get(), name);
    }
    return out;
}
struct Walk {
    const Names &names;
    const Paints &paints;
    cz_tree &to;
    std::map<const TopoDS_TShape *, size_t> known;
    std::unordered_map<const TopoDS_TShape *, bool> below;

    bool holds(const TopoDS_Shape &s) {
        if (s.ShapeType() != TopAbs_COMPOUND) return false;
        const auto known = below.find(s.TShape().get());
        if (known != below.end()) return known->second;
        bool any = false;
        for (TopoDS_Iterator i(s); i.More() && !any; i.Next()) any = names.count(i.Value().TShape().get()) || holds(i.Value());
        return below[s.TShape().get()] = any;
    }
    void go(const TopoDS_Shape &s, Paint now, const std::string &above, int group) {
        const TopoDS_TShape *id = s.TShape().get();
        if (const auto p = paints.find(id); p != paints.end()) now = p->second;
        const auto named = names.find(id);
        const std::string &name = named != names.end() && !named->second.empty() ? named->second : above;
        if (holds(s)) {
            if (named != names.end()) {
                to.groups.push_back({group, name});
                group = int(to.groups.size()) - 1;
            }
            for (TopoDS_Iterator i(s); i.More(); i.Next()) go(i.Value(), now, name, group);
            return;
        }
        const gp_Trsf at = s.Location().Transformation();
        const bool odd = at.IsNegative() || std::abs(at.ScaleFactor() - 1) > 1e-9;
        auto have = odd ? known.end() : known.find(id);
        if (have == known.end()) {
            auto part = std::make_unique<cz_shape>();
            const TopoDS_Shape own = odd ? s : s.Located({});
            collect(own, paints, now, *part, nullptr);
            if (part->parts.empty()) {
                if (!TopExp_Explorer(own, TopAbs_FACE).More()) return;
                part->parts.push_back(std::make_shared<Part>(own));
                collect(own, paints, now, *part, part->parts[0].get());
            }
            const size_t n = to.parts.size();
            to.parts.push_back(std::move(part));
            to.names.push_back(name);
            if (odd) {
                to.items.push_back({n, gp_Trsf(), group});
                return;
            }
            have = known.emplace(id, n).first;
        }
        to.items.push_back({have->second, at, group});
    }
};

extern "C" cz_tree *cz_step_tree(const char *data, size_t size) {
    return guard("Reading STEP", [&]() -> cz_tree * {
        prepare();
        step("Reading the file", 0);
        Bytes bytes(data, size);
        std::istream in(&bytes);
        STEPControl_Reader reader;
        const auto read = reader.ReadStream("part.step", in);
        check();
        if (read != IFSelect_RetDone) return fail("This is not a STEP file, or it is damaged");
        reader.SetShapeFixParameters(XSAlgo_ShapeProcessor::ParameterMap());
        reader.SetShapeProcessFlags({});
        Handle(Meter) meter = new Meter("Building the shapes", 0.25f, 0.4f);
        reader.TransferRoots(meter->Start());
        check();
        const TopoDS_Shape all = reader.OneShape();
        if (all.IsNull()) return fail("There are no solids or surfaces in this STEP file");
        auto r = std::make_unique<cz_tree>();
        const Paints paints = paintsOf(reader);
        const Names names = namesOf(reader);
        Walk{names, paints, *r, {}, {}}.go(all, {}, "", -1);
        const auto solid = [](const std::unique_ptr<cz_shape> &p) { return p->parts[0]->shape.ShapeType() == TopAbs_SOLID; };
        if (std::any_of(r->parts.begin(), r->parts.end(), solid)) {
            std::vector<size_t> to(r->parts.size(), SIZE_MAX);
            size_t n = 0;
            for (size_t i = 0; i < r->parts.size(); i++) {
                if (!solid(r->parts[i])) continue;
                if (n != i) r->parts[n] = std::move(r->parts[i]), r->names[n] = r->names[i];
                to[i] = n++;
            }
            r->parts.resize(n), r->names.resize(n);
            std::vector<cz_tree::Item> kept;
            for (const auto &i : r->items)
                if (to[i.part] != SIZE_MAX) kept.push_back({to[i.part], i.at, i.group});
            r->items = kept;
        }
        if (r->parts.empty()) return fail("There are no solids or surfaces in this STEP file");
        step("Checking the shapes", 0.4f);
        cz_shape flat;
        for (const auto &p : r->parts) flat.parts.insert(flat.parts.end(), p->parts.begin(), p->parts.end());
        mendAll(flat, precisionOf(reader));
        if (!cz_tessellate(&flat)) return nullptr;
        size_t n = 0;
        for (const auto &p : r->parts)
            for (auto &q : p->parts) {
                q = flat.parts[n++];
                if (!q->closed || q->volume >= 0) continue;
                auto turned = std::make_shared<Part>(q->shape.Reversed());
                turned->paints = q->paints;
                turned->sound = q->sound;
                q = turned;
            }
        return r.release();
    });
}
extern "C" void cz_tree_free(cz_tree *t) { delete t; }
extern "C" size_t cz_tree_parts(const cz_tree *t) { return t->parts.size(); }
extern "C" size_t cz_tree_items(const cz_tree *t) { return t->items.size(); }
extern "C" const char *cz_tree_name(const cz_tree *t, size_t i) { return t->names[i].c_str(); }
extern "C" size_t cz_tree_groups(const cz_tree *t) { return t->groups.size(); }
extern "C" const char *cz_tree_group(const cz_tree *t, size_t i, int32_t *parent) {
    *parent = t->groups[i].parent;
    return t->groups[i].name.c_str();
}
extern "C" size_t cz_tree_item(const cz_tree *t, size_t i, double m[12], int32_t *group) {
    *group = t->items[i].group;
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 4; c++) m[r * 4 + c] = t->items[i].at.Value(r + 1, c + 1);
    return t->items[i].part;
}
static cz_shape *renamed(const std::vector<std::pair<const Part *, gp_Trsf>> &from, uint32_t feature) {
    auto r = std::make_unique<cz_shape>();
    size_t n = 0;
    for (const auto &[p, at] : from) {
        const bool still = at.Form() == gp_Identity;
        auto q = std::make_shared<Part>(still ? *p : Part(p->shape.Moved(TopLoc_Location(at))));
        if (!still) q->follow(*p, at);
        q->paints = p->paints;
        q->sound = p->sound;
        q->ready = !p->loose.empty();
        for (uint64_t &name : q->names) name = nameOf(feature, ++n);
        q->dress();
        r->parts.push_back(q);
    }
    return r.release();
}
extern "C" cz_shape *cz_tree_part(const cz_tree *t, size_t i, uint32_t feature) {
    return guard("The part", [&]() -> cz_shape * {
        if (i >= t->parts.size()) return fail("This part is not in the file");
        std::vector<std::pair<const Part *, gp_Trsf>> from;
        for (const auto &p : t->parts[i]->parts) from.push_back({p.get(), gp_Trsf()});
        return renamed(from, feature);
    });
}
extern "C" cz_shape *cz_tree_whole(const cz_tree *t, uint32_t feature) {
    return guard("The part", [&]() -> cz_shape * {
        std::vector<std::pair<const Part *, gp_Trsf>> from;
        for (const auto &i : t->items)
            for (const auto &p : t->parts[i.part]->parts) from.push_back({p.get(), i.at});
        return renamed(from, feature);
    });
}
extern "C" cz_shape *cz_painted(const cz_shape *s, uint32_t color, int32_t look, const char *material) {
    return guard("Color", [&]() -> cz_shape * {
        auto r = std::make_unique<cz_shape>();
        for (const auto &p : s->parts) {
            auto q = std::make_shared<Part>(p->shape);
            q->follow(*p, gp_Trsf());
            q->names = p->names;
            q->sound = p->sound;
            q->swept = p->swept;
            std::fill(q->paints.begin(), q->paints.end(), Paint{color, look | CZ_COLORED, material ? keep(material) : nullptr});
            q->dress();
            r->parts.push_back(q);
        }
        return r.release();
    });
}

static Handle(StepVisual_PresentationStyleAssignment) styleOf(const Paint &p) {
    const Handle(TCollection_HAsciiString) none = new TCollection_HAsciiString("");
    Handle(StepVisual_ColourRgb) color = new StepVisual_ColourRgb;
    color->Init(new TCollection_HAsciiString(p.material ? p.material : ""), (p.color >> 16 & 255) / 255.0, (p.color >> 8 & 255) / 255.0, (p.color & 255) / 255.0);
    Handle(StepVisual_FillAreaStyleColour) fill = new StepVisual_FillAreaStyleColour;
    fill->Init(none, color);
    StepVisual_FillStyleSelect chosen;
    chosen.SetValue(fill);
    auto fills = new NCollection_HArray1<StepVisual_FillStyleSelect>(1, 1);
    fills->SetValue(1, chosen);
    Handle(StepVisual_FillAreaStyle) area = new StepVisual_FillAreaStyle;
    area->Init(none, fills);
    Handle(StepVisual_SurfaceStyleFillArea) surface = new StepVisual_SurfaceStyleFillArea;
    surface->Init(area);
    StepVisual_SurfaceStyleElementSelect element;
    element.SetValue(surface);
    auto elements = new NCollection_HArray1<StepVisual_SurfaceStyleElementSelect>(1, 1);
    elements->SetValue(1, element);
    Handle(StepVisual_SurfaceSideStyle) side = new StepVisual_SurfaceSideStyle;
    side->Init(none, elements);
    Handle(StepVisual_SurfaceStyleUsage) use = new StepVisual_SurfaceStyleUsage;
    use->Init(StepVisual_ssBoth, side);
    StepVisual_PresentationStyleSelect select;
    select.SetValue(use);
    auto selects = new NCollection_HArray1<StepVisual_PresentationStyleSelect>(1, 1);
    selects->SetValue(1, select);
    Handle(StepVisual_PresentationStyleAssignment) r = new StepVisual_PresentationStyleAssignment;
    r->Init(selects);
    return r;
}
static void writePaints(const std::vector<const Part *> &parts, STEPControl_Writer &writer) {
    const auto made = writer.WS()->TransferWriter()->FinderProcess();
    const auto model = occ::down_cast<StepData_StepModel>(writer.Model());
    std::map<Paint, Handle(StepVisual_PresentationStyleAssignment)> styles;
    std::vector<Handle(StepRepr_RepresentationItem)> all;
    std::set<const void *> seen;
    const auto add = [&](const TopoDS_Shape &shape, const Paint &p, const Handle(StepVisual_StyledItem) & over) -> Handle(StepVisual_StyledItem) {
        if (!(p.look & CZ_COLORED)) return nullptr;
        const auto item = STEPConstruct::FindEntity(made, shape);
        if (item.IsNull() || !seen.insert(item.get()).second) return nullptr;
        auto &style = styles[p];
        if (style.IsNull()) style = styleOf(p);
        auto list = new NCollection_HArray1<Handle(StepVisual_PresentationStyleAssignment)>(1, 1);
        list->SetValue(1, style);
        Handle(StepVisual_StyledItem) r;
        if (over.IsNull()) {
            r = new StepVisual_StyledItem;
            r->Init(new TCollection_HAsciiString("color"), list, item);
        } else {
            Handle(StepVisual_OverRidingStyledItem) o = new StepVisual_OverRidingStyledItem;
            o->Init(new TCollection_HAsciiString("overriding color"), list, item, over);
            r = o;
        }
        all.push_back(r);
        return r;
    };
    for (const Part *p : parts) {
        const Paint most = p->paint();
        const auto body = add(p->shape, most, nullptr);
        for (int i = 1; i <= p->faces.Extent(); i++)
            if (body.IsNull() || !(p->paints[i - 1] == most)) add(p->faces(i), p->paints[i - 1], body);
    }
    if (all.empty()) return;
    Handle(StepRepr_RepresentationContext) context;
    for (int i = 1; i <= model->NbEntities() && context.IsNull(); i++)
        if (const auto r = occ::down_cast<StepShape_ShapeRepresentation>(model->Value(i)); !r.IsNull()) context = r->ContextOfItems();
    auto items = new NCollection_HArray1<Handle(StepRepr_RepresentationItem)>(1, int(all.size()));
    for (size_t i = 0; i < all.size(); i++) items->SetValue(int(i) + 1, all[i]);
    Handle(StepVisual_MechanicalDesignGeometricPresentationRepresentation) r = new StepVisual_MechanicalDesignGeometricPresentationRepresentation;
    r->Init(new TCollection_HAsciiString(""), items, context);
    model->AddWithRefs(r);
}

class Actor : public STEPControl_ActorWrite {
public:
    bool IsAssembly(const Handle(StepData_StepModel) &, TopoDS_Shape &s) const override { return groups.count(s.TShape().get()) > 0; }
    std::set<const TopoDS_TShape *> groups;
};
class Control : public STEPControl_Controller {
public:
    explicit Control(const Handle(Actor) & a) { myAdaptorWrite = a; }
};
static int send(STEPControl_Writer &writer, cz_write write, void *ctx) {
    step("Writing the file", 0.7f);
    Sink sink(write, ctx, size_t(writer.Model()->NbEntities()) * 65);
    std::ostream out(&sink);
    if (writer.WriteStream(out) == IFSelect_RetDone && out.flush()) return 1;
    problem = "The STEP file could not be written";
    return 0;
}
static bool transfer(STEPControl_Writer &writer, const TopoDS_Shape &s, const Handle(Actor) & actor) {
    ShapeProcess::OperationsFlags flags;
    flags.set(ShapeProcess::Operation::SplitCommonVertex);
    flags.set(ShapeProcess::Operation::DirectFaces);
    if (!actor.IsNull()) {
        actor->SetShapeFixParameters(DESTEP_Parameters::GetDefaultShapeFixParameters(), XSAlgo_ShapeProcessor::ParameterMap{});
        actor->SetShapeProcessFlags(flags);
        writer.WS()->SetController(new Control(actor));
        writer.Model(true);
    }
    // curves on surfaces triple the file, and readers make them again
    Interface_Static::SetIVal("write.surfacecurve.mode", 0);
    Handle(Meter) meter = new Meter("Writing the shapes", 0, 0.7f);
    const auto sent = writer.Transfer(s, STEPControl_AsIs, true, meter->Start());
    check();
    if (sent != IFSelect_RetDone) problem = "This shape can't be written as STEP";
    return sent == IFSelect_RetDone;
}
extern "C" int cz_step_write(const cz_shape *s, const char *name, cz_write write, void *ctx) {
    return guard("Writing STEP", [&]() -> int {
        prepare();
        if (cz_loose(s)) return fail("Parts of loose triangles can't be saved as STEP"), 0;
        STEPControl_Writer writer;
        Interface_Static::SetCVal("write.step.product.name", name && *name ? name : "CADZ part");
        if (!transfer(writer, s->whole(), nullptr)) return 0;
        std::vector<const Part *> parts;
        for (const auto &p : s->parts) parts.push_back(p.get());
        writePaints(parts, writer);
        return send(writer, write, ctx);
    });
}
static Handle(StepBasic_ProductDefinition) productOf(const Handle(Transfer_FinderProcess) & made, const TopoDS_Shape &s) {
    Handle(StepShape_ShapeDefinitionRepresentation) d;
    if (!made->FindTypedTransient(TransferBRep::ShapeMapper(made, s), STANDARD_TYPE(StepShape_ShapeDefinitionRepresentation), d)) return nullptr;
    const auto p = d->Definition().PropertyDefinition();
    return p.IsNull() ? nullptr : p->Definition().ProductDefinition();
}
extern "C" int cz_tree_write(const cz_shape *const *parts, const char *const *names, size_t count, const cz_item *item, size_t items, const cz_group_of *group, size_t groups, const char *name, cz_write write, void *ctx) {
    return guard("Writing STEP", [&]() -> int {
        prepare();
        STEPControl_Writer writer;
        Interface_Static::SetCVal("write.step.product.name", name && *name ? name : "CADZ assembly");
        std::vector<TopoDS_Shape> own;
        std::vector<const Part *> bodies;
        std::set<const void *> shared;
        for (size_t i = 0; i < count; i++) {
            TopoDS_Shape s = parts[i]->whole();
            if (!shared.insert(s.TShape().get()).second || !s.Location().IsIdentity()) {
                BRep_Builder b;
                TopoDS_Compound c;
                b.MakeCompound(c);
                b.Add(c, s);
                s = c;
            }
            own.push_back(s);
            for (const auto &p : parts[i]->parts) bodies.push_back(p.get());
        }
        BRep_Builder b;
        TopoDS_Compound root;
        b.MakeCompound(root);
        std::vector<TopoDS_Compound> sets(groups);
        for (auto &g : sets) b.MakeCompound(g);
        std::map<std::pair<const TopoDS_TShape *, const TopoDS_TShape *>, std::vector<const char *>> calls;
        const auto put = [&](int to, const TopoDS_Shape &s, const char *n) {
            TopoDS_Compound &into = to < 0 ? root : sets.at(size_t(to));
            b.Add(into, s);
            calls[{into.TShape().get(), s.TShape().get()}].push_back(n);
        };
        for (size_t i = 0; i < items; i++) {
            gp_Trsf t;
            const double *m = item[i].m;
            t.SetValues(m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11]);
            put(item[i].group, own.at(size_t(item[i].part)).Located(TopLoc_Location(t)), item[i].name);
        }
        const std::function<void(int)> close = [&](int g) {
            for (size_t i = 0; i < groups; i++)
                if (group[i].parent == g) close(int(i)), put(g, sets[i], group[i].name);
        };
        close(-1);
        const Handle(Actor) actor = new Actor;
        actor->SetGroupMode(1);
        actor->groups.insert(root.TShape().get());
        for (const auto &g : sets) actor->groups.insert(g.TShape().get());
        if (!transfer(writer, root, actor)) return 0;
        const auto made = writer.WS()->TransferWriter()->FinderProcess();
        const auto call = [&](const TopoDS_Shape &s, const char *n) {
            const auto d = productOf(made, s);
            if (d.IsNull() || d->Formation().IsNull() || d->Formation()->OfProduct().IsNull()) return;
            d->Formation()->OfProduct()->SetName(new TCollection_HAsciiString(n));
            d->Formation()->OfProduct()->SetId(new TCollection_HAsciiString(n));
        };
        for (size_t i = 0; i < count; i++) call(own[i], names[i]);
        call(root, name && *name ? name : "CADZ assembly");
        for (size_t i = 0; i < groups; i++) call(sets[i], group[i].name);
        std::map<const void *, const TopoDS_TShape *> product;
        const auto know = [&](const TopoDS_Shape &s) {
            if (const auto d = productOf(made, s); !d.IsNull()) product[d.get()] = s.TShape().get();
        };
        know(root);
        for (const auto &s : sets) know(s);
        for (const auto &s : own) know(s);
        const auto model = occ::down_cast<StepData_StepModel>(writer.Model());
        std::map<std::pair<const TopoDS_TShape *, const TopoDS_TShape *>, size_t> used;
        for (int i = 1; i <= model->NbEntities(); i++) {
            const auto u = occ::down_cast<StepRepr_NextAssemblyUsageOccurrence>(model->Value(i));
            if (u.IsNull()) continue;
            const std::pair key{product[u->RelatingProductDefinition().get()], product[u->RelatedProductDefinition().get()]};
            const auto found = calls.find(key);
            if (found == calls.end()) continue;
            if (const size_t n = used[key]++; n < found->second.size()) u->SetName(new TCollection_HAsciiString(found->second[n]));
        }
        writePaints(bodies, writer);
        return send(writer, write, ctx);
    });
}

extern "C" int cz_stl_write(const cz_shape *s, double within, double angle, cz_write write, void *ctx) {
    return guard("Writing STL", [&]() -> int {
        prepare();
        step("Making the triangles", 0);
        Handle(Meter) meter = new Meter("Making the triangles", 0, 0.85f);
        const TopoDS_Shape own = finely(s->whole(), within, angle, meter.get());

        step("Writing the file", 0.85f);
        using Corner = std::array<float, 3>;
        std::vector<std::array<Corner, 3>> all;
        for (TopExp_Explorer e(own, TopAbs_FACE); e.More(); e.Next()) {
            TopLoc_Location l;
            const auto t = BRep_Tool::Triangulation(TopoDS::Face(e.Current()), l);
            if (t.IsNull()) {
                problem = "A face could not be turned into triangles: try another detail";
                return 0;
            }
            const gp_Trsf &m = l.Transformation();
            const bool flip = (e.Current().Orientation() == TopAbs_REVERSED) != m.IsNegative();
            for (int i = 1; i <= t->NbTriangles(); i++) {
                int n[3];
                t->Triangle(i).Get(n[0], n[1], n[2]);
                if (flip) std::swap(n[1], n[2]);
                std::array<Corner, 3> c;
                for (int k = 0; k < 3; k++) {
                    const gp_Pnt p = t->Node(n[k]).Transformed(m);
                    c[k] = {float(p.X()), float(p.Y()), float(p.Z())};
                }
                if (c[0] != c[1] && c[1] != c[2] && c[0] != c[2]) all.push_back(c);
            }
        }
        for (const auto &p : s->parts) {
            if (p->loose.empty()) continue;
            for (size_t i = 0; i < p->indices.size(); i += 3) {
                std::array<Corner, 3> c;
                for (int k = 0; k < 3; k++) std::copy_n(&p->points[p->indices[i + k] * 3], 3, c[k].begin());
                all.push_back(c);
            }
        }
        if (all.empty() || all.size() > UINT32_MAX) {
            problem = all.empty() ? "There is nothing to write" : "Too many triangles: choose less detail";
            return 0;
        }
        const auto number = [](char *to, uint32_t v) { for (int k = 0; k < 4; k++) to[k] = char(v >> 8 * k); };
        std::vector<char> out(84);
        std::memcpy(out.data(), "CADZ", 4);
        number(out.data() + 80, uint32_t(all.size()));
        for (size_t i = 0; i < all.size(); i++) {
            const auto &c = all[i];
            gp_Vec n = gp_Vec(gp_Pnt(c[0][0], c[0][1], c[0][2]), gp_Pnt(c[1][0], c[1][1], c[1][2])).Crossed(gp_Vec(gp_Pnt(c[0][0], c[0][1], c[0][2]), gp_Pnt(c[2][0], c[2][1], c[2][2])));
            if (n.Magnitude() > 1e-30) n.Normalize();
            const Corner facing = {float(n.X()), float(n.Y()), float(n.Z())};
            char one[50] = {};
            char *to = one;
            for (const Corner &q : {facing, c[0], c[1], c[2]})
                for (float f : q) {
                    uint32_t v;
                    std::memcpy(&v, &f, 4);
                    number(to, v);
                    to += 4;
                }
            out.insert(out.end(), one, one + sizeof one);
            if (out.size() < 1 << 20 && i + 1 < all.size()) continue;
            check();
            if (!write(ctx, out.data(), out.size())) {
                problem = "Out of memory";
                return 0;
            }
            out.clear();
            done = 0.85f + 0.15f * float(i) / float(all.size());
        }
        return 1;
    });
}

extern "C" cz_shape *cz_regions(const cz_frame *frame, const cz_curve *c, size_t count) {
    return guard("The sketch", [&]() -> cz_shape * {
        const gp_Ax2 a = axes(frame);
        BRep_Builder b;
        TopoDS_Compound edges;
        b.MakeCompound(edges);
        int n = 0;
        for (size_t i = 0; i < count; i++) {
            const TopoDS_Edge e = edgeOf(a, c[i]);
            if (e.IsNull()) continue;
            b.Add(edges, e);
            n++;
        }
        if (n == 0) return fail("The sketch is empty");
        TopoDS_Shape wires, faces;
        if (BOPAlgo_Tools::EdgesToWires(edges, wires) != 0 || !BOPAlgo_Tools::WiresToFaces(wires, faces))
            return fail("Nothing in the sketch is closed");
        cz_shape *r = makeNamed(faces, 0);
        if (r->count() == 0) {
            delete r;
            return fail("Nothing in the sketch is closed");
        }
        return r;
    });
}

extern "C" int cz_region_at(const cz_shape *s, const cz_frame *frame, double x, double y) {
    const int r = guard("The region", [&]() -> int {
        const gp_Pnt p = at(axes(frame), x, y);
        const Map &faces = s->parts[0]->faces;
        for (int i = 1; i <= faces.Extent(); i++) {
            BRepClass_FaceClassifier k(TopoDS::Face(faces(i)), p, 1e-6);
            if (k.State() == TopAbs_IN) return i;
        }
        return 0;
    });
    return r - 1;
}

extern "C" cz_shape *cz_extrude(const cz_shape *s, const int32_t *which, size_t count, const double d[3], double start, double end, uint32_t feature) {
    return guard("Extrude", [&]() -> cz_shape * {
        if (std::abs(end - start) < 1e-6) return fail("The distance is zero");
        const gp_Vec way(dir(d));
        Pulled p(feature);
        for (size_t i = 0; i < count; i++) {
            const auto [part, face] = s->where(which[i]);
            if (!part) continue;
            const TopoDS_Shape one = p.pull(part->faces(face + 1), way * start, way * (end - start));
            if (one.IsNull()) return fail("This can't be extruded");
            p.b.Add(p.all, one);
        }
        return p.result();
    });
}

extern "C" cz_shape *cz_extrude_to(const cz_shape *s, const int32_t *which, size_t count, const double d[3], const cz_shape *body, int32_t target, const double seen[3], const double *flat, uint32_t feature) {
    return guard("Extrude", [&]() -> cz_shape * {
        TopoDS_Face stop;
        Bnd_Box around;
        if (flat) {
            stop = BRepBuilderAPI_MakeFace(gp_Pln(pnt(seen), dir(flat)), -1, 1, -1, 1).Face();
            BRepBndLib::Add(stop, around);
        } else {
            const auto [goal, index] = body->where(target);
            if (!goal) return fail("The face to stop at is gone");
            stop = TopoDS::Face(goal->faces(index + 1));
            BRepBndLib::Add(goal->shape, around);
        }
        const gp_Dir way = dir(d);
        Pulled p(feature);
        for (size_t i = 0; i < count; i++) {
            const auto [part, face] = s->where(which[i]);
            if (!part) continue;
            const TopoDS_Shape &from = part->faces(face + 1);
            GProp_GProps g;
            BRepGProp::SurfaceProperties(from, g);
            const gp_Pnt middle = g.CentreOfMass(), hit = pnt(seen);
            const auto along = [&](const gp_Pnt &q) { return gp_Vec(middle, q).Dot(way); };
            Bnd_Box box = around;
            BRepBndLib::Add(from, box);
            box.Add(hit);
            const double far = 2 * std::sqrt(box.SquareExtent()) + 10;

            const TopoDS_Face wall = extended(stop, middle, 2 * far);
            BRepAdaptor_Surface u(wall);
            double at = along(hit);
            if (u.GetType() == GeomAbs_Plane) {
                const gp_Dir n = u.Plane().Axis().Direction();
                const double slope = n.Dot(way);
                if (std::abs(slope) < 1e-4) return fail("That face runs along the extrusion: they never meet");
                at = gp_Vec(middle, u.Plane().Location()).Dot(n) / slope;
                if (std::abs(slope) > 1 - 1e-12) {
                    if (std::abs(at) < 1e-6) return fail("That face is where the extrusion starts");
                    p.b.Add(p.all, p.pull(from, gp_Vec(0, 0, 0), gp_Vec(way) * at));
                    continue;
                }
            } else {
                GeomAPI_IntCS cross(new Geom_Line(middle, way), BRep_Tool::Surface(wall));
                double least = 1e300;
                for (int k = 1; cross.IsDone() && k <= cross.NbPoints(); k++)
                    if (const double off = cross.Point(k).Distance(hit); off < least) least = off, at = along(cross.Point(k));
            }
            if (std::abs(at) < 1e-6) return fail("That face is where the extrusion starts");
            const double sign = at < 0 ? -1 : 1;
            const double length = std::max(far, 2 * std::abs(at));
            const size_t first = p.named.size();
            const TopoDS_Shape bar = p.pull(from, gp_Vec(0, 0, 0), gp_Vec(way) * (sign * length));
            if (bar.IsNull()) return fail("This can't be extruded");
            List bars, walls;
            bars.Append(bar);
            walls.Append(wall);
            BRepAlgoAPI_Splitter split;
            split.SetArguments(bars);
            split.SetTools(walls);
            split.Build();
            if (!split.IsDone() || split.HasErrors()) return fail("The extrusion can't be cut at that face");
            int kept = 0;
            for (TopExp_Explorer e(split.Shape(), TopAbs_SOLID); e.More(); e.Next()) {
                GProp_GProps v;
                BRepGProp::VolumeProperties(e.Current(), v);
                if (sign * along(v.CentreOfMass()) > std::abs(at)) continue;
                for (TopExp_Explorer q(e.Current(), TopAbs_VERTEX); q.More(); q.Next())
                    if (sign * along(BRep_Tool::Pnt(TopoDS::Vertex(q.Current()))) > length - 1e-3) return fail("That face doesn't reach across the whole shape");
                p.b.Add(p.all, outward(e.Current()));
                kept++;
            }
            if (!kept) return fail("The extrusion never meets that face");
            for (size_t n = first, end = p.named.size(); n < end; n++) {
                const auto old = p.named[n];
                for (const TopoDS_Shape &m : split.Modified(old.first)) p.named.push_back({m, old.second});
            }
        }
        return p.result();
    });
}

extern "C" cz_shape *cz_drills(const cz_frame *frame, const double *xy, size_t count, const cz_hole *h, double through, uint32_t feature) {
    return guard("Hole", [&]() -> cz_shape * {
        const double r = h->diameter / 2;
        if (r < 1e-4) return fail("The hole has no diameter");
        const gp_Ax2 a = axes(frame);
        const gp_Dir down = a.Direction().Reversed();
        BRep_Builder b;
        TopoDS_Compound all;
        b.MakeCompound(all);
        for (size_t i = 0; i < count; i++) {
            const gp_Dir seam = a.XDirection().Rotated(gp_Ax1(a.Location(), down), h->turn);
            const gp_Ax2 top(at(a, xy[i * 2], xy[i * 2 + 1]), down, seam);
            const double depth = h->depth > 0 ? h->depth : through;
            TopoDS_Shape s = BRepPrimAPI_MakeCylinder(top, r, depth).Shape();
            const auto with = [&](const TopoDS_Shape &t) {
                BRepAlgoAPI_Fuse f(s, t);
                f.SimplifyResult();
                if (f.IsDone() && !f.Shape().IsNull()) s = f.Shape();
            };
            if (h->depth > 0 && !h->flat) {
                const gp_Ax2 tip(top.Location().Translated(gp_Vec(down) * depth), down, seam);
                with(BRepPrimAPI_MakeCone(tip, r, 0, r / std::tan(59 * M_PI / 180)).Shape());
            }
            if (h->head > h->diameter && h->head_depth > 0) with(BRepPrimAPI_MakeCylinder(top, h->head / 2, h->head_depth).Shape());
            if (h->sink > h->diameter) with(BRepPrimAPI_MakeCone(top, h->sink / 2, 0, h->sink / 2).Shape());
            b.Add(all, s);
        }
        return makeNamed(all, feature);
    });
}

static const char *const doing[] = {"Joining", "Cutting", "Intersecting", "Adding"};
static cz_shape *combine(const std::vector<std::shared_ptr<Part>> &from, const cz_shape *tool, int op, const IMeshTools_Parameters &how) {
    auto r = std::make_unique<cz_shape>();
    std::vector<const Part *> touched;
    List args, tools;
    for (const auto &p : from) {
        touched.push_back(p.get());
        args.Append(p->shape);
    }
    for (const auto &p : tool->parts) tools.Append(p->shape);
    bool sound = true;
    for (const Part *p : touched) {
        if (p->sound < 0) const_cast<Part *>(p)->sound = valid(p->shape);
        sound = sound && p->sound;
    }

    double was = 0, by = 0;
    for (const Part *p : touched) was += roughVolume(p->shape, how);
    for (const auto &p : tool->parts) by += roughVolume(p->shape, how);
    const auto likely = [&](const TopoDS_Shape &x) {
        const double now = roughVolume(x, how), off = 0.004 * was + 0.1 * by;
        if (op == CZ_JOIN) return now > std::max(was, by) - off && now < was + by + off;
        if (op == CZ_CUT) return now > was - by - off && now < was + off;
        return now < std::min(was, by) + off;
    };
    const auto good = [&](const TopoDS_Shape &x) { return valid(x) && likely(x); };

    std::unique_ptr<BRepAlgoAPI_BooleanOperation> o;
    TopoDS_Shape shape;
    struct Try {
        double fuzzy;
        bool simple;
    };
    for (const auto &[fuzzy, simple] : {Try{0, true}, Try{0, false}, Try{1e-5, true}, Try{1e-4, true}, Try{1e-4, false}, Try{1e-3, true}, Try{0, true}}) {
        if (!simple && op != CZ_JOIN) continue;
        if (op == CZ_JOIN) o = std::make_unique<BRepAlgoAPI_Fuse>();
        else if (op == CZ_CUT) o = std::make_unique<BRepAlgoAPI_Cut>();
        else o = std::make_unique<BRepAlgoAPI_Common>();
        const bool last = !shape.IsNull() && fuzzy == 0 && simple;
        o->SetArguments(args);
        o->SetTools(tools);
        o->SetNonDestructive(true);
        o->SetRunParallel(true);
        o->SetFuzzyValue(fuzzy);
        Handle(Meter) meter = new Meter(doing[op & 3], 0, 0.8f);
        o->Build(meter->Start());
        check();
        if (!o->IsDone() || o->HasErrors() || o->Shape().IsNull()) return fail("These shapes can't be combined there");
        if (op == CZ_JOIN && simple) o->SimplifyResult(true, true, 1e-4);
        step("Checking the result", 0.8f);
        shape = o->Shape();
        if (last || (sound ? good(shape) : likely(shape))) break;
    }
    if (!likely(shape)) return fail("The result would lose part of the body: move it a little, or change a size");
    const bool left = TopExp_Explorer(shape, TopAbs_FACE).More();
    if (!left) return r.release();
    Handle(ShapeFix_Shape) fix;
    if (sound && !valid(shape)) {
        fix = new ShapeFix_Shape(shape);
        fix->Perform();
        shape = fix->Shape();
        if (!good(shape)) return fail("The result would be damaged: move it a little, or change a size");
    }
    const auto kept = [&](const TopoDS_Shape &f) { return fix.IsNull() ? f : fix->Context()->Apply(f); };
    const auto made = std::unique_ptr<cz_shape>(make(shape));
    const Index index(made.get());
    std::map<Part *, std::map<Paint, int>> paints;
    const auto carry = [&](const Part &x, bool body) {
        for (int i = 1; i <= x.faces.Extent(); i++) {
            const TopoDS_Shape &f = x.faces(i);
            const auto give = [&](const TopoDS_Shape &g) {
                const auto at = index.find(kept(g));
                if (!at.first) return;
                at.first->names[at.second] = x.names[i - 1];
                if (!body) return;
                at.first->paints[at.second] = x.paints[i - 1];
                paints[at.first][x.paints[i - 1]]++;
            };
            const List &after = o->Modified(f);
            for (const TopoDS_Shape &m : after) give(m);
            if (after.IsEmpty() && !o->IsDeleted(f)) give(f);
        }
    };
    for (const Part *p : touched) carry(*p, true);
    for (auto &p : made->parts) {
        auto &seen = paints[p.get()];
        const auto most = std::max_element(seen.begin(), seen.end(), [](const auto &a, const auto &b) { return a.second < b.second; });
        if (most != seen.end())
            for (size_t i = 0; i < p->paints.size(); i++)
                if (p->names[i] == 0) p->paints[i] = most->first;
        if (sound) p->sound = 1;
    }
    const std::vector<std::shared_ptr<Part>> named = made->parts;
    std::vector<std::vector<uint64_t>> old;
    for (const auto &p : named) old.push_back(p->names);
    for (const auto &p : tool->parts) carry(*p, false);
    for (size_t i = 0; i < named.size(); i++)
        for (size_t j = 0; j < old[i].size(); j++)
            if (old[i][j]) named[i]->names[j] = old[i][j];
    for (const auto &p : named) r->parts.push_back(p);
    return r.release();
}

extern "C" cz_shape *cz_boolean(const cz_shape *s, const cz_shape *tool, int op) {
    static const char *const what[] = {"Join", "Cut", "Intersect", "New body"};
    return guard(what[op & 3], [&]() -> cz_shape * {
        prepare();
        step(doing[op & 3], 0);
        const IMeshTools_Parameters how = finenessOf(s);
        const Bnd_Box near = boxOf(tool->whole());
        auto r = std::make_unique<cz_shape>();
        std::vector<std::shared_ptr<Part>> touched;
        for (const auto &p : s->parts)
            if (op != CZ_NEW && !near.IsOut(boxOf(p->shape))) touched.push_back(p);
            else if (op != CZ_INTERSECT) r->parts.push_back(p);
        const auto run = [&](const std::vector<std::shared_ptr<Part>> &some) {
            const std::unique_ptr<cz_shape> made(combine(some, tool, op, how));
            if (made) r->parts.insert(r->parts.end(), made->parts.begin(), made->parts.end());
            return made != nullptr;
        };
        if (op == CZ_JOIN && touched.size() > 1) {
            const TopoDS_Shape added = tool->whole();
            const auto apart = std::stable_partition(touched.begin(), touched.end(), [&](const auto &p) {
                check();
                BRepExtrema_DistShapeShape gap(p->shape, added);
                return !gap.IsDone() || gap.InnerSolution() || gap.Value() < 1e-4;
            });
            r->parts.insert(r->parts.end(), apart, touched.end());
            touched.erase(apart, touched.end());
        }
        if (op == CZ_JOIN && !touched.empty()) {
            if (!run(touched)) return nullptr;
        } else if (op == CZ_JOIN || op == CZ_NEW) {
            r->parts.insert(r->parts.end(), tool->parts.begin(), tool->parts.end());
        } else {
            for (const auto &p : touched)
                if (!run({p})) return nullptr;
        }
        if (r->parts.empty()) return fail("Nothing would be left");
        return r.release();
    });
}

static bool normalAt(const TopoDS_Edge &e, const TopoDS_Face &f, gp_Dir &n) {
    TopLoc_Location l;
    const auto t = BRep_Tool::Triangulation(f, l);
    if (t.IsNull() || !t->HasNormals()) return false;
    const auto p = BRep_Tool::PolygonOnTriangulation(e, t, l);
    if (p.IsNull()) return false;
    n = t->Normal(p->Node((p->NbNodes() + 1) / 2)).Transformed(l.Transformation());
    if (f.Orientation() == TopAbs_REVERSED) n.Reverse();
    return true;
}
static bool smooth(const TopoDS_Edge &e, const TopoDS_Face &f, const TopoDS_Face &g) {
    gp_Dir m, n;
    return normalAt(e, f, m) && normalAt(e, g, n) && m.Dot(n) > 0.985;
}

static void takeFace(Part &s, int i) {
    const TopoDS_Face f = TopoDS::Face(s.faces(i));
    const bool back = f.Orientation() == TopAbs_REVERSED;
    cz_face q{};
    q.name = s.names[i - 1];
    q.color = s.paints[i - 1].color;
    q.look = s.paints[i - 1].look;
    q.material = s.paints[i - 1].material;
    BRepAdaptor_Surface u(f, false);
    switch (u.GetType()) {
    case GeomAbs_Plane: {
        q.kind = CZ_PLANE;
        put(q.point, u.Plane().Location().XYZ());
        gp_Dir n = u.Plane().Axis().Direction();
        if (!u.Plane().Direct()) n.Reverse();
        if (back) n.Reverse();
        put(q.normal, n.XYZ());
        break;
    }
    case GeomAbs_Cylinder:
        q.kind = CZ_CYLINDER;
        put(q.point, u.Cylinder().Location().XYZ());
        put(q.normal, u.Cylinder().Axis().Direction().XYZ());
        q.radius = u.Cylinder().Radius();
        break;
    case GeomAbs_Cone: q.kind = CZ_CONE; break;
    case GeomAbs_Sphere: q.kind = CZ_SPHERE; q.radius = u.Sphere().Radius(); break;
    case GeomAbs_Torus: q.kind = CZ_TORUS; break;
    default: q.kind = CZ_OTHER;
    }
    TopLoc_Location l;
    const auto t = BRep_Tool::Triangulation(f, l);
    if (!t.IsNull()) {
        const gp_Trsf &m = l.Transformation();
        const uint32_t first = uint32_t(s.points.size() / 3);
        for (int k = 1; k <= t->NbNodes(); k++) {
            const gp_Pnt p = t->Node(k).Transformed(m);
            gp_Dir n = t->Normal(k).Transformed(m);
            if (back) n.Reverse();
            for (double v : {p.X(), p.Y(), p.Z()}) s.points.push_back(float(v));
            for (double v : {n.X(), n.Y(), n.Z()}) s.normals.push_back(float(v));
        }
        gp_XYZ middle;
        for (int k = 1; k <= t->NbTriangles(); k++) {
            int a, b, c;
            t->Triangle(k).Get(a, b, c);
            if (back != m.IsNegative()) std::swap(b, c);
            for (int v : {a, b, c}) s.indices.push_back(first + v - 1);
            s.owners.push_back(i - 1);
            const gp_XYZ x = t->Node(a).Transformed(m).XYZ(), y = t->Node(b).Transformed(m).XYZ(), z = t->Node(c).Transformed(m).XYZ();
            const double size = (y - x).Crossed(z - x).Modulus() / 2;
            q.area += size;
            middle += (x + y + z) * (size / 3);
            s.volume += x.Dot(y.Crossed(z)) / 6;
        }
        if (q.area > 0) put(q.center, middle / q.area);
    }
    s.face_info.push_back(q);
}
static void takeEdges(Part &s) {
    NCollection_IndexedDataMap<TopoDS_Shape, List, TopTools_ShapeMapHasher> beside;
    TopExp::MapShapesAndAncestors(s.shape, TopAbs_EDGE, TopAbs_FACE, beside);
    s.closed = s.shape.ShapeType() == TopAbs_SOLID;
    for (int i = 1; i <= beside.Extent(); i++) {
        const TopoDS_Edge e = TopoDS::Edge(beside.FindKey(i));
        if (BRep_Tool::Degenerated(e)) continue;
        const List &fs = beside(i);
        if (fs.IsEmpty()) continue;
        const TopoDS_Face f = TopoDS::Face(fs.First());
        if (BRep_Tool::IsClosed(e, f)) continue;
        if (fs.Extent() < 2) s.closed = false;
        cz_edge q{};
        q.faces[0] = s.faces.FindIndex(f) - 1;
        q.faces[1] = fs.Extent() > 1 ? s.faces.FindIndex(fs.Last()) - 1 : -1;
        q.smooth = fs.Extent() > 1 && smooth(e, f, TopoDS::Face(fs.Last()));
        BRepAdaptor_Curve u(e);
        q.kind = u.GetType() == GeomAbs_Line ? CZ_LINE : u.GetType() == GeomAbs_Circle ? CZ_CIRCLE : -1;
        if (q.kind == CZ_CIRCLE) {
            put(q.center, u.Circle().Location().XYZ());
            put(q.axis, u.Circle().Axis().Direction().XYZ());
            q.radius = u.Circle().Radius();
        }
        TopLoc_Location l;
        const auto t = BRep_Tool::Triangulation(f, l);
        if (t.IsNull()) continue;
        const auto p = BRep_Tool::PolygonOnTriangulation(e, t, l);
        if (p.IsNull()) continue;
        q.first = int32_t(s.lines.size() / 3);
        q.count = p->NbNodes();
        for (int k = 1; k <= p->NbNodes(); k++) {
            const gp_Pnt v = t->Node(p->Node(k)).Transformed(l.Transformation());
            for (double x : {v.X(), v.Y(), v.Z()}) s.lines.push_back(float(x));
        }
        s.edge_info.push_back(q);
        s.edges.push_back(e);
    }
}

extern "C" const cz_mesh *cz_tessellate(cz_shape *s) {
    if (s->ready) return &s->mesh;
    return guard("Triangles", [&]() -> const cz_mesh * {
        prepare();
        step("Drawing", 0.7f);
        std::vector<Part *> todo;
        for (const auto &p : s->parts)
            if (!p->ready) todo.push_back(p.get());
        if (!todo.empty()) {
            const IMeshTools_Parameters how = finenessOf(s);
            BRep_Builder b;
            TopoDS_Compound some;
            b.MakeCompound(some);
            for (const Part *p : todo) b.Add(some, p->shape);
            if (!s->fine) draw(some, how, "Drawing", 0.7f, 0.95f);

            std::vector<std::pair<TopoDS_Face, Handle(Poly_Triangulation)>> bare;
            std::set<const void *> seen;
            for (const Part *p : todo)
                for (int i = 1; i <= p->faces.Extent(); i++) {
                    TopLoc_Location l;
                    const TopoDS_Face f = TopoDS::Face(p->faces(i));
                    const auto t = BRep_Tool::Triangulation(f, l);
                    if (!t.IsNull() && !t->HasNormals() && seen.insert(t.get()).second) bare.push_back({f, t});
                }
            each(bare.size(), [&](size_t i) { BRepLib_ToolTriangulatedShape::ComputeNormals(bare[i].first, bare[i].second); });
            each(todo.size(), [&](size_t i) {
                Part &p = *todo[i];
                p.points.clear(), p.normals.clear(), p.lines.clear(), p.indices.clear(), p.owners.clear(), p.face_info.clear(), p.edge_info.clear(), p.edges.clear();
                p.volume = 0;
                for (int k = 1; k <= p.faces.Extent(); k++) takeFace(p, k);
                takeEdges(p);
                if (!s->fine) p.within = how.Deflection, p.angle = how.Angle;
                p.ready = true;
            });
        }

        cz_mesh &m = s->mesh;
        m = {};
        s->part_info.clear(), s->face_info.clear(), s->edge_info.clear();
        for (int k = 0; k < 3; k++) m.lo[k] = 1e300, m.hi[k] = -1e300;
        for (const auto &p : s->parts) {
            cz_part q{};
            q.first_face = s->face_info.size();
            q.first_edge = s->edge_info.size();
            q.edges = p->edge_info.size();
            q.points = p->points.data(), q.normals = p->normals.data(), q.lines = p->lines.data();
            q.indices = p->indices.data(), q.owners = p->owners.data();
            q.vertices = p->points.size() / 3, q.triangles = p->owners.size();
            q.closed = p->closed && p->volume > 0;
            q.own = p->loose.empty() ? p.get() : nullptr;
            for (int k = 0; k < 3; k++) q.lo[k] = 1e300, q.hi[k] = -1e300;
            for (size_t i = 0; i < p->points.size(); i++) {
                q.lo[i % 3] = std::min(q.lo[i % 3], double(p->points[i]));
                q.hi[i % 3] = std::max(q.hi[i % 3], double(p->points[i]));
            }
            for (int k = 0; k < 3; k++) m.lo[k] = std::min(m.lo[k], q.lo[k]), m.hi[k] = std::max(m.hi[k], q.hi[k]);
            for (cz_edge e : p->edge_info) {
                e.part = int32_t(s->part_info.size());
                for (int32_t &f : e.faces)
                    if (f >= 0) f += int32_t(q.first_face);
                s->edge_info.push_back(e);
            }
            s->face_info.insert(s->face_info.end(), p->face_info.begin(), p->face_info.end());
            m.triangles += q.triangles;
            s->part_info.push_back(q);
        }
        if (!m.triangles) return fail("There is nothing to show");
        m.parts = s->part_info.data(), m.faces = s->face_info.data(), m.edges = s->edge_info.data();
        m.part_count = s->part_info.size(), m.face_count = s->face_info.size(), m.edge_count = s->edge_info.size();
        s->ready = true;
        return &m;
    });
}

static std::atomic<bool> enough{false};
static bool fineStopped() {
    cz_tick();
    return enough;
}
static void goOn() {
    if (fineStopped()) throw Stopped();
}
struct Quiet : Message_ProgressIndicator {
    bool UserBreak() override { return fineStopped(); }
    void Show(const Message_ProgressScope &, const bool) override {}
};
extern "C" void cz_fine_stop(int on) { enough = on != 0; }
struct cz_fine {
    std::shared_ptr<const Part> part;
    std::vector<cz_sight> sights;
    std::vector<char> chosen;
    double within = 0;
    std::vector<float> points, normals, lines;
    std::vector<uint32_t> indices, owners;
    std::vector<int32_t> spans;
};
extern "C" cz_fine *cz_fine_of(const void *own) {
    auto f = new cz_fine;
    f->part = static_cast<const Part *>(own)->shared_from_this();
    return f;
}
extern "C" void cz_fine_look(cz_fine *f, const cz_sight *s) { f->sights.push_back(*s); }
extern "C" void cz_fine_free(cz_fine *f) { delete f; }
extern "C" size_t cz_fine_triangles(const cz_fine *f) { return f->owners.size(); }
extern "C" void cz_fine_use(const cz_fine *f, cz_part *to) {
    to->points = f->points.data(), to->normals = f->normals.data(), to->lines = f->lines.data();
    to->indices = f->indices.data(), to->owners = f->owners.data(), to->spans = f->spans.data();
    to->vertices = f->points.size() / 3, to->triangles = f->owners.size();
}

static std::vector<char> facesToRefine(const cz_fine &f, double within) {
    const Part &p = *f.part;
    const size_t n = p.names.size();
    std::vector<char> seen(n), chosen(n);
    std::vector<double> size(n);
    std::vector<Bnd_Box> box(n);
    for (size_t t = 0; t < p.owners.size(); t++)
        for (int k = 0; k < 3; k++) {
            const float *v = &p.points[p.indices[t * 3 + k] * 3];
            box[p.owners[t]].Update(v[0], v[1], v[2]);
        }
    goOn();
    for (size_t i = 0; i < n; i++) {
        if (box[i].IsVoid()) continue;
        const gp_XYZ lo = box[i].CornerMin().XYZ(), hi = box[i].CornerMax().XYZ();
        const gp_XYZ mid = (lo + hi) / 2, half = (hi - lo) / 2;
        size[i] = half.Modulus();
        const auto off = [&](const double *way, const double *at, double room) {
            double d = 0, reach = 0;
            for (int k = 0; k < 3; k++) d += (mid.Coord(k + 1) - at[k]) * way[k], reach += std::abs(way[k]) * half.Coord(k + 1);
            return std::abs(d) > room + reach;
        };
        for (const cz_sight &s : f.sights) seen[i] |= !off(s.right, s.at, s.wide) && !off(s.up, s.at, s.high);
    }
    const auto rough = [&](double radius) { return std::min(p.within, radius * p.angle * p.angle / 8) > 2 * within; };
    std::vector<int> todo;
    const auto add = [&](int i) {
        if (i >= 0 && seen[i] && !chosen[i]) chosen[i] = 1, todo.push_back(i);
    };
    std::vector<std::vector<int>> bent(n);
    for (const cz_edge &e : p.edge_info) {
        if (e.kind == CZ_LINE || e.count < 2) continue;
        for (int k = 0; k < 2; k++)
            if (e.faces[k] >= 0 && e.faces[1 - k] >= 0) bent[e.faces[k]].push_back(e.faces[1 - k]);
        double radius = e.radius;
        if (e.kind != CZ_CIRCLE) {
            Bnd_Box all;
            for (int j = 0; j < e.count; j++) {
                const float *v = &p.lines[(e.first + j) * 3];
                all.Update(v[0], v[1], v[2]);
            }
            radius = std::sqrt(all.SquareExtent()) / 2;
        }
        if (rough(radius)) add(e.faces[0]), add(e.faces[1]);
    }
    for (size_t i = 0; i < n; i++)
        if (p.face_info[i].kind != CZ_PLANE && rough(p.face_info[i].radius > 0 ? p.face_info[i].radius : size[i])) add(int(i));
    while (!todo.empty()) {
        const int i = todo.back();
        todo.pop_back();
        for (const int j : bent[i]) add(j);
    }
    return chosen;
}

extern "C" int cz_fine_make(cz_fine *f, const cz_fine *was, double within) {
    return guard("Drawing", [&]() -> int {
        prepare();
        const Part &p = *f->part;
        f->chosen = facesToRefine(*f, within);
        const auto count = std::count(f->chosen.begin(), f->chosen.end(), 1);
        if (count == 0 || count > 6000) return 0;
        if (was && was->within <= within && was->within > within / 5) {
            bool all = true;
            for (size_t i = 0; i < f->chosen.size(); i++) all &= was->chosen[i] >= f->chosen[i];
            if (all) return 2;
        }
        f->within = within;
        BRep_Builder b;
        TopoDS_Compound from;
        b.MakeCompound(from);
        double largest = 0;
        for (size_t i = 0; i < f->chosen.size(); i++) {
            if (!f->chosen[i]) continue;
            const TopoDS_Face face = TopoDS::Face(p.faces(int(i) + 1));
            b.Add(from, face);
            const int kind = p.face_info[i].kind;
            if (kind == CZ_SPHERE || kind == CZ_TORUS || kind == CZ_OTHER) largest = std::max(largest, std::sqrt(boxOf(face).SquareExtent()));
        }
        const TopoDS_Shape own = BRepBuilderAPI_Copy(from, false, false).Shape();
        IMeshTools_Parameters how;
        how.Deflection = within;
        how.DeflectionInterior = std::max(within, largest * 3e-5);
        how.Angle = how.AngleInterior = std::min(p.angle, 0.2);
        how.InParallel = true;
        Handle(Quiet) meter = new Quiet;
        BRepMesh_IncrementalMesh(own, how, meter->Start());
        goOn();
        Map faces, copies, edges, edge_copies;
        TopExp::MapShapes(from, TopAbs_FACE, faces), TopExp::MapShapes(own, TopAbs_FACE, copies);
        TopExp::MapShapes(from, TopAbs_EDGE, edges), TopExp::MapShapes(own, TopAbs_EDGE, edge_copies);
        if (faces.Extent() != copies.Extent() || edges.Extent() != edge_copies.Extent()) return 0;

        std::vector<TopoDS_Face> now(f->chosen.size());
        f->points = p.points, f->normals = p.normals;
        for (size_t i = 0; i < f->chosen.size(); i++) {
            if (!f->chosen[i]) continue;
            const TopoDS_Face face = TopoDS::Face(copies(faces.FindIndex(p.faces(int(i) + 1))));
            TopLoc_Location l;
            const auto t = BRep_Tool::Triangulation(face, l);
            if (t.IsNull() || t->NbTriangles() == 0) continue;
            BRepLib_ToolTriangulatedShape::ComputeNormals(face, t);
            now[i] = face;
            const bool back = face.Orientation() == TopAbs_REVERSED;
            const gp_Trsf &m = l.Transformation();
            const uint32_t first = uint32_t(f->points.size() / 3);
            for (int k = 1; k <= t->NbNodes(); k++) {
                const gp_Pnt v = t->Node(k).Transformed(m);
                gp_Dir d = t->Normal(k).Transformed(m);
                if (back) d.Reverse();
                for (double x : {v.X(), v.Y(), v.Z()}) f->points.push_back(float(x));
                for (double x : {d.X(), d.Y(), d.Z()}) f->normals.push_back(float(x));
            }
            for (int k = 1; k <= t->NbTriangles(); k++) {
                int x, y, z;
                t->Triangle(k).Get(x, y, z);
                if (back != m.IsNegative()) std::swap(y, z);
                for (int v : {x, y, z}) f->indices.push_back(first + v - 1);
                f->owners.push_back(uint32_t(i));
            }
            goOn();
        }
        for (size_t t = 0; t < p.owners.size(); t++) {
            if (!now[p.owners[t]].IsNull()) continue;
            f->indices.insert(f->indices.end(), &p.indices[t * 3], &p.indices[t * 3] + 3);
            f->owners.push_back(p.owners[t]);
        }
        for (size_t j = 0; j < p.edge_info.size(); j++) {
            const cz_edge &e = p.edge_info[j];
            const int32_t first = int32_t(f->lines.size() / 3);
            for (const int32_t i : e.faces) {
                if (i < 0 || now[i].IsNull() || int32_t(f->lines.size() / 3) > first) continue;
                TopLoc_Location l;
                const auto t = BRep_Tool::Triangulation(now[i], l);
                const auto line = BRep_Tool::PolygonOnTriangulation(TopoDS::Edge(edge_copies(edges.FindIndex(p.edges[j]))), t, l);
                if (line.IsNull()) continue;
                for (int k = 1; k <= line->NbNodes(); k++) {
                    const gp_Pnt v = t->Node(line->Node(k)).Transformed(l.Transformation());
                    for (double x : {v.X(), v.Y(), v.Z()}) f->lines.push_back(float(x));
                }
            }
            if (int32_t(f->lines.size() / 3) == first) f->lines.insert(f->lines.end(), p.lines.begin() + e.first * 3, p.lines.begin() + (e.first + e.count) * 3);
            f->spans.push_back(first);
            f->spans.push_back(int32_t(f->lines.size() / 3) - first);
        }
        return 1;
    });
}

extern "C" double cz_area(const cz_shape *s, int32_t i) {
    return guard("Area", [&]() -> double {
        const auto [part, face] = s->where(i);
        if (!part) return 0;
        if (!part->loose.empty()) return part->face_info[face].area;
        GProp_GProps g;
        BRepGProp::SurfaceProperties(part->faces(face + 1), g);
        return std::abs(g.Mass());
    });
}

// OCCT integrates some offset faces wrongly: those go by their triangles
static void mend(const TopoDS_Shape &shape, const IMeshTools_Parameters &how, double &volume, gp_XYZ &center, double &area) {
    Map wrong;
    for (TopExp_Explorer e(shape, TopAbs_FACE); e.More(); e.Next()) {
        const TopoDS_Face f = TopoDS::Face(e.Current());
        const auto kind = BRepAdaptor_Surface(f, false).GetType();
        if (kind < GeomAbs_BezierSurface || kind == GeomAbs_OtherSurface) continue;
        GProp_GProps g;
        BRepGProp::SurfaceProperties(f, g);
        TopLoc_Location l;
        if (BRep_Tool::Triangulation(f, l).IsNull()) BRepMesh_IncrementalMesh(f, how);
        const double was = std::abs(g.Mass()), drawn = drawnArea(f);
        if (drawn <= 0 || std::abs(was - drawn) < 0.02 * drawn + 2 * how.Deflection * std::sqrt(drawn)) continue;
        wrong.Add(f), area += drawn - was;
    }
    if (wrong.IsEmpty()) return;
    const gp_XYZ o = center;
    gp_XYZ moment(0, 0, 0);
    volume = 0;
    for (TopExp_Explorer e(shape, TopAbs_FACE); e.More(); e.Next()) {
        const TopoDS_Face f = TopoDS::Face(e.Current());
        if (f.Orientation() != TopAbs_FORWARD && f.Orientation() != TopAbs_REVERSED) continue;
        if (!wrong.Contains(f)) {
            BRepGProp_Face face(f);
            BRepGProp_Domain edges(f);
            BRepGProp_Vinert v;
            v.SetLocation(gp_Pnt(o));
            if (face.NaturalRestriction()) v.Perform(face);
            else v.Perform(face, edges);
            volume += v.Mass(), moment += v.CentreOfMass().XYZ() * v.Mass();
            continue;
        }
        TopLoc_Location l;
        const auto t = BRep_Tool::Triangulation(f, l);
        for (int i = 1; i <= t->NbTriangles(); i++) {
            int n[3];
            t->Triangle(i).Get(n[0], n[1], n[2]);
            if (f.Orientation() == TopAbs_REVERSED) std::swap(n[1], n[2]);
            const gp_XYZ a = t->Node(n[0]).Transformed(l).XYZ() - o, b = t->Node(n[1]).Transformed(l).XYZ() - o, c = t->Node(n[2]).Transformed(l).XYZ() - o;
            const double m = a.Dot(b.Crossed(c)) / 6;
            volume += m, moment += (o + (a + b + c) / 4) * m;
        }
    }
    if (std::abs(volume) > 1e-12) center = moment / volume;
}
extern "C" int cz_measure(const cz_shape *s, cz_props *p) {
    return guard("Measure", [&]() -> int {
        *p = {};
        double p_area = 0;
        const TopoDS_Shape shape = s->whole();
        GProp_GProps v, a;
        BRepGProp::VolumeProperties(shape, v);
        BRepGProp::SurfaceProperties(shape, a);
        p->volume = v.Mass();
        p->area = a.Mass();
        gp_XYZ center = v.CentreOfMass().XYZ();
        mend(shape, finenessOf(s), p->volume, center, p->area);
        put(p->center, center);
        Bnd_Box box;
        BRepBndLib::AddOptimal(shape, box, false, false);
        for (const auto &q : s->parts) {
            if (q->loose.empty()) continue;
            for (size_t i = 0; i < q->points.size(); i += 3) box.Add(gp_Pnt(q->points[i], q->points[i + 1], q->points[i + 2]));
            for (const cz_face &f : q->face_info) p_area += f.area;
        }
        p->area += p_area;
        if (!box.IsVoid()) box.Get(p->lo[0], p->lo[1], p->lo[2], p->hi[0], p->hi[1], p->hi[2]);
        for (TopExp_Explorer e(shape, TopAbs_SOLID); e.More(); e.Next()) p->solids++;
        p->faces = s->count();
        const bool large = p->faces > 2000;
        p->valid = large ? std::all_of(s->parts.begin(), s->parts.end(), [](const auto &q) { return !q->loose.empty() || (q->sound < 0 ? valid(q->shape) : q->sound > 0); }) : valid(shape);
        return 1;
    });
}
