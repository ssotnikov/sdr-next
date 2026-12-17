#pragma once
#include <QGradient>
#include <QImage>
#include <QQuickItem>
#include <QVariantList>
#include <QVariantMap>
#include <array>
#include <utility>

class SpectrumItem : public QQuickItem {
    Q_OBJECT
    Q_PROPERTY(QVariantMap display READ display WRITE setDisplay NOTIFY viewChanged)
    Q_PROPERTY(double effectiveLow READ effectiveLow NOTIFY noiseChanged)
    Q_PROPERTY(double effectiveHigh READ effectiveHigh NOTIFY noiseChanged)
    Q_PROPERTY(double noiseTop READ noiseTop NOTIFY noiseChanged)
    Q_PROPERTY(bool noiseReady READ noiseReady NOTIFY noiseChanged)
    Q_PROPERTY(double noiseFloor READ noiseFloor NOTIFY noiseChanged)
    Q_PROPERTY(bool paused READ paused WRITE setPaused NOTIFY viewChanged)
    Q_PROPERTY(double span READ span WRITE setSpan NOTIFY viewChanged)
    Q_PROPERTY(double position READ position WRITE setPosition NOTIFY viewChanged)
    Q_PROPERTY(int colorMap READ colorMap WRITE setColorMap NOTIFY viewChanged)
    Q_PROPERTY(QColor traceColor READ traceColor WRITE setTraceColor NOTIFY viewChanged)
    Q_PROPERTY(
        QVariantList waterfallStops READ waterfallStops WRITE setWaterfallStops NOTIFY viewChanged)
  public:
    explicit SpectrumItem(QQuickItem *parent = nullptr);
    QVariantMap display() const { return display_; }
    void setDisplay(const QVariantMap &);
    bool noiseReady() const { return learned_; }
    double effectiveLow() const { return limits(noise_, upper_).first; }
    double effectiveHigh() const { return limits(noise_, upper_).second; }
    double noiseTop() const { return upper_; }
    double noiseFloor() const { return noise_; }
    Q_INVOKABLE void relearn();
    bool paused() const { return paused_; }
    void setPaused(bool);
    Q_INVOKABLE void present(const QList<float> &frame, qint64 readyUs, double centerHz,
                             double rate);
    Q_INVOKABLE void clearHistory();
    quint64 receivedFrames() const { return received_frames_; }
    double span() const { return span_; }
    void setSpan(double);
    double position() const { return position_; }
    void setPosition(double);
    int colorMap() const { return color_map_; }
    void setColorMap(int);
    QColor traceColor() const { return trace_color_; }
    void setTraceColor(const QColor &);
    QVariantList waterfallStops() const { return waterfall_stops_; }
    void setWaterfallStops(const QVariantList &);
    Q_INVOKABLE QColor waterfallColor(double level) const;
    Q_INVOKABLE void setFrame(const QList<float> &);
  signals:
    void viewChanged();
    void noiseChanged();

  protected:
    QSGNode *updatePaintNode(QSGNode *, UpdatePaintNodeData *) override;

  private:
    class Scene;
    static constexpr int bins = 2048, rows_per_tile = 32, tile_count = 8;
    static constexpr int history_rows = rows_per_tile * tile_count;
    double span_ = 1, position_ = 0.5;
    int color_map_ = 0;
    QRgb empty_ = qRgb(10, 13, 16), missing_ = empty_;
    QColor trace_color_{"#8fd8ff"};
    QVariantList waterfall_stops_;
    QList<QRgb> waterfall_lut_;
    quint64 received_frames_ = 0;
    QList<float> frame_;
    std::array<QImage, tile_count> history_;
    struct Row {
        QList<float> power;
        double floor = -110, center = 0, rate = 0;
        qint64 ready_us = 0;
        double upper = -66;
        bool gap = false;
    };
    std::array<Row, history_rows> levels_;
    int newest_row_ = 0;
    QVariantMap display_;
    bool enhanced_ = false, paused_ = false, reverse_ = false, fill_ = true, automatic_ = true;
    double split_ = 0.36, low_ = -116, high_ = -66, gamma_ = 0.8;
    double attack_ = 30, release_ = 140, stroke_ = 1.5, speed_ = 25;
    double center_ = 0, rate_ = 0, noise_ = -110;
    qint64 previous_us_ = 0, due_us_ = 0;
    bool learned_ = false, locked_ = false;
    double locked_floor_ = -110, upper_ = -66, locked_top_ = -66;
    bool auto_both_ = false, separate_ = false;
    double shift_ = 0, water_span_ = 1, water_position_ = .5;
    double opacity_ = 1, glow_ = 0;
    int smoothing_ = 0, fill_mode_ = 0;
    std::pair<double, double> limits(double floor, double upper) const;
    QGradientStops gradient_;
    std::array<QRgb, 256> intensity_{};
    void accept(const QList<float> &, qint64);
    void colorRow(int);
    void recolor();
    void estimateNoise(const QList<float> &, double);
};
