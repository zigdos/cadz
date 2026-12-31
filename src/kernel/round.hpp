#pragma once
#include "inner.hpp"
#include <Geom_ConicalSurface.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <math_Jacobi.hxx>
#include <math_Matrix.hxx>
#include <math_Vector.hxx>

inline double wrapped(double u) { return u - 2 * M_PI * std::floor(u / (2 * M_PI)); }
inline double nearest(double u) { return u - 2 * M_PI * std::round(u / (2 * M_PI)); }

struct Turned {
    gp_XYZ o, a, x, y;
    double r = 0, k = 0, off = 0, step = 0, area = 0;
    bool inward = false, wraps = false;
    uint32_t low = UINT32_MAX, high = UINT32_MAX, apex = UINT32_MAX;
    std::vector<uint32_t> tris;

    void aim(const gp_XYZ &to) {
        const gp_Ax2 q(gp_Pnt(0, 0, 0), gp_Dir(to));
        a = q.Direction().XYZ(), x = q.XDirection().XYZ(), y = q.YDirection().XYZ();
    }
    void turn(double u) {
        x = x * std::cos(u) + y * std::sin(u);
        y = a.Crossed(x);
    }
    double lean() const { return std::sqrt(1 + k * k); }
    double height(const gp_XYZ &p) const { return (p - o).Dot(a); }
    double wide(const gp_XYZ &p) const { return ((p - o) - a * height(p)).Modulus(); }
    double angle(const gp_XYZ &p) const { return wrapped(std::atan2((p - o).Dot(y), (p - o).Dot(x))); }
    double far(const gp_XYZ &p) const { return (wide(p) - r - k * height(p)) / lean(); }
    gp_XYZ out(const gp_XYZ &p) const {
        const gp_XYZ q = (p - o) - a * height(p);
        const double n = q.Modulus();
        return ((n > 1e-12 ? q / n : x) - a * k) / lean();
    }
    gp_XYZ at(double u, double h) const { return o + a * h + (x * std::cos(u) + y * std::sin(u)) * (r + k * h); }
    gp_XY flat(const gp_XYZ &p) const { return gp_XY(angle(p), height(p) * lean()); }
    gp_XYZ lift(const gp_XY &q) const { return at(q.X(), q.Y() / lean()); }
    double worst(const std::vector<gp_XYZ> &all) const {
        double most = 0;
        for (const gp_XYZ &p : all) most = std::max(most, std::abs(far(p)));
        return most;
    }
    Handle(Geom_Surface) surface() const {
        const gp_Ax3 q{gp_Pnt(o), gp_Dir(a), gp_Dir(x)};
        if (k == 0) return new Geom_CylindricalSurface(q, r);
        return new Geom_ConicalSurface(q, std::atan(k), r);
    }

    void center(const std::vector<gp_XYZ> &all) {
        double mid = 0;
        for (const gp_XYZ &p : all) mid += height(p) / double(all.size());
        o += a * mid, r += k * mid;
    }
    bool refine(const std::vector<gp_XYZ> &all, bool cone) {
        const int n = cone ? 6 : 5;
        if (!cone) k = 0;
        for (int pass = 0; pass < 12; pass++) {
            center(all);
            double m[6][7] = {};
            const double size = r;
            const auto add = [&](const std::array<double, 6> &row, double f) {
                for (int i = 0; i < n; i++) {
                    for (int j = 0; j < n; j++) m[i][j] += row[i] * row[j];
                    m[i][6] -= row[i] * f;
                }
            };
            for (const gp_XYZ &p : all) {
                const gp_XYZ d = p - o;
                const double h = d.Dot(a);
                gp_XYZ e = d - a * h;
                const double w = e.Modulus();
                if (w < 1e-3 * r) {
                    add({-1, 0, -h / size, 0, 0, 0}, d.Dot(x));
                    add({0, -1, 0, -h / size, 0, 0}, d.Dot(y));
                    add({0, 0, 0, 0, -1, -h / size}, w - r - k * h);
                    continue;
                }
                e /= w;
                const double ex = e.Dot(x), ey = e.Dot(y), f = w - r - k * h;
                add({-ex, -ey, (-h * ex - k * d.Dot(x)) / size, (-h * ey - k * d.Dot(y)) / size, -1, -h / size}, f);
            }
            double v[6] = {};
            for (int i = 0; i < n; i++) {
                int best = i;
                for (int j = i + 1; j < n; j++)
                    if (std::abs(m[j][i]) > std::abs(m[best][i])) best = j;
                if (std::abs(m[best][i]) < 1e-13 * double(all.size())) return false;
                std::swap(m[i], m[best]);
                for (int j = i + 1; j < n; j++) {
                    const double by = m[j][i] / m[i][i];
                    for (int c = i; c < 7; c++) m[j][c] -= by * m[i][c];
                }
            }
            for (int i = n - 1; i >= 0; i--) {
                v[i] = m[i][6];
                for (int j = i + 1; j < n; j++) v[i] -= m[i][j] * v[j];
                v[i] /= m[i][i];
            }
            o += x * v[0] + y * v[1];
            r += v[4], k += v[5] / size;
            if (!(r > 1e-9) || !(std::abs(k) < 40) || std::abs(v[2]) + std::abs(v[3]) > size) return false;
            aim(a + x * (v[2] / size) + y * (v[3] / size));
            if (std::abs(v[0]) + std::abs(v[1]) + std::abs(v[4]) < 1e-10 * size && std::abs(v[2]) + std::abs(v[3]) < 1e-10 * size) break;
        }
        center(all);
        return r > 1e-9;
    }
    bool begin(const std::vector<gp_XYZ> &normals, const std::vector<gp_XYZ> &first, const std::vector<gp_XYZ> &all, double within) {
        gp_XYZ mean(0, 0, 0);
        for (const gp_XYZ &n : normals) mean += n / double(normals.size());
        math_Matrix m(1, 3, 1, 3, 0.0);
        for (const gp_XYZ &n : normals)
            for (int i = 1; i <= 3; i++)
                for (int j = 1; j <= 3; j++) m(i, j) += (n.Coord(i) - mean.Coord(i)) * (n.Coord(j) - mean.Coord(j));
        math_Jacobi all3(m);
        if (!all3.IsDone()) return false;
        int least = 1;
        for (int i = 2; i <= 3; i++)
            if (all3.Value(i) < all3.Value(least)) least = i;
        math_Vector v(1, 3);
        all3.Vector(least, v);
        aim(gp_XYZ(v(1), v(2), v(3)));
        const double tilt = mean.Dot(a);
        for (const gp_XYZ &n : normals)
            if (std::abs(n.Dot(a) - tilt) > 0.03) return false;
        if (std::abs(tilt) > 0.9995) return false;
        if (std::abs(tilt) < 0.03 && ring(all) && refine(all, false) && worst(all) <= limit(within)) return true;
        if (std::abs(tilt) < 1e-4) return false;
        o = all[0];
        return cone(normals, first, all, tilt) && refine(all, true) && worst(all) <= limit(within) && upright(all);
    }
    double limit(double within) const { return std::max(within * 2, std::min(1e-4 * r, within * 50)); }
    bool upright(const std::vector<gp_XYZ> &all) {
        if (k < 0) k = -k, aim(a * -1.0);
        double least = 0;
        for (const gp_XYZ &p : all) least = std::min(least, height(p));
        return r + k * least > -1e-3 * r;
    }

private:
    bool ring(const std::vector<gp_XYZ> &all) {
        o = all[0];
        double m[3][4] = {};
        for (const gp_XYZ &p : all) {
            const double u = (p - o).Dot(x), v = (p - o).Dot(y), row[3] = {u, v, 1};
            for (int i = 0; i < 3; i++) {
                for (int j = 0; j < 3; j++) m[i][j] += row[i] * row[j];
                m[i][3] += row[i] * (u * u + v * v);
            }
        }
        const gp_Mat q(m[0][0], m[0][1], m[0][2], m[1][0], m[1][1], m[1][2], m[2][0], m[2][1], m[2][2]);
        if (std::abs(q.Determinant()) < 1e-30) return false;
        gp_XYZ s(m[0][3], m[1][3], m[2][3]);
        s.Multiply(q.Inverted());
        o += x * (s.X() / 2) + y * (s.Y() / 2);
        r = std::sqrt(std::max(0.0, s.Z() + (s.X() * s.X() + s.Y() * s.Y()) / 4));
        k = 0;
        return r > 1e-9;
    }
    bool cone(const std::vector<gp_XYZ> &normals, const std::vector<gp_XYZ> &first, const std::vector<gp_XYZ> &all, double tilt) {
        o = all[0];
        const double steep = std::sqrt(1 - tilt * tilt);
        gp_XYZ sum(0, 0, 0);
        gp_Mat m(0, 0, 0, 0, 0, 0, 0, 0, 0);
        for (size_t i = 0; i < normals.size(); i++) {
            const gp_XYZ &n = normals[i];
            for (int p = 1; p <= 3; p++)
                for (int q = 1; q <= 3; q++) m.SetValue(p, q, m.Value(p, q) + n.Coord(p) * n.Coord(q));
            sum += n * n.Dot(first[i] - o);
        }
        if (std::abs(m.Determinant()) < 1e-14) return false;
        sum.Multiply(m.Inverted());
        o += sum;
        double mid = 0;
        for (const gp_XYZ &p : all) mid += height(p) / double(all.size());
        k = std::abs(tilt) / steep * (mid < 0 ? -1 : 1);
        r = 0;
        center(all);
        return r > 1e-9;
    }
};
