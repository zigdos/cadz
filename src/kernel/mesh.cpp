#include "round.hpp"
#include <Geom2dAPI_Interpolate.hxx>
#include <Geom2d_BSplineCurve.hxx>
#include <Geom2d_Line.hxx>
#include <GeomAPI_Interpolate.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_Circle.hxx>
#include <Geom_Plane.hxx>
#include <queue>

using Tri = std::array<uint32_t, 3>;

static double across(const gp_XYZ &p, const gp_XYZ &a, const gp_XYZ &b) {
    const gp_XYZ d = b - a;
    const double n = d.Modulus();
    return n < 1e-12 ? (p - a).Modulus() : d.Crossed(p - a).Modulus() / n;
}

struct Soup {
    std::vector<gp_XYZ> points;
    std::vector<Tri> tris;
    std::vector<uint32_t> colors;
    std::vector<Tri> beside;
    std::vector<int> body;
    std::vector<double> volume;
    size_t open = 0, crowded = 0, turned = 0;
    double reach = 0;

    gp_XYZ facing(size_t t) const {
        const Tri &c = tris[t];
        return (points[c[1]] - points[c[0]]).Crossed(points[c[2]] - points[c[0]]);
    }
    double height(size_t t) const {
        const Tri &c = tris[t];
        double most = 0;
        for (int k = 0; k < 3; k++) most = std::max(most, (points[c[k]] - points[c[(k + 1) % 3]]).Modulus());
        return most < 1e-12 ? 0 : facing(t).Modulus() / most;
    }

    void weld(const cz_soup &from, double scale, double within) {
        points.clear(), tris.clear(), colors.clear();
        std::vector<gp_XYZ> all(from.count);
        std::vector<uint32_t> to(from.count);
        const double cell = within * 4;
        std::unordered_map<uint64_t, std::vector<uint32_t>> grid;
        const auto key = [](int64_t x, int64_t y, int64_t z) { return uint64_t(x) * 73856093u ^ uint64_t(y) * 19349663u << 7 ^ uint64_t(z) * 83492791u << 13; };
        for (size_t i = 0; i < from.count; i++) {
            const gp_XYZ p(from.points[i * 3] * scale, from.points[i * 3 + 1] * scale, from.points[i * 3 + 2] * scale);
            int64_t lo[3], hi[3];
            for (int k = 0; k < 3; k++) {
                lo[k] = int64_t(std::floor((p.Coord(k + 1) - within) / cell));
                hi[k] = int64_t(std::floor((p.Coord(k + 1) + within) / cell));
            }
            uint32_t found = UINT32_MAX;
            for (int64_t x = lo[0]; x <= hi[0]; x++)
                for (int64_t y = lo[1]; y <= hi[1]; y++)
                    for (int64_t z = lo[2]; z <= hi[2]; z++) {
                        const auto g = grid.find(key(x, y, z));
                        if (g == grid.end()) continue;
                        for (const uint32_t n : g->second)
                            if (n < found && (points[n] - p).Modulus() <= within) found = n;
                    }
            if (found == UINT32_MAX) {
                found = uint32_t(points.size());
                points.push_back(p);
                grid[key(int64_t(std::floor(p.X() / cell)), int64_t(std::floor(p.Y() / cell)), int64_t(std::floor(p.Z() / cell)))].push_back(found);
            }
            to[i] = found;
        }
        for (size_t t = 0; t < from.triangles; t++) {
            Tri c;
            for (int k = 0; k < 3; k++) c[k] = to[from.corners[t * 3 + k]];
            if (c[0] == c[1] || c[1] == c[2] || c[0] == c[2]) continue;
            tris.push_back(c);
            colors.push_back(from.colors ? from.colors[t] : CZ_NO_COLOR);
        }
    }

    struct Half {
        uint32_t a, b, t, k;
        bool operator<(const Half &o) const { return std::tie(a, b, t, k) < std::tie(o.a, o.b, o.t, o.k); }
    };
    bool pair(const std::vector<Half> &all, size_t from, size_t to) {
        if ((to - from) % 2) return false;
        const gp_XYZ o = points[all[from].a];
        gp_XYZ axis = points[all[from].b] - o;
        axis /= axis.Modulus();
        gp_XYZ x, y;
        struct Turn {
            long at;
            bool back;
            const Half *h;
        };
        std::vector<Turn> round;
        const long whole = 62832;
        for (size_t i = from; i < to; i++) {
            const Half &h = all[i];
            gp_XYZ d = points[tris[h.t][(h.k + 2) % 3]] - o;
            d -= axis * d.Dot(axis);
            if (d.Modulus() < 1e-12) return false;
            if (i == from) x = d / d.Modulus(), y = axis.Crossed(x);
            const long at = std::lround(std::atan2(d.Dot(y), d.Dot(x)) * 1e4);
            round.push_back({((at % whole) + whole) % whole, tris[h.t][h.k] != h.a, &h});
        }
        std::sort(round.begin(), round.end(), [](const Turn &p, const Turn &q) { return std::tie(p.at, p.back) < std::tie(q.at, q.back); });
        const size_t n = round.size(), first = round[0].back ? 0 : 1;
        for (size_t i = 0; i < n; i++)
            if (round[(first + i) % n].back != (i % 2 == 0)) return false;
        for (size_t i = 0; i < n; i += 2) {
            const Half &p = *round[(first + i) % n].h, &q = *round[(first + i + 1) % n].h;
            beside[p.t][p.k] = q.t, beside[q.t][q.k] = p.t;
        }
        return true;
    }
    void apart() {
        std::vector<uint32_t> up(tris.size() * 3);
        for (uint32_t i = 0; i < up.size(); i++) up[i] = i;
        const auto top = [&](uint32_t i) {
            while (up[i] != i) i = up[i] = up[up[i]];
            return i;
        };
        const auto spot = [&](uint32_t t, uint32_t v) {
            for (uint32_t k = 0; k < 3; k++)
                if (tris[t][k] == v) return t * 3 + k;
            return t * 3;
        };
        for (uint32_t t = 0; t < tris.size(); t++)
            for (uint32_t k = 0; k < 3; k++)
                for (const uint32_t v : {tris[t][k], tris[t][(k + 1) % 3]}) up[top(spot(t, v))] = top(spot(beside[t][k], v));
        std::vector<gp_XYZ> own;
        std::vector<uint32_t> number(up.size(), UINT32_MAX);
        std::vector<Tri> now(tris.size());
        for (uint32_t t = 0; t < tris.size(); t++)
            for (uint32_t k = 0; k < 3; k++) {
                uint32_t &n = number[top(t * 3 + k)];
                if (n == UINT32_MAX) n = uint32_t(own.size()), own.push_back(points[tris[t][k]]);
                now[t][k] = n;
            }
        points = std::move(own), tris = std::move(now);
    }

    void join() {
        open = crowded = turned = 0;
        beside.assign(tris.size(), {UINT32_MAX, UINT32_MAX, UINT32_MAX});
        std::vector<Half> all;
        all.reserve(tris.size() * 3);
        for (uint32_t t = 0; t < tris.size(); t++)
            for (uint32_t k = 0; k < 3; k++) {
                const uint32_t a = tris[t][k], b = tris[t][(k + 1) % 3];
                all.push_back({std::min(a, b), std::max(a, b), t, k});
            }
        std::sort(all.begin(), all.end());
        for (size_t i = 0, j; i < all.size(); i = j) {
            for (j = i; j < all.size() && all[j].a == all[i].a && all[j].b == all[i].b; j++) {}
            if (j - i == 1) open++;
            else if (j - i > 2) crowded += !pair(all, i, j);
            else beside[all[i].t][all[i].k] = all[i + 1].t, beside[all[i + 1].t][all[i + 1].k] = all[i].t;
        }
    }
    // Walls inside a body leave three triangles at an edge: only the outside stays
    bool unwall() {
        std::vector<uint32_t> up(tris.size());
        for (uint32_t i = 0; i < up.size(); i++) up[i] = i;
        const auto top = [&](uint32_t i) {
            while (up[i] != i) i = up[i] = up[up[i]];
            return i;
        };
        const auto along = [&](uint32_t t, uint32_t a, uint32_t b) {
            for (int k = 0; k < 3; k++)
                if (tris[t][k] == a && tris[t][(k + 1) % 3] == b) return true;
            return false;
        };
        std::map<std::pair<uint32_t, uint32_t>, std::vector<uint32_t>> seams;
        std::vector<char> done(tris.size(), 0);
        for (uint32_t s = 0; s < tris.size(); s++) {
            if (done[s]) continue;
            std::vector<uint32_t> todo{s};
            done[s] = 1;
            while (!todo.empty()) {
                const uint32_t t = todo.back();
                todo.pop_back();
                for (int k = 0; k < 3; k++) {
                    const uint32_t o = beside[t][k], a = tris[t][k], b = tris[t][(k + 1) % 3];
                    if (o == UINT32_MAX) {
                        seams[{std::min(a, b), std::max(a, b)}].push_back(t);
                        continue;
                    }
                    if (done[o]) {
                        if (along(o, a, b)) return false;
                        continue;
                    }
                    if (along(o, a, b)) std::swap(tris[o][1], tris[o][2]), std::swap(beside[o][0], beside[o][2]);
                    up[top(o)] = top(t), done[o] = 1;
                    todo.push_back(o);
                }
            }
        }
        std::map<uint32_t, int> sheets;
        std::vector<double> size;
        const auto sheet = [&](uint32_t t) {
            const auto [at, fresh] = sheets.try_emplace(top(t), int(size.size()));
            if (fresh) size.push_back(0);
            return at->second;
        };
        using Side = std::pair<int, bool>;
        std::set<std::vector<Side>> meets;
        std::vector<int> group;
        const auto lead = [&](int i) {
            while (group[size_t(i)] != i) i = group[size_t(i)];
            return i;
        };
        for (const auto &[e, all] : seams) {
            std::vector<Side> m;
            for (const uint32_t t : all) m.push_back({sheet(t), along(t, e.first, e.second)});
            while (group.size() < size.size()) group.push_back(int(group.size()));
            for (const Side &x : m) group[size_t(lead(x.first))] = lead(m[0].first);
            std::sort(m.begin(), m.end());
            meets.insert(std::move(m));
        }
        const gp_XYZ o = points[0];
        for (uint32_t t = 0; t < tris.size(); t++)
            if (const auto at = sheets.find(top(t)); at != sheets.end()) {
                const Tri &c = tris[t];
                size[size_t(at->second)] += (points[c[0]] - o).Dot((points[c[1]] - o).Crossed(points[c[2]] - o)) / 6;
            }
        std::vector<char> keep(size.size(), 0);
        for (int g = 0; g < int(group.size()); g++) {
            if (lead(g) != g) continue;
            std::vector<int> mine;
            std::vector<int> bit(group.size(), -1);
            for (int i = 0; i < int(group.size()); i++)
                if (lead(i) == g) bit[size_t(i)] = int(mine.size()), mine.push_back(i);
            if (mine.size() > 14) return false;
            std::vector<const std::vector<Side> *> own;
            for (const auto &m : meets)
                if (bit[size_t(m[0].first)] >= 0) own.push_back(&m);
            double most = 0;
            uint32_t best = 0;
            for (uint32_t some = 1; some < 1u << mine.size(); some++) {
                std::vector<int> way(mine.size(), 0);
                bool fits = true;
                std::vector<std::array<Side, 2>> pairs;
                for (const auto *m : own) {
                    std::vector<Side> in;
                    for (const Side &x : *m)
                        if (some >> bit[size_t(x.first)] & 1) in.push_back({bit[size_t(x.first)], x.second});
                    if (in.empty()) continue;
                    if (in.size() != 2) {
                        fits = false;
                        break;
                    }
                    pairs.push_back({in[0], in[1]});
                }
                double sum = 0;
                for (size_t i = 0; i < mine.size() && fits; i++) {
                    if (!(some >> i & 1) || way[i]) continue;
                    way[i] = 1;
                    double part = 0;
                    for (bool more = true; more && fits;) {
                        more = false;
                        for (const auto &[x, y] : pairs) {
                            const int turn = x.second == y.second ? -1 : 1;
                            int &p = way[size_t(x.first)], &q = way[size_t(y.first)];
                            if (p && !q) q = p * turn, more = true;
                            else if (q && !p) p = q * turn, more = true;
                            else if (p && q != p * turn) fits = false;
                        }
                    }
                    for (size_t j = i; j < mine.size(); j++)
                        if (way[j] && std::abs(way[j]) == 1) part += way[j] * size[size_t(mine[j])], way[j] *= 2;
                    sum += std::abs(part);
                }
                if (fits && sum > most * (1 + 1e-9)) most = sum, best = some;
            }
            if (!best) return false;
            for (size_t i = 0; i < mine.size(); i++) keep[size_t(mine[i])] = best >> i & 1;
        }
        std::vector<Tri> left;
        std::vector<uint32_t> paint;
        for (uint32_t t = 0; t < tris.size(); t++) {
            const auto at = sheets.find(top(t));
            if (at != sheets.end() && !keep[size_t(at->second)]) continue;
            left.push_back(tris[t]), paint.push_back(colors[t]);
        }
        tris = std::move(left), colors = std::move(paint);
        join();
        return open + crowded == 0;
    }
    void flip(uint32_t t) {
        std::swap(tris[t][1], tris[t][2]);
        std::swap(beside[t][0], beside[t][2]);
    }
    void orient() {
        body.assign(tris.size(), -1);
        volume.clear();
        for (uint32_t s = 0; s < tris.size(); s++) {
            if (body[s] >= 0) continue;
            const int n = int(volume.size());
            double sum = 0;
            std::vector<uint32_t> todo{s};
            body[s] = n;
            while (!todo.empty()) {
                const uint32_t t = todo.back();
                todo.pop_back();
                const Tri c = tris[t];
                sum += points[c[0]].Dot(points[c[1]].Crossed(points[c[2]])) / 6;
                for (int k = 0; k < 3; k++) {
                    const uint32_t o = beside[t][k];
                    if (o == UINT32_MAX) continue;
                    const uint32_t a = c[k], b = c[(k + 1) % 3];
                    bool same = false;
                    for (int j = 0; j < 3; j++) same = same || (tris[o][j] == a && tris[o][(j + 1) % 3] == b);
                    if (body[o] >= 0) {
                        turned += same;
                        continue;
                    }
                    if (same) flip(o);
                    body[o] = n;
                    todo.push_back(o);
                }
            }
            volume.push_back(sum);
        }
    }

    bool holds(int b, const gp_XYZ &p) const {
        const gp_XYZ way(0.5773, 0.2113, 0.7887);
        int n = 0;
        for (size_t t = 0; t < tris.size(); t++) {
            if (body[t] != b) continue;
            const gp_XYZ o = points[tris[t][0]], e = points[tris[t][1]] - o, f = points[tris[t][2]] - o;
            const gp_XYZ h = way.Crossed(f);
            const double d = e.Dot(h);
            if (std::abs(d) < 1e-15) continue;
            const gp_XYZ s = p - o;
            const double u = s.Dot(h) / d;
            const gp_XYZ q = s.Crossed(e);
            const double v = way.Dot(q) / d;
            if (u >= 0 && v >= 0 && u + v <= 1 && f.Dot(q) / d > 0) n++;
        }
        return n & 1;
    }
};

struct Finder {
    const Soup &s;
    double flat;
    const std::vector<int> &region;
    std::vector<gp_XYZ> normal;
    std::vector<double> height;
    std::vector<std::vector<uint32_t>> own;
    std::vector<std::vector<int>> next;
    std::vector<int> taken;
    std::vector<Turned> found;
    static constexpr double widest = 24.5 * M_PI / 180;

    Finder(const Soup &soup, double within, const std::vector<int> &regions, size_t count) : s(soup), flat(within), region(regions), normal(soup.tris.size()), height(soup.tris.size()), own(count), next(count), taken(soup.tris.size(), -1) {
        for (uint32_t t = 0; t < s.tris.size(); t++) {
            normal[t] = s.facing(t);
            if (const double n = normal[t].Modulus(); n > 1e-30) normal[t] /= n;
            height[t] = s.height(t);
            own[region[t]].push_back(t);
            for (const uint32_t q : s.beside[t])
                if (region[q] != region[t]) next[region[t]].push_back(region[q]);
        }
        for (size_t r = 0; r < count; r++) {
            std::sort(next[r].begin(), next[r].end());
            next[r].erase(std::unique(next[r].begin(), next[r].end()), next[r].end());
            std::stable_sort(own[r].begin(), own[r].end(), [&](uint32_t a, uint32_t b) { return height[a] > height[b]; });
        }
    }
    const gp_XYZ &way(int r) const { return normal[own[r][0]]; }
    bool open(int r, int like) const { return taken[own[r][0]] < 0 && s.colors[own[r][0]] == s.colors[own[like][0]]; }

    std::vector<int> walk(int from, int to) const {
        std::vector<int> all{from, to};
        double turned = std::acos(std::clamp(way(from).Dot(way(to)), -1.0, 1.0));
        for (int side = 0; side < 2; side++) {
            for (size_t n = 0; n < 24 && turned < 2.5; n++) {
                const int last = all.back(), before = all[all.size() - 2];
                gp_XYZ about = way(before).Crossed(way(last));
                const double was = about.Modulus();
                about /= was;
                int best = -1;
                double most = 0.9, by = 0;
                for (const int q : next[last]) {
                    if (!open(q, last) || way(last).Dot(way(q)) < 0.9) continue;
                    const gp_XYZ c = way(last).Crossed(way(q));
                    const double now = c.Modulus();
                    if (now < was * 0.6 || now > was * 1.7 || c.Dot(about) / now < most) continue;
                    if (std::find(all.begin(), all.end(), q) != all.end()) continue;
                    best = q, most = c.Dot(about) / now, by = std::asin(std::min(1.0, now));
                }
                if (best < 0) break;
                all.push_back(best);
                turned += by;
            }
            std::reverse(all.begin(), all.end());
        }
        return all;
    }

    bool fits(const Turned &c, uint32_t t, double within) const {
        double lo = 0, hi = 0, start = -1;
        gp_XYZ mid(0, 0, 0);
        for (const uint32_t v : s.tris[t]) {
            const gp_XYZ &p = s.points[v];
            if (std::abs(c.far(p)) > within) return false;
            mid += p / 3;
            if (c.wide(p) < flat * 4) continue;
            const double u = c.angle(p);
            if (start < 0) start = u;
            lo = std::min(lo, nearest(u - start)), hi = std::max(hi, nearest(u - start));
        }
        if (hi - lo > std::min(widest, c.step * 2.2)) return false;
        return height[t] < flat || normal[t].Dot(c.out(mid)) * (c.inward ? -1 : 1) > std::cos((c.step * 0.75 + 0.02) / c.lean() + flat / height[t]);
    }
    std::vector<uint32_t> grow(const Turned &c, const std::vector<int> &from, double within) const {
        std::vector<uint32_t> got;
        std::unordered_map<uint32_t, bool> seen;
        const uint32_t color = s.colors[own[from[0]][0]];
        const auto take = [&](uint32_t t) {
            if (taken[t] >= 0 || s.colors[t] != color || !seen.emplace(t, true).second) return;
            if (fits(c, t, within)) got.push_back(t);
        };
        for (const int r : from) take(own[r][0]);
        for (size_t i = 0; i < got.size(); i++)
            for (const uint32_t q : s.beside[got[i]]) take(q);
        return got;
    }
    std::vector<uint32_t> dots(const std::vector<uint32_t> &tris) const {
        std::vector<uint32_t> all;
        for (const uint32_t t : tris) all.insert(all.end(), s.tris[t].begin(), s.tris[t].end());
        std::sort(all.begin(), all.end());
        all.erase(std::unique(all.begin(), all.end()), all.end());
        return all;
    }
    std::vector<gp_XYZ> spots(const std::vector<uint32_t> &all) const {
        std::vector<gp_XYZ> o;
        const size_t skip = std::max<size_t>(1, all.size() / 3000);
        for (size_t i = 0; i < all.size(); i += skip) o.push_back(s.points[all[i]]);
        return o;
    }
    std::vector<double> angles(const Turned &c) const {
        std::vector<double> u;
        for (const uint32_t v : dots(c.tris))
            if (c.wide(s.points[v]) > flat * 4) u.push_back(c.angle(s.points[v]));
        std::sort(u.begin(), u.end());
        const double same = std::max(1e-4, flat * 3 / c.r);
        std::vector<double> o;
        for (const double x : u)
            if (o.empty() || x - o.back() > same) o.push_back(x);
        if (o.size() > 1 && o.front() + 2 * M_PI - o.back() < same) o.pop_back();
        return o;
    }

    bool fit(std::vector<int> strips, Turned &c) const {
        std::vector<gp_XYZ> normals, some;
        std::vector<uint32_t> tris;
        for (const int r : strips) {
            normals.push_back(way(r)), some.push_back(s.points[s.tris[own[r][0]][0]]);
            tris.insert(tris.end(), own[r].begin(), own[r].end());
        }
        if (tris.size() > 20000) return false;
        const auto seen = dots(tris);
        if (!c.begin(normals, some, spots(seen), flat)) return false;
        std::vector<double> steps;
        for (const int r : strips) {
            double lo = 0, hi = 0, start = -1;
            for (const uint32_t t : own[r])
                for (const uint32_t v : s.tris[t])
                    if (c.wide(s.points[v]) > flat * 4) {
                        if (start < 0) start = c.angle(s.points[v]);
                        const double u = nearest(c.angle(s.points[v]) - start);
                        lo = std::min(lo, u), hi = std::max(hi, u);
                    }
            steps.push_back(hi - lo);
        }
        std::nth_element(steps.begin(), steps.begin() + steps.size() / 2, steps.end());
        c.step = steps[steps.size() / 2];
        if (c.step > widest || c.step < 1e-4) return false;
        const uint32_t t = own[strips[0]][0];
        c.inward = normal[t].Dot(c.out((s.points[s.tris[t][0]] + s.points[s.tris[t][1]] + s.points[s.tris[t][2]]) / 3)) < 0;
        for (const double loose : {8.0, 4.0, 2.0, 1.0, 1.0}) {
            c.tris = grow(c, strips, c.limit(flat) * loose);
            if (c.tris.size() < 4) return false;
            Turned better = c;
            const auto all = spots(dots(c.tris));
            if (!better.refine(all, c.k != 0) || (c.k != 0 && !better.upright(all)) || better.worst(all) > c.worst(all) * 1.5 + 1e-9) continue;
            c = better;
        }
        neat(c);
        c.tris = grow(c, strips, c.limit(flat));
        const std::vector<double> u = angles(c);
        if (u.size() < 5) return false;
        double gap = u.front() + 2 * M_PI - u.back(), start = u.back();
        for (size_t i = 1; i < u.size(); i++)
            if (u[i] - u[i - 1] > gap) gap = u[i] - u[i - 1], start = u[i - 1];
        if (2 * M_PI - gap < (u.size() < 7 ? M_PI / 4 - 0.01 : M_PI / 9)) return false;
        c.wraps = gap <= std::min(widest, c.step * 2.2);
        c.turn(start + gap / 2);
        for (const uint32_t t : c.tris) c.area += s.facing(t).Modulus();
        for (const uint32_t v : dots(c.tris)) {
            c.off = std::max(c.off, std::abs(c.far(s.points[v])));
            if (c.wide(s.points[v]) < flat * 4) {
                if (c.apex != UINT32_MAX) return false;
                c.apex = v;
            }
        }
        return true;
    }
    void neat(Turned &c) const {
        const auto all = spots(dots(c.tris));
        const double most = std::max(c.worst(all) * 1.5, c.limit(flat) / 2);
        const auto better = [&](Turned q) {
            if (q.worst(all) <= most) c = q;
        };
        for (int i = 1; i <= 3; i++)
            if (std::abs(c.a.Coord(i)) > 1 - 1e-6) {
                gp_XYZ to(0, 0, 0);
                to.SetCoord(i, c.a.Coord(i) > 0 ? 1 : -1);
                Turned q = c;
                q.aim(to);
                better(q);
            }
        const auto round = [](double v) { return std::round(v * 1e3) / 1e3; };
        Turned q = c;
        for (int i = 1; i <= 3; i++)
            if (std::abs(c.a.Coord(i)) < 0.999999) q.o.SetCoord(i, round(q.o.Coord(i)));
        better(q);
        q = c;
        if (c.k == 0) q.r = round(q.r), better(q);
    }

    void run() {
        std::set<std::pair<int, int>> tried;
        std::vector<Turned> parts;
        const auto keep = [&](Turned &c) {
            for (const uint32_t t : c.tris) taken[t] = int(found.size());
            found.push_back(std::move(c));
        };
        for (int r = 0; r < int(own.size()); r++) {
            if ((r & 63) == 0) check();
            for (const int q : next[r]) {
                if (q < r || taken[own[r][0]] >= 0 || !open(q, r) || tried.count({r, q})) continue;
                const double turn = way(r).Dot(way(q));
                if (turn > 1 - 1e-7 || turn < std::cos(widest)) continue;
                const std::vector<int> all = walk(r, q);
                for (size_t i = 1; i < all.size(); i++) tried.insert(std::minmax(all[i - 1], all[i]));
                for (int cut = 0; cut < 4; cut++) {
                    if (all.size() < size_t(4 + (cut & 1) + (cut >> 1))) continue;
                    Turned c;
                    if (!fit(std::vector<int>(all.begin() + (cut & 1), all.end() - (cut >> 1)), c)) continue;
                    if (c.wraps) keep(c);
                    else parts.push_back(std::move(c));
                    break;
                }
            }
        }
        std::vector<std::tuple<bool, double, size_t>> order;
        for (size_t i = 0; i < parts.size(); i++) order.push_back({parts[i].off > flat * 0.1, -parts[i].area, i});
        std::sort(order.begin(), order.end());
        for (const auto &[rough, area, i] : order)
            if (std::none_of(parts[i].tris.begin(), parts[i].tris.end(), [&](uint32_t t) { return taken[t] >= 0; })) keep(parts[i]);
        unslice();
    }
    void unslice() {
        std::vector<char> slice(found.size(), 0);
        for (uint32_t t = 0; t < s.tris.size(); t++) {
            const int mine = taken[t];
            if (mine < 0 || found[mine].wraps || slice[mine]) continue;
            const Turned &c = found[mine];
            if (c.k == 0 && c.off <= flat * 0.1) continue;
            for (int k = 0; k < 3; k++) {
                const uint32_t q = s.beside[t][k];
                if (taken[q] < 0 || taken[q] == mine || found[taken[q]].wraps || normal[t].Dot(normal[q]) < std::cos(widest)) continue;
                const gp_XYZ p = s.points[s.tris[t][k]], way = s.points[s.tris[t][(k + 1) % 3]] - p;
                if (std::abs(way.Dot(c.at(c.angle(p), 1) - c.at(c.angle(p), 0))) < way.Modulus() * c.lean() * 0.5) slice[mine] = 1;
            }
        }
        std::vector<Turned> left;
        for (size_t i = 0; i < found.size(); i++)
            if (!slice[i]) left.push_back(std::move(found[i]));
        found = std::move(left);
    }
};

struct Unfit {
    int round;
};

struct Solidifier {
    Soup &s;
    double flat;
    std::vector<Turned> rounds;
    std::vector<int> region;
    std::vector<char> alone;
    std::vector<gp_Ax3> planes;
    std::vector<double> off;

    using Way = std::pair<uint32_t, uint32_t>;
    std::vector<std::vector<Way>> out, own;
    std::vector<char> corner;

    Solidifier(Soup &soup, double within) : s(soup), flat(within), alone(soup.tris.size(), 0) {}

    void find() {
        regions();
        Finder f(s, flat, region, planes.size());
        f.run();
        rounds = std::move(f.found);
    }
    bool isRound(int r) const { return r < int(rounds.size()); }

    void regions() {
        std::vector<uint32_t> order(s.tris.size());
        std::vector<double> height(s.tris.size());
        std::vector<gp_XYZ> normal(s.tris.size());
        for (uint32_t t = 0; t < order.size(); t++) {
            order[t] = t;
            height[t] = s.height(t);
            normal[t] = s.facing(t);
            if (const double n = normal[t].Modulus(); n > 1e-30) normal[t] /= n;
        }
        std::stable_sort(order.begin(), order.end(), [&](uint32_t a, uint32_t b) { return height[a] > height[b]; });
        region.assign(s.tris.size(), -1);
        for (const Turned &c : rounds) {
            for (const uint32_t t : c.tris) region[t] = int(planes.size());
            planes.emplace_back();
            off.push_back(c.off);
        }
        for (const uint32_t seed : order) {
            if (region[seed] >= 0) continue;
            if (normal[seed].Modulus() < 0.5) throw std::runtime_error("flat triangles");
            const int r = int(planes.size());
            const gp_XYZ o = s.points[s.tris[seed][0]], n = normal[seed];
            double far = 0;
            std::queue<uint32_t> todo;
            todo.push(seed);
            region[seed] = r;
            while (!todo.empty()) {
                const uint32_t t = todo.front();
                todo.pop();
                for (const uint32_t c : s.tris[t]) far = std::max(far, std::abs((s.points[c] - o).Dot(n)));
                for (const uint32_t q : s.beside[t]) {
                    if (region[q] >= 0 || alone[q] || alone[seed] || s.colors[q] != s.colors[seed]) continue;
                    if (height[q] > flat && normal[q].Dot(n) < std::cos(0.003 + 2 * flat / height[q])) continue;
                    if (std::any_of(s.tris[q].begin(), s.tris[q].end(), [&](uint32_t c) { return std::abs((s.points[c] - o).Dot(n)) > flat; })) continue;
                    region[q] = r;
                    todo.push(q);
                }
            }
            planes.push_back(gp_Ax3(gp_Pnt(o), gp_Dir(n)));
            off.push_back(far);
        }
    }

    uint32_t after(uint32_t from, uint32_t at) const {
        const auto &o = out[at];
        return o[0].first == from ? o[1].first : o[0].first;
    }
    int beyond(uint32_t from, uint32_t to) const {
        for (const Way &w : out[to])
            if (w.first == from) return int(w.second);
        throw std::runtime_error("an open outline");
    }
    bool bent(uint32_t v) const { return isRound(int(out[v][0].second)) || isRound(int(out[v][1].second)); }

    std::vector<std::vector<uint32_t>> loopsOf(int r) const {
        const bool round = isRound(r);
        const gp_XYZ px = planes[r].XDirection().XYZ(), py = planes[r].YDirection().XYZ();
        std::multimap<uint32_t, uint32_t> ways;
        for (const Way &w : own[r]) ways.insert(w);
        std::vector<std::vector<uint32_t>> all;
        while (!ways.empty()) {
            std::vector<uint32_t> loop;
            uint32_t was = ways.begin()->first, now = ways.begin()->second;
            const uint32_t start = was;
            ways.erase(ways.begin());
            loop.push_back(was);
            while (now != start) {
                loop.push_back(now);
                const auto [lo, hi] = ways.equal_range(now);
                if (lo == hi) throw std::runtime_error("an open outline");
                auto best = lo;
                if (std::next(lo) != hi) {
                    const gp_XYZ y = round ? rounds[r].a : py, x = round ? y.Crossed(rounds[r].out(s.points[now]) * (rounds[r].inward ? -1 : 1)) : px;
                    const gp_XYZ back = s.points[was] - s.points[now];
                    double least = 10;
                    for (auto i = lo; i != hi; ++i) {
                        const gp_XYZ d = s.points[i->second] - s.points[now];
                        double a = std::atan2(d.Dot(y), d.Dot(x)) - std::atan2(back.Dot(y), back.Dot(x));
                        while (a <= 1e-9) a += 2 * M_PI;
                        if (a < least) least = a, best = i;
                    }
                }
                was = now, now = best->second;
                ways.erase(best);
            }
            all.push_back(std::move(loop));
        }
        return all;
    }

    struct Face {
        const Turned *round;
        gp_XYZ o, n;
        double far(const gp_XYZ &p) const { return round ? round->far(p) : (p - o).Dot(n); }
        gp_XYZ way(const gp_XYZ &p) const { return round ? round->out(p) : n; }
    };
    Face faceOf(int r) const {
        if (isRound(r)) return {&rounds[r], {}, {}};
        return {nullptr, planes[r].Location().XYZ(), planes[r].Direction().XYZ()};
    }
    static bool meet(const Face &a, const Face &b, gp_XYZ &p) {
        for (int i = 0; i < 30; i++) {
            const double f = a.far(p), g = b.far(p);
            if (std::abs(f) + std::abs(g) < 1e-10) return true;
            const gp_XYZ u = a.way(p), v = b.way(p);
            const double c = u.Dot(v), d = 1 - c * c;
            if (d < 1e-6) return false;
            p -= u * ((f - g * c) / d) + v * ((g - f * c) / d);
        }
        return std::abs(a.far(p)) + std::abs(b.far(p)) < 1e-7;
    }

    void split(uint32_t a, uint32_t b, uint32_t p) {
        for (const auto &[from, to] : {Way{a, b}, Way{b, a}})
            for (Way &w : out[from]) {
                if (w.first != to) continue;
                for (Way &q : own[w.second])
                    if (q == Way{from, to}) q.second = p;
                own[w.second].push_back({p, to});
                out[p].push_back({to, w.second});
                w.first = p;
            }
    }
    uint32_t place(int r, uint32_t a, uint32_t b) {
        gp_XYZ p;
        const Turned &c = rounds[r];
        const double ua = nearest(c.angle(s.points[a])), ub = nearest(c.angle(s.points[b])), part = ua / (ua - ub);
        p = c.at(0, c.height(s.points[a]) * (1 - part) + c.height(s.points[b]) * part);
        const Face mine = faceOf(r), other = faceOf(beyond(a, b) == r ? beyond(b, a) : beyond(a, b));
        if (!meet(mine, other, p)) throw Unfit{r};
        s.points.push_back(p);
        out.emplace_back(), corner.push_back(0);
        split(a, b, uint32_t(s.points.size() - 1));
        return uint32_t(s.points.size() - 1);
    }
    void seam(int r) {
        Turned &c = rounds[r];
        c.low = c.high = UINT32_MAX;
        std::vector<std::vector<uint32_t>> loops = loopsOf(r);
        const double same = std::max(1e-4, flat * 4 / c.r);
        int low = -1, high = -1;
        std::vector<std::vector<double>> u(loops.size());
        for (size_t i = 0; i < loops.size(); i++) {
            double sum = 0;
            for (const uint32_t v : loops[i]) {
                if (v == c.apex) throw Unfit{r};
                u[i].push_back(c.angle(s.points[v]));
            }
            for (size_t j = 0; j < u[i].size(); j++) sum += nearest(u[i][(j + 1) % u[i].size()] - u[i][j]);
            const long turns = std::lround(sum / (2 * M_PI)) * (c.inward ? -1 : 1);
            if (turns == 0) continue;
            int &at = turns > 0 ? low : high;
            if (std::abs(turns) != 1 || at >= 0) throw Unfit{r};
            at = int(i);
        }
        if (c.apex != UINT32_MAX ? low >= 0 || high < 0 : (low < 0) != (high < 0)) throw Unfit{r};
        if (low < 0 && high < 0) {
            if (c.wraps) throw Unfit{r};
            return;
        }
        const int first = low >= 0 ? low : high;
        struct Hit {
            int dots = 0, lines = 0;
            size_t at = 0;
        };
        const auto hit = [&](size_t i, double to) {
            Hit h;
            for (size_t j = 0; j < u[i].size(); j++) {
                const double a = nearest(u[i][j] - to), b = nearest(u[i][(j + 1) % u[i].size()] - to);
                if (std::abs(a) < same) h.dots++, h.at = j;
                else if (std::abs(b) >= same && a * b < 0 && std::abs(a - b) < M_PI) h.lines++, h.at = j;
            }
            return h;
        };
        double best = 0, score = -1;
        for (size_t j = 0; j < u[first].size() && score < 3; j++) {
            double worth = 0;
            for (size_t i = 0; i < loops.size() && worth >= 0; i++) {
                const Hit h = hit(i, u[first][j]);
                if (int(i) != low && int(i) != high) worth = h.dots + h.lines ? -1 : worth;
                else if (h.dots + h.lines != 1) worth = -1;
                else if (h.dots) worth += 1 + (out[loops[i][h.at]].size() != 2) * 0.5;
            }
            if (worth > score) score = worth, best = u[first][j];
        }
        if (score < 0) throw Unfit{r};
        std::vector<Hit> at(loops.size());
        for (const int i : {low, high})
            if (i >= 0) at[i] = hit(size_t(i), best);
        c.turn(best);
        for (const int i : {low, high}) {
            if (i < 0) continue;
            uint32_t v = loops[i][at[i].at];
            if (at[i].lines) v = place(r, v, loops[i][(at[i].at + 1) % loops[i].size()]);
            corner[v] = 1;
            (i == low ? c.low : c.high) = v;
        }
    }

    void corners() {
        out.assign(s.points.size(), {});
        own.assign(planes.size(), {});
        for (uint32_t t = 0; t < s.tris.size(); t++)
            for (int k = 0; k < 3; k++)
                if (region[s.beside[t][k]] != region[t]) {
                    out[s.tris[t][k]].push_back({s.tris[t][(k + 1) % 3], uint32_t(region[t])});
                    own[region[t]].push_back({s.tris[t][k], s.tris[t][(k + 1) % 3]});
                }
        corner.assign(s.points.size(), 0);
        for (size_t t = 0; t < alone.size(); t++)
            if (alone[t])
                for (const uint32_t v : s.tris[t]) corner[v] = 1;
        for (size_t r = 0; r < rounds.size(); r++) {
            if ((r & 63) == 0) check();
            note([&] { seam(int(r)); });
        }
        told();
        for (uint32_t v = 0; v < out.size(); v++) {
            const auto &o = out[v];
            if (o.empty() || corner[v]) continue;
            if (o.size() != 2) {
                corner[v] = 1;
                continue;
            }
            const gp_XYZ &a = s.points[o[0].first], &b = s.points[o[1].first], &p = s.points[v];
            corner[v] = bent(v) ? (p - a).Dot(b - p) < 0.7 * (p - a).Modulus() * (b - p).Modulus() : across(p, a, b) > flat || (a - p).Dot(b - p) > 0;
        }
        std::vector<char> seen(out.size(), 0);
        for (const char ends : {1, 0})
            for (uint32_t v = 0; v < out.size(); v++) {
                if (out[v].empty() || corner[v] != ends || seen[v]) continue;
                corner[v] = 1;
                for (const Way &w : out[v]) {
                    uint32_t was = v, now = w.first;
                    while (!corner[now]) {
                        seen[now] = 1;
                        const uint32_t next = after(was, now);
                        was = now, now = next;
                    }
                }
            }
        for (bool more = true; more;) {
            more = false;
            for (uint32_t v = 0; v < out.size(); v++) {
                if (!corner[v]) continue;
                for (const Way &w : out[v]) {
                    if (isRound(int(w.second)) || (rounds.size() && isRound(beyond(v, w.first)))) continue;
                    std::vector<uint32_t> mid;
                    uint32_t was = v, now = w.first;
                    while (!corner[now]) {
                        mid.push_back(now);
                        const uint32_t next = after(was, now);
                        was = now, now = next;
                    }
                    double most = now == v ? 0 : flat * 2;
                    uint32_t far = UINT32_MAX;
                    for (const uint32_t m : mid)
                        if (const double d = across(s.points[m], s.points[v], s.points[now]); d > most) most = d, far = m;
                    if (far != UINT32_MAX) corner[far] = 1, more = true;
                }
            }
        }
    }

    bool loosen(const BRepCheck_Analyzer &seen) {
        std::vector<char> bad(faces.size(), 0), unfit(rounds.size(), 0);
        bool more = false;
        for (size_t r = 0; r < bad.size(); r++) {
            if (seen.IsValid(faces[r].first)) continue;
            bad[r] = 1;
            if (isRound(int(r))) unfit[r] = 1;
        }
        if (std::none_of(unfit.begin(), unfit.end(), [](char c) { return c; }))
            for (size_t r = 0; r < bad.size(); r++)
                for (const Way &w : bad[r] ? own[r] : std::vector<Way>())
                    if (const int q = beyond(w.first, w.second); isRound(q)) unfit[q] = 1;
        if (std::any_of(unfit.begin(), unfit.end(), [](char c) { return c; })) {
            drop(unfit);
            return true;
        }
        for (size_t t = 0; t < region.size(); t++)
            if (bad[region[t]] && !alone[t]) alone[t] = 1, more = true;
        if (!more && !rounds.empty()) return rounds.clear(), true;
        return more;
    }
    void drop(const std::vector<char> &unfit) {
        std::vector<Turned> left;
        for (size_t r = 0; r < rounds.size(); r++)
            if (!unfit[r]) left.push_back(std::move(rounds[r]));
        rounds = std::move(left);
    }

    BRep_Builder b;
    std::vector<double> loose;
    std::vector<TopoDS_Vertex> dots;
    struct Line {
        TopoDS_Edge edge;
        uint32_t from, next;
    };
    std::unordered_map<uint64_t, Line> lines;

    const TopoDS_Vertex &dot(uint32_t v) {
        if (dots[v].IsNull()) b.MakeVertex(dots[v], gp_Pnt(s.points[v]), std::max(1e-7, loose[v] * 1.2 + flat));
        return dots[v];
    }
    static Handle(Geom2d_Curve) trace(const Turned &c, const std::vector<double> &t, const std::vector<gp_XYZ> &p, bool straight) {
        std::vector<gp_XY> q;
        for (const gp_XYZ &v : p) q.push_back(c.flat(v));
        const size_t mid = q.size() / 2;
        for (size_t i = mid + 1; i < q.size(); i++) q[i].SetX(q[i - 1].X() + nearest(q[i].X() - q[i - 1].X()));
        for (size_t i = mid; i-- > 0;) q[i].SetX(q[i + 1].X() + nearest(q[i].X() - q[i + 1].X()));
        if (straight) {
            gp_XY way = q.back() - q.front();
            const bool ring = std::abs(way.X()) * c.r > std::abs(way.Y());
            way = ring ? gp_XY(way.X() > 0 ? 1 : -1, 0) : gp_XY(0, way.Y() > 0 ? 1 : -1);
            const gp_XY from = q[mid] - way * t[mid];
            return new Geom2d_Line(gp_Pnt2d(from), gp_Dir2d(way));
        }
        Handle(NCollection_HArray1<gp_Pnt2d>) all = new NCollection_HArray1<gp_Pnt2d>(1, int(q.size()));
        Handle(NCollection_HArray1<double>) at = new NCollection_HArray1<double>(1, int(q.size()));
        for (size_t i = 0; i < q.size(); i++) all->SetValue(int(i) + 1, gp_Pnt2d(q[i])), at->SetValue(int(i) + 1, t[i]);
        Geom2dAPI_Interpolate make(all, at, false, 1e-12);
        make.Perform();
        if (!make.IsDone()) return {};
        return make.Curve();
    }
    void finish(const TopoDS_Edge &e, const Handle(Geom_Curve) &curve, const std::vector<double> &t, const std::vector<gp_XYZ> &p, bool straight, std::initializer_list<int> sides, uint32_t from, uint32_t to) {
        double most = 0;
        for (const int r : sides) {
            if (!isRound(r)) {
                const Face f = faceOf(r);
                for (const double x : t) most = std::max(most, std::abs(f.far(curve->Value(x).XYZ())));
                continue;
            }
            const Handle(Geom2d_Curve) on = trace(rounds[r], t, p, straight);
            if (on.IsNull()) throw Unfit{r};
            for (size_t i = 1; i < t.size(); i++)
                for (const double part : {0.0, 0.3, 0.7, 1.0}) {
                    const double x = t[i - 1] * (1 - part) + t[i] * part;
                    most = std::max(most, (rounds[r].lift(on->Value(x).XY()) - curve->Value(x).XYZ()).Modulus());
                }
            b.UpdateEdge(e, on, surfaces[r], TopLoc_Location(), 1e-7);
        }
        int small = -1;
        double may = 1e9;
        for (const int r : sides)
            if (isRound(r)) {
                may = std::min(may, std::max(flat * 20, rounds[r].r * 5e-3));
                if (small < 0 || rounds[r].area < rounds[small].area) small = r;
            }
        if (most > may) throw Unfit{small};
        b.Range(e, t.front(), t.back());
        const double ends = std::max(std::max(loose[from], loose[to]) * 1.1 + flat / 2, most * 1.2);
        b.UpdateEdge(e, std::max(1e-7, ends));
        for (const auto &[v, x] : {std::pair<uint32_t, double>{from, t.front()}, {to, t.back()}}) b.UpdateVertex(dot(v), std::max(ends * 1.05, (curve->Value(x).XYZ() - s.points[v]).Modulus() * 1.1));
    }
    std::vector<Handle(Geom_Surface)> surfaces;

    static bool crossing(const Face &a, const Face &b, const std::vector<gp_XYZ> &p, double near, std::vector<gp_XYZ> &all) {
        const int parts = p.size() < 4 ? 8 : 4;
        for (size_t i = 0; i < p.size(); i++) {
            gp_XYZ v = p[i];
            if (!meet(a, b, v) || (v - p[i]).Modulus() > near * 20) return false;
            if (i) {
                const gp_XYZ was = all.back();
                const double size = (v - was).Modulus();
                for (int n = 1; n < parts; n++) {
                    gp_XYZ m = was + (v - was) * (double(n) / parts);
                    const gp_XYZ guess = m;
                    if (!meet(a, b, m) || (m - guess).Modulus() > size * 0.04) return false;
                    all.push_back(m);
                }
            }
            all.push_back(v);
        }
        return true;
    }
    Line curved(std::vector<uint32_t> way, int r, int q) {
        const int main = isRound(r) ? r : q, other = main == r ? q : r;
        const Turned &c = rounds[main];
        const double near = std::max(flat * 2, c.off * 2);
        std::vector<gp_XYZ> p;
        for (const uint32_t v : way) p.push_back(s.points[v]);
        std::vector<double> u{c.angle(p[0])};
        double low = c.height(p[0]), high = low, mean = 0;
        for (size_t i = 0; i < p.size(); i++) {
            if (i) u.push_back(u.back() + nearest(c.angle(p[i]) - u.back()));
            const double h = c.height(p[i]);
            low = std::min(low, h), high = std::max(high, h), mean += h / double(p.size());
        }
        const auto [least, most] = std::minmax_element(u.begin(), u.end());
        const Face side = faceOf(other);
        std::vector<double> t;
        std::vector<gp_XYZ> all;
        Handle(Geom_Curve) curve;
        bool straight = true;
        if ((*most - *least) * c.r < near && high - low > (*most - *least) * c.r) {
            const double turn = (*most + *least) / 2;
            gp_XYZ from = c.at(turn, c.height(p.front())), to = c.at(turn, c.height(p.back()));
            const double size = (to - from).Modulus();
            curve = new Geom_Line(gp_Pnt(from), gp_Dir(to - from));
            for (const double part : {0.0, 0.5, 1.0}) t.push_back(size * part), all.push_back(from + (to - from) * part);
        } else {
            const double leans = side.round ? (side.round->a.Crossed(c.a)).Modulus() * std::max(c.r, side.round->r) + side.round->wide(c.o) : side.n.Crossed(c.a).Modulus() * c.r;
            const bool ring = high - low < near * 2 && leans < near * 2;
            if (ring) {
                if (u.back() < u.front()) std::reverse(u.begin(), u.end()), std::reverse(way.begin(), way.end());
                if (u.back() - u.front() < 1e-7) throw Unfit{main};
                curve = new Geom_Circle(gp_Ax2(gp_Pnt(c.o + c.a * mean), gp_Dir(c.a), gp_Dir(c.x)), c.r + c.k * mean);
                for (int i = 0; i <= 8; i++) t.push_back(u.front() + (u.back() - u.front()) * i / 8), all.push_back(c.at(t.back(), mean));
            } else {
                straight = false;
                if (!crossing(faceOf(main), side, p, near, all)) {
                    all.clear();
                    for (size_t i = 0; i < p.size(); i++)
                        for (int n = i ? 1 : 4; n <= 4; n++) {
                            const double part = n / 4.0;
                            all.push_back(i ? c.at(u[i - 1] * (1 - part) + u[i] * part, c.height(p[i - 1]) * (1 - part) + c.height(p[i]) * part) : c.at(u[0], c.height(p[0])));
                        }
                }
                Handle(NCollection_HArray1<gp_Pnt>) dots3 = new NCollection_HArray1<gp_Pnt>(1, int(all.size()));
                Handle(NCollection_HArray1<double>) at = new NCollection_HArray1<double>(1, int(all.size()));
                for (size_t i = 0; i < all.size(); i++) {
                    t.push_back(i ? t.back() + (all[i] - all[i - 1]).Modulus() : 0);
                    if (i && t[i] - t[i - 1] < 1e-9) throw Unfit{main};
                    dots3->SetValue(int(i) + 1, gp_Pnt(all[i])), at->SetValue(int(i) + 1, t[i]);
                }
                GeomAPI_Interpolate make(dots3, at, false, 1e-12);
                make.Perform();
                if (!make.IsDone()) throw Unfit{main};
                curve = make.Curve();
            }
        }
        Line l{{}, way[0], way[1]};
        b.MakeEdge(l.edge, curve, 1e-7);
        b.Add(l.edge, dot(way.front()).Oriented(TopAbs_FORWARD));
        b.Add(l.edge, dot(way.back()).Oriented(TopAbs_REVERSED));
        finish(l.edge, curve, t, all, straight, {r, q}, way.front(), way.back());
        return l;
    }

    std::vector<TopoDS_Edge> sidesOf(std::vector<uint32_t> loop, uint32_t start, bool back, int r) {
        const auto first = std::find_if(loop.begin(), loop.end(), [&](uint32_t v) { return start == UINT32_MAX ? corner[v] != 0 : v == start; });
        if (first == loop.end()) throw std::runtime_error("no corners");
        std::rotate(loop.begin(), first, loop.end());
        if (back) std::reverse(loop.begin() + 1, loop.end());
        const auto id = [](uint32_t x, uint32_t y) { return uint64_t(x) << 32 | y; };
        std::vector<TopoDS_Edge> all;
        for (size_t i = 0; i < loop.size();) {
            size_t j = i + 1;
            while (j < loop.size() && !corner[loop[j]]) j++;
            std::vector<uint32_t> way(loop.begin() + i, loop.begin() + j);
            way.push_back(loop[j % loop.size()]);
            const uint32_t from = way.front(), to = way.back();
            const uint64_t key = std::min(id(from, way[1]), id(to, way[way.size() - 2]));
            Line &l = lines[key];
            if (l.edge.IsNull()) {
                const int q = back ? beyond(way[1], way[0]) : beyond(way[0], way[1]);
                if (isRound(r) || isRound(q)) l = curved(way, r, q);
                else {
                    BRepBuilderAPI_MakeEdge make(dot(from), dot(to));
                    if (!make.IsDone()) throw std::runtime_error("a short edge");
                    l = {make.Edge(), from, way[1]};
                    b.UpdateEdge(l.edge, std::max(1e-7, std::max(loose[from], loose[to]) * 1.1 + flat / 2));
                }
            }
            all.push_back(l.from == from && l.next == way[1] ? l.edge : TopoDS::Edge(l.edge.Reversed()));
            i = j;
        }
        return all;
    }

    TopoDS_Face roundFace(int r) {
        const Turned &c = rounds[r];
        TopoDS_Face face;
        b.MakeFace(face, surfaces[r], TopLoc_Location(), 1e-7);
        TopoDS_Wire main;
        std::vector<TopoDS_Edge> low, high;
        std::vector<TopoDS_Wire> wires;
        const auto wire = [&](const std::vector<TopoDS_Edge> &sides) {
            TopoDS_Wire w;
            b.MakeWire(w);
            for (const TopoDS_Edge &e : sides) b.Add(w, e);
            w.Closed(true);
            wires.push_back(w);
        };
        for (const auto &loop : loopsOf(r)) {
            const bool lower = c.low != UINT32_MAX && std::find(loop.begin(), loop.end(), c.low) != loop.end();
            const bool upper = c.high != UINT32_MAX && std::find(loop.begin(), loop.end(), c.high) != loop.end();
            if (lower) low = sidesOf(loop, c.low, c.inward, r);
            else if (upper) high = sidesOf(loop, c.high, c.inward, r);
            else wire(sidesOf(loop, UINT32_MAX, c.inward, r));
        }
        if (c.high != UINT32_MAX) {
            const bool tip = c.apex != UINT32_MAX;
            const uint32_t bottom = tip ? c.apex : c.low;
            const double from = tip ? -c.r / c.k : c.height(s.points[bottom]), to = c.height(s.points[c.high]);
            const gp_XYZ p = c.at(0, from), q = c.at(0, to);
            const double size = (q - p).Modulus();
            if (size < flat || to < from) throw Unfit{r};
            TopoDS_Edge seam;
            const Handle(Geom_Line) curve = new Geom_Line(gp_Pnt(p), gp_Dir(q - p));
            b.MakeEdge(seam, curve, 1e-7);
            b.Add(seam, dot(bottom).Oriented(TopAbs_FORWARD));
            b.Add(seam, dot(c.high).Oriented(TopAbs_REVERSED));
            const auto up = [&](double u) { return new Geom2d_Line(gp_Pnt2d(u, from * c.lean()), gp_Dir2d(0, 1)); };
            b.UpdateEdge(seam, up(2 * M_PI), up(0), surfaces[r], TopLoc_Location(), 1e-7);
            b.Continuity(seam, surfaces[r], surfaces[r], TopLoc_Location(), TopLoc_Location(), GeomAbs_CN);
            b.Range(seam, 0, size);
            b.UpdateEdge(seam, std::max(1e-7, c.off * 1.1 + flat / 2));
            b.UpdateVertex(dot(bottom), (s.points[bottom] - p).Modulus() * 1.1);
            b.UpdateVertex(dot(c.high), (s.points[c.high] - q).Modulus() * 1.1);
            if (tip) {
                TopoDS_Edge none;
                b.MakeEdge(none);
                b.UpdateEdge(none, new Geom2d_Line(gp_Pnt2d(0, from * c.lean()), gp_Dir2d(1, 0)), surfaces[r], TopLoc_Location(), 1e-7);
                b.Add(none, dot(bottom).Oriented(TopAbs_FORWARD));
                b.Add(none, dot(bottom).Oriented(TopAbs_REVERSED));
                b.Range(none, 0, 2 * M_PI);
                b.Degenerated(none, true);
                low = {none};
            }
            low.push_back(seam);
            low.insert(low.end(), high.begin(), high.end());
            low.push_back(TopoDS::Edge(seam.Reversed()));
            wire(low);
            std::swap(wires.front(), wires.back());
        }
        for (const TopoDS_Wire &w : wires) b.Add(face, w);
        if (c.inward) face.Reverse();
        return face;
    }
    TopoDS_Face flatFace(int r) {
        const gp_XYZ n = planes[r].Direction().XYZ();
        std::vector<std::pair<double, TopoDS_Wire>> wires;
        for (const auto &loop : loopsOf(r)) {
            double area = 0;
            for (size_t i = 0; i < loop.size(); i++) area += s.points[loop[i]].Crossed(s.points[loop[(i + 1) % loop.size()]]).Dot(n) / 2;
            const auto sides = sidesOf(loop, UINT32_MAX, false, r);
            if (sides.size() < 3 && std::none_of(loop.begin(), loop.end(), [&](uint32_t v) { return std::any_of(out[v].begin(), out[v].end(), [&](const Way &w) { return isRound(int(w.second)); }); })) throw std::runtime_error("a thin face");
            TopoDS_Wire wire;
            b.MakeWire(wire);
            for (const TopoDS_Edge &e : sides) b.Add(wire, e);
            wire.Closed(true);
            wires.push_back({area, wire});
        }
        std::sort(wires.begin(), wires.end(), [](const auto &p, const auto &q) { return p.first > q.first; });
        TopoDS_Face face;
        b.MakeFace(face, new Geom_Plane(planes[r]), 1e-7);
        for (const auto &w : wires) b.Add(face, w.second);
        return face;
    }

    std::vector<char> unfit;
    template <class F> void note(F f) {
        try {
            f();
        } catch (const Unfit &u) {
            unfit[u.round] = 1;
        }
    }
    void told() const {
        for (size_t i = 0; i < unfit.size(); i++)
            if (unfit[i]) throw Unfit{int(i)};
    }

    TopoDS_Shape build() {
        for (;;) {
            const size_t count = s.points.size();
            try {
                TopoDS_Shape made = attempt();
                if (rounds.empty() || likely(made)) return made;
                rounds.clear();
            } catch (const Unfit &) {
                drop(unfit);
            } catch (const Stopped &) {
                throw;
            } catch (...) {
                if (rounds.empty()) throw;
                rounds.clear();
            }
            s.points.resize(count);
            check();
        }
    }
    bool likely(const TopoDS_Shape &made) const {
        double was = 0, may = 0;
        for (size_t i = 0; i < s.volume.size(); i++) was += s.volume[i];
        double area = 0;
        for (size_t t = 0; t < s.tris.size(); t++) {
            const double one = s.facing(t).Modulus() / 2;
            area += one;
            if (isRound(region[t])) {
                const Turned &c = rounds[region[t]];
                may += one * (c.r + c.k * std::abs(c.height(s.points[s.tris[t][0]]))) * (1 - std::cos(std::min(widest(), c.step * 2.2) / 2));
            }
        }
        GProp_GProps g;
        BRepGProp::VolumeProperties(made, g);
        return std::abs(std::abs(g.Mass()) - std::abs(was)) < may * 1.2 + area * flat * 4;
    }
    static double widest() { return Finder::widest; }

    TopoDS_Shape attempt() {
        planes.clear(), off.clear(), faces.clear(), lines.clear(), surfaces.clear();
        unfit.assign(rounds.size(), 0);
        regions();
        if (planes.size() > 60000) throw std::length_error("faces");
        corners();
        for (const Turned &c : rounds) surfaces.push_back(c.surface());
        loose.assign(s.points.size(), 0);
        for (uint32_t v = 0; v < out.size(); v++)
            for (const Way &w : out[v]) loose[v] = std::max(loose[v], off[w.second]);
        dots.assign(s.points.size(), {});
        std::vector<int> bodyOf(planes.size());
        std::vector<uint32_t> sample(planes.size());
        for (size_t t = 0; t < s.tris.size(); t++) bodyOf[region[t]] = s.body[t], sample[region[t]] = uint32_t(t);

        std::vector<TopoDS_Shell> shells(s.volume.size());
        for (auto &h : shells) b.MakeShell(h);
        for (size_t r = 0; r < planes.size(); r++) {
            if ((r & 255) == 0) check();
            TopoDS_Face face;
            note([&] { face = isRound(int(r)) ? roundFace(int(r)) : flatFace(int(r)); });
            if (face.IsNull()) continue;
            b.Add(shells[bodyOf[r]], face);
            faces.push_back({face, s.colors[sample[r]]});
        }

        told();
        std::vector<int> inside(shells.size(), -1);
        std::vector<uint32_t> some(shells.size());
        for (size_t t = 0; t < s.tris.size(); t++) some[s.body[t]] = s.tris[t][0];
        for (size_t i = 0; i < shells.size(); i++) {
            shells[i].Closed(true);
            if (s.volume[i] >= 0) continue;
            for (size_t j = 0; j < shells.size(); j++)
                if (s.volume[j] > -s.volume[i] && (inside[i] < 0 || s.volume[j] < s.volume[inside[i]]) && s.holds(int(j), s.points[some[i]])) inside[i] = int(j);
        }
        TopoDS_Compound all;
        b.MakeCompound(all);
        for (size_t i = 0; i < shells.size(); i++) {
            if (inside[i] >= 0) continue;
            TopoDS_Solid solid;
            b.MakeSolid(solid);
            b.Add(solid, s.volume[i] < 0 ? shells[i].Reversed() : shells[i]);
            for (size_t j = 0; j < shells.size(); j++)
                if (inside[j] == int(i)) b.Add(solid, shells[j]);
            b.Add(all, solid);
        }
        return all;
    }
    std::vector<std::pair<TopoDS_Face, uint32_t>> faces;
};

static Paint paintFor(uint32_t color) {
    Paint p;
    if (color != CZ_NO_COLOR) p.color = color, p.look = CZ_COLORED;
    return p;
}

static std::shared_ptr<Part> loosePart(const Soup &s, const std::string &why) {
    BRep_Builder b;
    TopoDS_Compound none;
    b.MakeCompound(none);
    auto p = std::make_shared<Part>(none);
    p->loose = why;
    std::map<uint32_t, uint32_t> colors;
    for (const uint32_t c : s.colors)
        if (colors.size() < 256) colors.emplace(c, uint32_t(colors.size()));
    p->names.assign(colors.size(), 0);
    p->paints.resize(colors.size());
    for (const auto &[c, i] : colors) p->paints[i] = paintFor(c);
    p->face_info.resize(colors.size());
    for (cz_face &f : p->face_info) f = {}, f.kind = CZ_OTHER;

    std::vector<std::vector<uint32_t>> around(s.points.size());
    std::vector<gp_XYZ> normal(s.tris.size()), unit(s.tris.size());
    for (uint32_t t = 0; t < s.tris.size(); t++) {
        normal[t] = unit[t] = s.facing(t);
        if (const double n = normal[t].Modulus(); n > 1e-30) unit[t] /= n;
        for (const uint32_t c : s.tris[t]) around[c].push_back(t);
    }
    const auto add = [](std::vector<float> &to, const gp_XYZ &v) { for (int k = 1; k <= 3; k++) to.push_back(float(v.Coord(k))); };
    std::vector<gp_XYZ> middle(colors.size(), gp_XYZ(0, 0, 0));
    for (uint32_t t = 0; t < s.tris.size(); t++) {
        const auto seen = colors.find(s.colors[t]);
        const uint32_t own = seen == colors.end() ? 0 : seen->second;
        for (const uint32_t c : s.tris[t]) {
            gp_XYZ n(0, 0, 0);
            if (around[c].size() < 2000)
                for (const uint32_t o : around[c])
                    if (unit[o].Dot(unit[t]) > 0.77) n += normal[o];
            const double size = n.Modulus();
            p->indices.push_back(uint32_t(p->points.size() / 3));
            add(p->points, s.points[c]);
            add(p->normals, size > 1e-30 ? n / size : unit[t]);
        }
        p->owners.push_back(own);
        const Tri &c = s.tris[t];
        const double area = normal[t].Modulus() / 2;
        p->face_info[own].area += area;
        middle[own] += (s.points[c[0]] + s.points[c[1]] + s.points[c[2]]) * (area / 3);
        p->volume += s.points[c[0]].Dot(s.points[c[1]].Crossed(s.points[c[2]])) / 6;
    }
    for (size_t i = 0; i < middle.size(); i++)
        if (p->face_info[i].area > 0) put(p->face_info[i].center, middle[i] / p->face_info[i].area);
    size_t kept = 0;
    for (uint32_t t = 0; t < s.tris.size() && kept < 40000; t++)
        for (int k = 0; k < 3; k++) {
            const uint32_t o = s.beside[t][k];
            if (o != UINT32_MAX && (o < t || std::abs(unit[o].Dot(unit[t])) > 0.87)) continue;
            cz_edge e{};
            e.kind = -1;
            e.first = int32_t(p->lines.size() / 3);
            e.count = 2;
            e.faces[0] = int32_t(p->owners[t]), e.faces[1] = -1;
            add(p->lines, s.points[s.tris[t][k]]);
            add(p->lines, s.points[s.tris[t][(k + 1) % 3]]);
            p->edge_info.push_back(e);
            kept++;
        }
    p->ready = true;
    p->dress();
    return p;
}

static std::unique_ptr<cz_shape> shapeOf(const cz_soup &from, double scale, bool round) {
    double most = 0;
    for (size_t i = 0; i < from.count * 3; i++) most = std::max(most, std::abs(double(from.points[i]) * scale));
    auto r = std::make_unique<cz_shape>();
    Soup s;
    double within = 0;
    for (const double fine : {5e-7, 5e-6, 5e-5}) {
        Soup next;
        const double near = std::max(2e-7, most * fine);
        next.weld(from, scale, near);
        next.join();
        const bool shut = next.open + next.crowded == 0;
        if (within == 0 || shut) s = std::move(next), within = near;
        if (shut) break;
        check();
    }
    if (s.tris.empty()) return nullptr;
    std::string why;
    if (!s.open && s.crowded) {
        Soup next = s;
        if (next.unwall()) s = std::move(next);
    }
    if (s.open) why = "it is not closed (" + std::to_string(s.open) + (s.open == 1 ? " open edge)" : " open edges)");
    else if (s.crowded) why = "more than two triangles share an edge";
    if (why.empty()) {
        s.apart();
        s.orient();
        if (s.turned) why = "its surface has no inside";
    }
    if (why.empty()) try {
            Solidifier q(s, std::max(1e-5, within * 3));
            if (round) q.find();
            TopoDS_Shape made = q.build();
            auto seen = std::make_unique<BRepCheck_Analyzer>(made, true, true);
            bool sound = seen->IsValid();
            for (int tries = 0; tries < 12 && !sound && q.loosen(*seen); tries++) {
                if (tries == 8) q.rounds.clear();
                check();
                made = q.build();
                seen = std::make_unique<BRepCheck_Analyzer>(made, true, true);
                sound = seen->IsValid();
            }
            check();
            r.reset(make(made));
            const Index index(r.get());
            for (const auto &[f, color] : q.faces)
                if (const auto at = index.find(f); at.first) at.first->paints[at.second] = paintFor(color);
            for (const auto &p : r->parts) {
                p->sound = sound;
                if (!p->sound) why = "its surface runs into itself";
            }
        } catch (const Stopped &) {
            throw;
        } catch (const std::length_error &) {
            why = "it has more than 60,000 faces";
        } catch (...) {
            why = "its triangles are too thin";
        }
    if (!why.empty()) {
        r = std::make_unique<cz_shape>();
        r->parts.push_back(loosePart(s, why));
    }
    return r;
}

extern "C" cz_tree *cz_mesh_tree(const cz_soup *all, size_t count, double scale, int round) {
    return guard("The mesh", [&]() -> cz_tree * {
        prepare();
        step("Building the shapes", 0.2f);
        auto r = std::make_unique<cz_tree>();
        std::vector<std::unique_ptr<cz_shape>> made(count);
        std::atomic<size_t> ready{0};
        std::vector<std::string> bad(count);
        each(count, [&](size_t i) {
            try {
                made[i] = shapeOf(all[i], scale, round != 0);
            } catch (const Stopped &) {
            }
            done = 0.2f + 0.5f * float(++ready) / float(count);
        });
        for (size_t i = 0; i < count; i++) {
            if (!made[i]) continue;
            r->items.push_back({r->parts.size(), gp_Trsf(), -1});
            r->parts.push_back(std::move(made[i]));
            r->names.push_back(all[i].name ? all[i].name : "");
        }
        if (r->parts.empty()) return fail("There are no triangles in this file");
        return r.release();
    });
}

extern "C" const char *cz_loose(const cz_shape *s) {
    for (const auto &p : s->parts)
        if (!p->loose.empty()) return p->loose.c_str();
    return nullptr;
}

extern "C" cz_shape *cz_refined(const cz_shape *s, double within, double angle) {
    return guard("Making the triangles", [&]() -> cz_shape * {
        prepare();
        step("Making the triangles", 0);
        auto r = std::make_unique<cz_shape>();
        size_t n = 0;
        for (const auto &p : s->parts) {
            check();
            done = 0.8f * float(n++) / float(s->parts.size());
            if (!p->loose.empty()) {
                r->parts.push_back(p);
                continue;
            }
            auto q = std::make_shared<Part>(finely(p->shape, within, angle, nullptr));
            if (q->names.size() != p->names.size()) return fail("This shape can't be turned into triangles");
            q->names = p->names, q->paints = p->paints, q->sound = p->sound;
            r->parts.push_back(q);
        }
        r->fine = true;
        return cz_tessellate(r.get()) ? r.release() : nullptr;
    });
}
