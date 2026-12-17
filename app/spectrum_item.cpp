#include "spectrum_item.hpp"
#include <QPainter>
#include <QPainterPath>
#include <QQuickWindow>
#include <QSGFlatColorMaterial>
#include <QSGGeometryNode>
#include <QSGSimpleTextureNode>
#include <QSGVertexColorMaterial>
#include <algorithm>
#include <cmath>
#include <memory>

class SpectrumItem::Scene : public QSGNode {
  public:
    struct Tile {
        std::unique_ptr<QSGTexture> texture;
        qint64 image_key = 0;
    };
    std::array<Tile, tile_count> tiles;
    std::array<QSGSimpleTextureNode *, tile_count + 1> strips{};
    QSGGeometryNode *area = nullptr;
    QSGGeometryNode *halo = nullptr;
    QSGGeometryNode *line = nullptr;
    QSGSimpleTextureNode *raster = nullptr;
    std::unique_ptr<QSGTexture> raster_texture;

    ~Scene() override {
        while (auto *node = firstChild()) {
            removeChildNode(node);
            delete node;
        }
    }
};

SpectrumItem::SpectrumItem(QQuickItem *parent) : QQuickItem(parent) {
    setFlag(ItemHasContents, true);
    for (auto &tile : history_) {
        tile = QImage(bins, rows_per_tile, QImage::Format_RGB32);
        tile.fill(empty_);
    }
}
void SpectrumItem::setSpan(double v) {
    if (!std::isfinite(v))
        return;
    v = std::clamp(v, 0.0005, 1.0);
    if (span_ == v)
        return;
    span_ = v;
    position_ = std::clamp(position_, span_ / 2, 1 - span_ / 2);
    emit viewChanged();
    update();
}
void SpectrumItem::setPosition(double v) {
    if (!std::isfinite(v))
        return;
    v = std::clamp(v, span_ / 2, 1 - span_ / 2);
    if (position_ == v)
        return;
    position_ = v;
    emit viewChanged();
    update();
}
void SpectrumItem::setColorMap(int v) {
    v = std::clamp(v, 0, 2);
    if (color_map_ == v)
        return;
    color_map_ = v;
    if (!enhanced_)
        recolor();
    emit viewChanged();
    update();
}
void SpectrumItem::setTraceColor(const QColor &color) {
    if (!color.isValid() || trace_color_ == color)
        return;
    trace_color_ = color;
    emit viewChanged();
    update();
}
void SpectrumItem::setWaterfallStops(const QVariantList &stops) {
    if (stops == waterfall_stops_ || stops.size() < 2 || stops.size() > 4096)
        return;
    QList<std::pair<double, QColor>> parsed;
    for (const auto &stop : stops) {
        const auto map = stop.toMap();
        bool ok = false;
        const double pos = map.value("pos").toDouble(&ok);
        const QColor color(map.value("color").toString());
        if (!ok || !std::isfinite(pos) || pos < 0 || pos > 1 || !color.isValid() ||
            (!parsed.isEmpty() && pos <= parsed.back().first))
            return;
        parsed.append({pos, color});
    }
    if (parsed.front().first != 0 || parsed.back().first != 1)
        return;
    waterfall_stops_ = stops;
    waterfall_lut_.resize(256);
    int segment = 1;
    for (int i = 0; i < 256; ++i) {
        const double level = i / 255.0;
        while (segment < parsed.size() - 1 && level > parsed[segment].first)
            ++segment;
        const auto &[lo, a] = parsed[segment - 1];
        const auto &[hi, b] = parsed[segment];
        const double f = (level - lo) / (hi - lo);
        const auto channel = [f](int x, int y) { return qRound(x + (y - x) * f); };
        waterfall_lut_[i] = qRgb(channel(a.red(), b.red()), channel(a.green(), b.green()),
                                 channel(a.blue(), b.blue()));
    }
    if ((!enhanced_ || display_.value("customMap").toBool()) && color_map_ == 2)
        recolor();
    emit viewChanged();
    update();
}
QColor SpectrumItem::waterfallColor(double level) const {
    level = std::isfinite(level) ? std::clamp(level, 0.0, 1.0) : 0.0;
    if (color_map_ == 2 && !waterfall_lut_.isEmpty())
        return QColor::fromRgb(waterfall_lut_[qRound(level * 255)]);
    if (color_map_ == 1)
        return QColor::fromRgbF(level, level * 0.75, level * 0.25);
    return QColor::fromHsvF(0.68 - 0.55 * level, 0.8, 0.08 + 0.92 * level);
}
namespace {
const QGradientStops &spectrumPalette(int index) {
    static const std::array<QGradientStops, 6> choices{
        {{{0, QColor("#168e32")},
          {.15, QColor("#53e635")},
          {.30, QColor("#83fa55")},
          {.45, QColor("#74f998")},
          {.60, QColor("#70fbd6")},
          {.75, QColor("#b8faf5")},
          {.90, QColor("#e9ffff")},
          {1, QColor("#ffffff")}},
         {{0, QColor("#030619")},
          {.08, QColor("#0b1559")},
          {.18, QColor("#1828c7")},
          {.30, QColor("#365eff")},
          {.42, QColor("#81bdff")},
          {.53, QColor("#bb99f7")},
          {.62, QColor("#f049d8")},
          {.72, QColor("#ff3447")},
          {.82, QColor("#ff9d15")},
          {.91, QColor("#fff323")},
          {1, QColor("#ffffff")}},
         {{0, QColor("#09070a")},
          {.28, QColor("#682011")},
          {.55, QColor("#db5317")},
          {.8, QColor("#ffbb42")},
          {1, QColor("#fffad7")}},
         {{0, QColor("#07102e")},
          {.33, QColor("#1746b6")},
          {.68, QColor("#17c3ea")},
          {1, QColor("#e4ffff")}},
         {{0, QColor("#440154")},
          {.25, QColor("#3b528b")},
          {.5, QColor("#21918c")},
          {.75, QColor("#5ec962")},
          {1, QColor("#fde725")}},
         {{0, QColor("#02060d")}, {1, QColor("#ffffff")}}}};
    return choices[std::clamp(index, 0, 5)];
}

QRgb interpolate(const QGradientStops &stops, double t) {
    for (qsizetype i = 1; i < stops.size(); ++i) {
        const auto &[hi, b] = stops[i];
        if (t > hi)
            continue;
        const auto &[lo, a] = stops[i - 1];
        const double f = std::clamp((t - lo) / (hi - lo), 0., 1.);
        const auto blend = [f](int x, int y) { return qRound(x + (y - x) * f); };
        return qRgb(blend(a.red(), b.red()), blend(a.green(), b.green()),
                    blend(a.blue(), b.blue()));
    }
    return stops.last().second.rgb();
}
} // namespace

void SpectrumItem::setDisplay(const QVariantMap &v) {
    if (display_ == v)
        return;
    auto read = [&v](const char *key, double fallback, double min, double max) {
        bool ok = false;
        const double n = v.value(key).toDouble(&ok);
        return ok && std::isfinite(n) ? std::clamp(n, min, max) : fallback;
    };
    const bool next = v.value("active").toBool();
    const bool remap =
        v.value("autoBoth") != display_.value("autoBoth") ||
        v.value("lockedTop") != display_.value("lockedTop") ||
        v.value("lockedFloor") != display_.value("lockedFloor") ||
        v.value("noData") != display_.value("noData") ||
        v.value("emptyColor") != display_.value("emptyColor") ||
        v.value("customMap") != display_.value("customMap") || next != enhanced_ ||
        v.value("water") != display_.value("water") || v.value("low") != display_.value("low") ||
        v.value("high") != display_.value("high") || v.value("gamma") != display_.value("gamma") ||
        v.value("automatic") != display_.value("automatic");
    if (next != enhanced_ || v.value("speed") != display_.value("speed"))
        due_us_ = 0;
    display_ = v;
    enhanced_ = next;
    reverse_ = next && v.value("reverse").toBool();
    fill_ = next && v.value("fill", true).toBool();
    automatic_ = v.value("automatic", true).toBool();
    locked_ = v.contains("lockedFloor") && !v.value("lockedFloor").isNull();
    auto_both_ = v.value("autoBoth").toBool();
    locked_top_ = read("lockedTop", -66, -250, 50);
    shift_ = next ? read("shift", 0, -36, 36) : 0;
    smoothing_ = static_cast<int>(read("smoothing", 0, 0, 3));
    separate_ = next && v.value("independent").toBool();
    water_span_ = read("waterSpan", 1, .0005, 1);
    water_position_ = read("waterPosition", .5, water_span_ / 2, 1 - water_span_ / 2);
    opacity_ = next ? 1 - read("transparency", 0, 0, 100) / 100 : 1;
    glow_ = next ? read("glow", 0, 0, 10) : 0;
    fill_mode_ = next ? static_cast<int>(read("fillMode", 0, 0, 2)) : 0;
    locked_floor_ = read("lockedFloor", -110, -250, 50);
    split_ = next ? read("split", 70, 25, 80) / 100 : .36;
    low_ = read("low", -116, -135, -65);
    high_ = std::max(low_ + 1, read("high", -66, -100, -25));
    gamma_ = read("gamma", .8, .3, 2);
    attack_ = read("attack", 30, 0, 200);
    release_ = read("release", 140, 0, 500);
    speed_ = read("speed", 25, 2, 30);
    stroke_ = next ? read("stroke", 1.5, .5, 3) : 1;
    gradient_ = spectrumPalette(static_cast<int>(read("trace", 0, 0, 5)));
    if (v.value("customTrace").toBool()) {
        const QColor area(v.value("area").toString());
        if (area.isValid())
            gradient_ = {{0, area}, {1, area}};
    }
    empty_ = QColor(v.value("emptyColor", "#0a0d10").toString()).rgb();
    missing_ = QColor(v.value("noData", "#0a0d10").toString()).rgb();
    if (remap) {
        const auto &map = spectrumPalette(static_cast<int>(read("water", 1, 0, 5)));
        for (int i = 0; i < 256; ++i)
            intensity_[i] = interpolate(map, std::pow(i / 255., gamma_));
        recolor();
    }
    emit noiseChanged();
    emit viewChanged();
    update();
}

std::pair<double, double> SpectrumItem::limits(double floor, double upper) const {
    if (!automatic_)
        return {low_, high_};
    const double base = locked_ ? locked_floor_ : floor;
    const double minLevel = base + low_ + 110;
    if (!auto_both_)
        return {minLevel, base + high_ + 110};
    const double peak = locked_ ? locked_top_ : upper;
    return {minLevel, std::max(minLevel + 1, std::max(base + 12, peak) + high_ + 66)};
}

void SpectrumItem::setPaused(bool value) {
    if (paused_ == value)
        return;
    paused_ = value;
    previous_us_ = due_us_ = 0;
    emit viewChanged();
}

void SpectrumItem::clearHistory() {
    for (auto &r : levels_)
        r = {};
    for (auto &tile : history_)
        tile.fill(empty_);
    frame_.clear();
    relearn();
    newest_row_ = 0;
    previous_us_ = due_us_ = 0;
    update();
}

void SpectrumItem::colorRow(int index) {
    const auto &saved = levels_[index];
    auto &tile = history_[index / rows_per_tile];
    auto *row = reinterpret_cast<QRgb *>(tile.scanLine(index % rows_per_tile));
    if (saved.power.isEmpty()) {
        std::fill_n(row, bins, saved.gap ? missing_ : empty_);
        return;
    }
    const bool customMap = display_.value("customMap").toBool();
    const auto [lower, upper] = limits(saved.floor, saved.upper);
    // Keep source bins intact. Repeated retunes and recoloring always sample the
    // original frequency grid instead of resampling an already shifted image.
    const bool remap = saved.rate > 0 && (saved.rate != rate_ || saved.center != center_);
    const double first =
        remap ? ((center_ - saved.center) + (saved.rate - rate_) * .5) * bins / saved.rate : 0.;
    const double stride = remap ? rate_ / saved.rate : 1.;
    for (int i = 0; i < bins; ++i) {
        const double source = first + stride * i;
        if (!(source >= 0 && source < bins)) {
            row[i] = missing_;
            continue;
        }
        const double value = saved.power[std::min(bins - 1, qRound(source))];
        if (!std::isfinite(value))
            row[i] = missing_;
        else if (enhanced_) {
            const double level = std::clamp((value - lower) / (upper - lower), 0., 1.);
            row[i] = customMap ? waterfallColor(std::pow(level, gamma_)).rgb()
                               : intensity_[qRound(level * 255)];
        } else
            row[i] = waterfallColor((value + 110) / 95.).rgb();
    }
}
void SpectrumItem::recolor() {
    for (int i = 0; i < history_rows; ++i)
        colorRow(i);
    update();
}

void SpectrumItem::relearn() {
    learned_ = false;
    noise_ = -110;
    upper_ = -66;
    emit noiseChanged();
}

void SpectrumItem::estimateNoise(const QList<float> &frame, double seconds) {
    std::array<float, bins> samples;
    auto end = samples.begin();
    for (int i = 0; i < bins; ++i)
        if (std::isfinite(frame[i]))
            *end++ = frame[i];
    if (end == samples.begin())
        return;
    auto p = samples.begin() + (end - samples.begin()) / 5;
    std::nth_element(samples.begin(), p, end);
    const double alpha = learned_ ? -std::expm1(-seconds / 2) : 1.;
    noise_ += (*p - noise_) * alpha;
    const auto high = samples.begin() + (end - samples.begin()) * 98 / 100;
    std::nth_element(samples.begin(), high, end);
    upper_ += (*high - upper_) * alpha;
    learned_ = true;
    emit noiseChanged();
}

void SpectrumItem::present(const QList<float> &frame, qint64 readyUs, double centerHz,
                           double rate) {
    if (frame.size() != bins || rate <= 0 || !std::isfinite(rate) || !std::isfinite(centerHz))
        return;
    if (paused_) {
        ++received_frames_;
        return;
    }
    if (centerHz != center_ || rate != rate_) {
        if (!enhanced_ || rate_ <= 0)
            clearHistory();
        frame_.clear();
        relearn();
        previous_us_ = due_us_ = 0;
        center_ = centerHz;
        rate_ = rate;
        if (enhanced_)
            recolor();
    }
    accept(frame, readyUs);
}
void SpectrumItem::setFrame(const QList<float> &frame) {
    accept(frame, 0);
}
void SpectrumItem::accept(const QList<float> &frame, qint64 now) {
    if (frame.size() != bins)
        return;
    ++received_frames_;
    if (paused_)
        return;
    const bool continuous = previous_us_ > 0 && now > previous_us_;
    const double seconds = continuous ? (now - previous_us_) * 1e-6 : 0.;
    previous_us_ = now;
    if (!enhanced_ || !continuous || frame_.isEmpty() || smoothing_ == 1)
        frame_ = frame;
    else {
        const auto factor = [seconds](double ms) {
            return ms > 0 ? -std::expm1(-seconds * 1000 / ms) : 1.;
        };
        const double up = factor(attack_), down = factor(release_);
        const double exponential = factor(release_);
        auto *dst = frame_.data();
        for (int i = 0; i < bins; ++i) {
            const double x = frame[i], old = dst[i];
            double weight = x > old ? up : down;
            if (smoothing_ == 2)
                weight = exponential;
            if (smoothing_ == 3)
                weight = std::lerp(exponential, up, std::clamp(std::abs(x - old) / 18., 0., 1.));
            dst[i] = std::isfinite(old) && std::isfinite(x)
                         ? static_cast<float>(std::lerp(old, x, weight))
                         : frame[i];
        }
    }
    if (enhanced_)
        estimateNoise(frame, seconds);
    if (!enhanced_ || !continuous || now >= due_us_) {
        const qint64 period = qRound64(1000000. / speed_);
        if (enhanced_ && continuous && due_us_ > 0 && now - due_us_ >= period) {
            const int gaps =
                static_cast<int>(std::min<qint64>(history_rows - 1, (now - due_us_) / period));
            for (int i = gaps; i > 0; --i) {
                newest_row_ = (newest_row_ + history_rows - 1) % history_rows;
                auto &gap = levels_[newest_row_];
                gap = {};
                gap.gap = true;
                gap.ready_us = now - i * period;
                colorRow(newest_row_);
            }
        }
        due_us_ =
            !continuous || !due_us_ || now - due_us_ >= period ? now + period : due_us_ + period;
        newest_row_ = (newest_row_ + history_rows - 1) % history_rows;
        levels_[newest_row_] = {frame, noise_, center_, rate_, now, upper_};
        colorRow(newest_row_);
    }
    update();
}
QSGNode *SpectrumItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *) {
    auto *root = static_cast<Scene *>(old);
    if (width() <= 0 || height() <= 0) {
        delete root;
        return nullptr;
    }
    const qreal gap = enhanced_ ? std::min(24., height() * .2) : 0;
    const qreal spectrumHeight = (height() - gap) * split_;
    const qreal waterfallHeight = height() - gap - spectrumHeight;
    const qreal top = reverse_ ? waterfallHeight + gap : 0;
    const qreal bottom = top + spectrumHeight;
    const qreal waterTop = reverse_ ? 0 : spectrumHeight + gap;
    const double waterSpan = separate_ ? water_span_ : span_;
    const double waterLeft = (separate_ ? water_position_ : position_) - waterSpan / 2;
    const qreal row_height = waterfallHeight / history_rows;
    const bool styled = display_.value("customTrace").toBool();
    const auto traceColor = enhanced_ && !styled ? QColor("#dcffff") : trace_color_;
    const auto fillColor = [&](double y) {
        const double t = std::clamp((bottom - y) / (.8 * spectrumHeight), 0., 1.);
        QColor c = styled ? gradient_.first().second : QColor::fromRgb(interpolate(gradient_, t));
        c.setAlphaF(c.alphaF() * opacity_);
        return c;
    };
    const auto point = [&](int i) {
        const auto bin =
            std::clamp(static_cast<int>((position_ - span_ / 2 + span_ * (i + .5) / bins) * bins),
                       0, bins - 1);
        const double value = frame_.isEmpty() ? -120 : frame_[bin];
        return QPointF(
            width() * i / (bins - 1),
            top + spectrumHeight *
                      std::clamp(std::isfinite(value) ? -(value + shift_) / 120 : 1., 0.0, 1.0));
    };
    if (!root)
        root = new Scene;
    if (window()->rendererInterface()->graphicsApi() == QSGRendererInterface::Software) {
        const auto dpr = window()->effectiveDevicePixelRatio();
        QImage image(qCeil(width() * dpr), qCeil(height() * dpr),
                     QImage::Format_ARGB32_Premultiplied);
        if (image.isNull())
            return root;
        image.fill(Qt::transparent);
        QPainter painter(&image);
        painter.scale(image.width() / width(), image.height() / height());
        for (int drawn = 0; drawn < history_rows;) {
            const int row = (newest_row_ + drawn) % history_rows;
            const int offset = row % rows_per_tile;
            const int count = std::min(rows_per_tile - offset, history_rows - drawn);
            painter.drawImage(QRectF(0, waterTop + drawn * row_height, width(), count * row_height),
                              history_[row / rows_per_tile],
                              QRectF(waterLeft * bins, offset, waterSpan * bins, count));
            drawn += count;
        }
        QPolygonF trace;
        trace.reserve(bins);
        for (int i = 0; i < bins; ++i)
            trace.append(point(i));
        painter.setClipRect(QRectF(0, top, width(), spectrumHeight));
        if ((enhanced_ ? fill_ : styled) && !frame_.isEmpty()) {
            QLinearGradient g(0, bottom, 0, top + spectrumHeight * .2);
            g.setStops(gradient_);
            auto area = trace;
            area << QPointF(width(), bottom) << QPointF(0, bottom);
            painter.save();
            if (fill_mode_ == 1) {
                painter.setClipPath(
                    [&] {
                        QPainterPath path;
                        path.addPolygon(area);
                        return path;
                    }(),
                    Qt::IntersectClip);
                for (int i = 0; i < bins - 1; ++i) {
                    const auto &p = trace[i];
                    painter.fillRect(QRectF(p.x(), top, trace[i + 1].x() - p.x(), spectrumHeight),
                                     fillColor(p.y()));
                }
            } else {
                if (fill_mode_ == 2)
                    painter.setBrush(fillColor(top));
                else {
                    painter.setOpacity(opacity_);
                    painter.setBrush(g);
                }
                painter.setPen(Qt::NoPen);
                painter.drawPolygon(area);
            }
            painter.restore();
        }
        painter.setRenderHint(QPainter::Antialiasing, enhanced_);
        if (glow_ > 0) {
            QColor halo = traceColor;
            halo.setAlphaF(.18);
            painter.setPen(QPen(halo, stroke_ + glow_));
            painter.drawPolyline(trace);
        }
        painter.setPen(QPen(traceColor, stroke_));
        painter.drawPolyline(trace);
        painter.end();
        if (auto *texture = window()->createTextureFromImage(image)) {
            if (!root->raster) {
                root->raster = new QSGSimpleTextureNode;
                root->appendChildNode(root->raster);
            }
            root->raster->setTexture(texture);
            root->raster_texture.reset(texture);
            root->raster->setRect(boundingRect());
        }
        return root;
    }
    if (!root->line) {
        auto *line = new QSGGeometryNode;
        auto *geometry = new QSGGeometry(QSGGeometry::defaultAttributes_Point2D(), bins);
        geometry->setDrawingMode(QSGGeometry::DrawLineStrip);
        line->setGeometry(geometry);
        line->setFlag(QSGNode::OwnsGeometry);
        auto *material = new QSGFlatColorMaterial;
        material->setColor(traceColor);
        line->setMaterial(material);
        line->setFlag(QSGNode::OwnsMaterial);
        root->line = line;
        root->appendChildNode(line);
    }
    // Keep the old textures alive until every strip has moved to its new texture.
    std::array<std::unique_ptr<QSGTexture>, tile_count> previous;
    for (int i = 0; i < tile_count; ++i) {
        auto &tile = root->tiles[i];
        const auto key = history_[i].cacheKey();
        if (tile.image_key != key) {
            if (auto *next = window()->createTextureFromImage(history_[i])) {
                previous[i] = std::move(tile.texture);
                tile.texture.reset(next);
                tile.image_key = key;
            }
        }
    }
    int drawn = 0;
    int row = newest_row_;
    for (auto *&strip : root->strips) {
        if (drawn == history_rows) {
            if (strip) {
                root->removeChildNode(strip);
                delete strip;
                strip = nullptr;
            }
            continue;
        }
        const int offset = row % rows_per_tile;
        const int count = std::min(rows_per_tile - offset, history_rows - drawn);
        auto *texture = root->tiles[row / rows_per_tile].texture.get();
        if (texture) {
            if (!strip) {
                strip = new QSGSimpleTextureNode;
                strip->setTexture(texture);
                root->insertChildNodeBefore(strip, root->line);
            } else if (strip->texture() != texture) {
                strip->setTexture(texture);
            }
            strip->setRect(0, waterTop + drawn * row_height, width(), count * row_height);
            strip->setSourceRect(waterLeft * bins, offset, waterSpan * bins, count);
        } else if (strip) {
            root->removeChildNode(strip);
            delete strip;
            strip = nullptr;
        }
        drawn += count;
        row = (row + count) % history_rows;
    }
    auto *line = root->line;
    // Clip each gradient band at the trace. Duplicate boundary vertices join strips
    // without drawing diagonals when returning to the first bin.
    if ((enhanced_ ? fill_ : styled) && !frame_.isEmpty()) {
        if (!root->area) {
            root->area = new QSGGeometryNode;
            auto *mesh = new QSGGeometry(QSGGeometry::defaultAttributes_ColoredPoint2D(), 0);
            mesh->setDrawingMode(QSGGeometry::DrawTriangleStrip);
            root->area->setGeometry(mesh);
            root->area->setFlag(QSGNode::OwnsGeometry);
            root->area->setMaterial(new QSGVertexColorMaterial);
            root->area->setFlag(QSGNode::OwnsMaterial);
            root->insertChildNodeBefore(root->area, line);
        }
        auto *mesh = root->area->geometry();
        const int bands = fill_mode_ ? 1 : static_cast<int>(gradient_.size());
        const int count = bands * (2 * bins + 2);
        if (mesh->vertexCount() != count)
            mesh->allocate(count);
        auto *v = mesh->vertexDataAsColoredPoint2D();
        std::array<QPointF, bins> outline;
        for (int i = 0; i < bins; ++i)
            outline[i] = point(i);
        for (int j = 0; j < bands; ++j) {
            const auto &lo = gradient_[j];
            const auto &hi = gradient_[std::min(j + 1, bands - 1)];
            const double lower = bottom - lo.first * spectrumHeight * .8;
            const double upper = j + 1 == bands ? top : bottom - hi.first * spectrumHeight * .8;
            const auto bandColor = qPremultiply(fillColor(fill_mode_ == 2 ? top : lower).rgba());
            auto *connector = v++;
            for (const auto &p : outline) {
                const double y = std::clamp(p.y(), upper, lower);
                const QRgb c = y == upper ? hi.second.rgb()
                               : y == lower
                                   ? lo.second.rgb()
                                   : interpolate(gradient_, (bottom - y) / (.8 * spectrumHeight));
                const auto baseColor =
                    fill_mode_ == 1 ? qPremultiply(fillColor(p.y()).rgba()) : bandColor;
                const auto tip =
                    styled || fill_mode_
                        ? baseColor
                        : qPremultiply(qRgba(qRed(c), qGreen(c), qBlue(c), qRound(opacity_ * 255)));
                v++->set(float(p.x()), float(lower), qRed(baseColor), qGreen(baseColor),
                         qBlue(baseColor), qAlpha(baseColor));
                v++->set(float(p.x()), float(y), qRed(tip), qGreen(tip), qBlue(tip), qAlpha(tip));
            }
            *connector = connector[1];
            *v = v[-1];
            ++v;
        }
        root->area->markDirty(QSGNode::DirtyGeometry);
    } else if (root->area) {
        root->removeChildNode(root->area);
        delete root->area;
        root->area = nullptr;
    }
    if (glow_ > 0) {
        if (!root->halo) {
            root->halo = new QSGGeometryNode;
            auto *mesh = new QSGGeometry(QSGGeometry::defaultAttributes_Point2D(), 2 * bins);
            mesh->setDrawingMode(QSGGeometry::DrawTriangleStrip);
            root->halo->setGeometry(mesh);
            root->halo->setFlag(QSGNode::OwnsGeometry);
            root->halo->setMaterial(new QSGFlatColorMaterial);
            root->halo->setFlag(QSGNode::OwnsMaterial);
            root->insertChildNodeBefore(root->halo, line);
        }
        QColor halo = traceColor;
        halo.setAlphaF(.18);
        static_cast<QSGFlatColorMaterial *>(root->halo->material())->setColor(halo);
        auto *v = root->halo->geometry()->vertexDataAsPoint2D();
        const double radius = (stroke_ + glow_) / 2;
        for (int i = 0; i < bins; ++i) {
            const auto p = point(i);
            v[2 * i].set(float(p.x()), float(std::max(top, p.y() - radius)));
            v[2 * i + 1].set(float(p.x()), float(std::min(bottom, p.y() + radius)));
        }
        root->halo->markDirty(QSGNode::DirtyMaterial | QSGNode::DirtyGeometry);
    } else if (root->halo) {
        root->removeChildNode(root->halo);
        delete root->halo;
        root->halo = nullptr;
    }
    static_cast<QSGFlatColorMaterial *>(line->material())->setColor(traceColor);
    line->markDirty(QSGNode::DirtyMaterial);
    auto *geometry = line->geometry();
    const int count = enhanced_ ? 2 * bins : bins;
    if (geometry->vertexCount() != count) {
        geometry->allocate(count);
        geometry->setDrawingMode(enhanced_ ? QSGGeometry::DrawTriangleStrip
                                           : QSGGeometry::DrawLineStrip);
    }
    auto *points = geometry->vertexDataAsPoint2D();
    for (int i = 0; i < bins; ++i) {
        const auto xy = point(i);
        if (enhanced_) {
            points[2 * i].set(float(xy.x()), float(std::max(top, xy.y() - stroke_ / 2)));
            points[2 * i + 1].set(float(xy.x()), float(std::min(bottom, xy.y() + stroke_ / 2)));
        } else
            points[i].set(float(xy.x()), float(xy.y()));
    }
    line->markDirty(QSGNode::DirtyGeometry);
    return root;
}
