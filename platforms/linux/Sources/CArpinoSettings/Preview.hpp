#pragma once
#include "../CArpinoLinux/GridProjection.h"
#include <QImage>
#include <QJsonArray>
#include <QJsonObject>
#include <QPainter>
#include <QVariantAnimation>
#include <QWidget>
#include <cmath>

// Core stores RGBA, while QColor's eight-digit string format is ARGB.
inline QColor fromRGBA(const QString &text) {
    return text.size() == 9 ? QColor("#" + text.right(2) + text.mid(1, 6)) : QColor(text);
}

inline QString toRGBA(const QColor &color) {
    const auto hex = color.name(QColor::HexArgb).toUpper();
    return "#" + hex.mid(3) + (color.alpha() == 255 ? QString() : hex.mid(1, 2));
}

class GridPreview final : public QWidget {
    QJsonObject theme;
    QJsonArray matrix;
    QJsonObject legends;
    QVariantAnimation animation;

public:
    GridPreview() {
        setObjectName("gridPreview");
        setAccessibleName("Grid preview");
        setAccessibleDescription("Four rows of physical grid keys using your draft colours and opacity.");
        setMinimumSize(270, 200);
        setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Expanding);
        animation.setStartValue(0.);
        animation.setEndValue(1.);
        connect(&animation, &QVariantAnimation::valueChanged, this, [this] { update(); });
    }

    void setLegend(const QJsonObject &labels) {
        legends = labels;
        update();
    }

    void refresh(const QJsonObject &compiled, const QJsonArray &keys) {
        animation.stop();
        theme = compiled;
        matrix = keys;
        update();
    }

    void play() {
        int duration = theme["duration"].toInt();
        if (duration <= 0 || !isVisible()) return;
        animation.stop();
        animation.setDuration(duration);
        animation.start();
    }

    void hideEvent(QHideEvent *event) override {
        animation.stop();
        QWidget::hideEvent(event);
    }

    void paintEvent(QPaintEvent *) override {
        QPainter canvas(this);
        canvas.setRenderHint(QPainter::Antialiasing);
        const auto panel = QRectF(rect()).adjusted(2, 2, -2, -2);
        canvas.setPen(Qt::NoPen);
        canvas.setBrush(palette().alternateBase());
        canvas.drawRoundedRect(panel, 10, 10);
        if (theme.isEmpty()) return;
        QImage layer(size() * devicePixelRatioF(), QImage::Format_ARGB32_Premultiplied);
        layer.setDevicePixelRatio(devicePixelRatioF());
        layer.fill(Qt::transparent);
        QPainter painter(&layer);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setPen(Qt::NoPen);
        auto color = [this](const char *field) { return fromRGBA(theme[field].toString()); };
        const double alpha = theme["opacity"].toDouble();
        auto ink = [&](const char *field) {
            auto c = color(field);
            c.setAlphaF(c.alphaF() * alpha);
            return c;
        };
        painter.setBrush(ink("background"));
        painter.drawRoundedRect(panel, 10, 10);
        const auto field = panel.adjusted(9, 9, -9, -9);
        const auto w = field.width() / 4, h = field.height() / 4;
        const ArpinoGridOpening opening{field.x(), field.y(), field.width(), field.height(),
                                         theme["startScale"].toDouble(), 4, 4, animation.duration(),
                                         theme["buckets"].toBool(), {theme["depth"].toDouble(),
                                         theme["perspective"].toDouble(), theme["peakGlowOpacity"].toDouble(),
                                         0, 0, 0}};
        const auto time = animation.currentValue().toDouble();
        const bool running = animation.state() == QAbstractAnimation::Running;
        const bool expand = running && arpino_has_depth(&opening);
        const auto projection = expand ? arpino_projection(&opening, time) : ArpinoProjection{};
        auto drawPath = [&](const ArpinoGridPoint *points, int count, bool closed) {
            QPolygonF path;
            path.reserve(count);
            for (int i = 0; i < count; ++i) path.append({points[i].x, points[i].y});
            if (closed) painter.drawPolygon(path);
            else painter.drawPolyline(path);
        };
        const auto glow = theme["glow"].toArray();
        if (!glow.isEmpty()) {
            // Qt angles run counter-clockwise. The first Core stop is at the top.
            QConicalGradient gradient(panel.center(), 90);
            for (int i = 0; i <= glow.size(); ++i) {
                const auto stop = glow.at((glow.size() - i) % glow.size()).toString();
                gradient.setColorAt(double(i) / glow.size(), fromRGBA(stop));
            }
            painter.save();
            painter.setBrush(Qt::NoBrush);
            painter.setPen(QPen(gradient, 1));
            const auto rest = theme["glowOpacity"].toDouble();
            const auto level = expand ? arpino_bloom(time, opening.expansion.peakGlowOpacity, rest) : rest;
            for (double d = 0.5; d < 8; d += 1) {
                painter.setOpacity(alpha * level * arpino_glow_fade(d / 8));
                const auto edge = panel.adjusted(d, d, -d, -d);
                if (expand) {
                    ArpinoGridPoint border[ARPINO_BORDER_POINTS];
                    arpino_project_border(&projection, border, edge.x(), edge.y(), edge.width(), edge.height(), 10 - d);
                    drawPath(border, ARPINO_BORDER_POINTS, true);
                } else {
                    painter.drawRoundedRect(edge, 10 - d, 10 - d);
                }
            }
            painter.restore();
        }
        auto line = [&](double x, double y, double x2, double y2) {
            if (expand) {
                ArpinoGridPoint path[ARPINO_LINE_STEPS + 1];
                arpino_project_line(&projection, path, x, y, x2, y2);
                drawPath(path, ARPINO_LINE_STEPS + 1, false);
            } else {
                painter.drawLine(QPointF(x, y), QPointF(x2, y2));
            }
        };
        painter.setPen(QPen(ink("line"), 1));
        for (int n = 1; n < 4; ++n) {
            const double x = field.x() + w * n, y = field.y() + h * n;
            line(x, field.top(), x, field.bottom());
            line(field.left(), y, field.right(), y);
        }
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(ink("accent"), theme["width"].toDouble()));
        if (expand) {
            ArpinoGridPoint border[ARPINO_BORDER_POINTS];
            arpino_project_border(&projection, border, field.x(), field.y(), field.width(), field.height(), 6);
            drawPath(border, ARPINO_BORDER_POINTS, true);
        } else {
            painter.drawRoundedRect(field, 6, 6);
        }
        QFont font = painter.font();
        font.setWeight(QFont::DemiBold);
        font.setPixelSize(std::max(1, int(std::min(h * 0.55, theme["fontSize"].toDouble()))));
        const QFontMetricsF metrics(font);
        painter.setRenderHint(QPainter::SmoothPixmapTransform);
        for (int i = 0; i < 16; ++i) {
            const int row = i / 4, col = i % 4;
            const auto cell = QRectF(field.x() + w * col, field.y() + h * row, w, h);
            if (i == 5) {
                painter.setBrush(ink("selection"));
                painter.setPen(QPen(ink("accent"), 2));
                const auto box = cell.adjusted(2, 2, -2, -2);
                if (expand) {
                    ArpinoGridPoint border[ARPINO_BORDER_POINTS];
                    arpino_project_border(&projection, border, box.x(), box.y(), box.width(), box.height(), 4);
                    drawPath(border, ARPINO_BORDER_POINTS, true);
                } else {
                    painter.drawRoundedRect(box, 4, 4);
                }
            }
            const auto key = matrix.at(row).toArray().at(col).toString();
            const auto label = legends.value(key).toString(key == "Semicolon" ? ";" : key);
            const auto box = QRectF(0, 0, std::min(w - 6, std::max(30.0, metrics.horizontalAdvance(label) + 12)),
                                    std::min(h - 4, metrics.height() + 6));
            const auto placed = box.translated(cell.center() - box.center());
            auto drawLabel = [&](QPainter &brush) {
                brush.setFont(font);
                brush.setPen(Qt::NoPen);
                brush.setBrush(ink("labels"));
                brush.drawRoundedRect(placed, 5, 5);
                brush.setPen(ink("foreground"));
                brush.drawText(placed, Qt::AlignCenter, metrics.elidedText(label, Qt::ElideRight, placed.width() - 2));
            };
            if (!expand) {
                drawLabel(painter);
                continue;
            }
            // Match the compositor. Scaling the font itself also changes
            // Qt's cached glyph hinting on the first frame after the effect.
            const QRect tile = placed.toAlignedRect().adjusted(-1, -1, 1, 1);
            QImage image(tile.size() * layer.devicePixelRatio(), layer.format());
            image.setDevicePixelRatio(layer.devicePixelRatio());
            image.fill(Qt::transparent);
            QPainter glyph(&image);
            glyph.setRenderHint(QPainter::Antialiasing);
            glyph.translate(-tile.topLeft());
            drawLabel(glyph);
            glyph.end();
            const auto point = arpino_project(&projection, cell.center().x(), cell.center().y());
            painter.save();
            painter.translate(point.x, point.y);
            painter.scale(point.scale, point.scale);
            painter.drawImage(tile.topLeft() - cell.center(), image);
            painter.restore();
        }
        if (running) {
            ArpinoOpeningMask mask;
            arpino_opening_mask(&mask, &opening, width(), height(), time);
            painter.setRenderHint(QPainter::Antialiasing, false);
            painter.setCompositionMode(QPainter::CompositionMode_DestinationIn);
            for (int i = 0; i < mask.count; ++i) {
                const auto &area = mask.rects[i];
                painter.fillRect(area.x, area.y, area.width, area.height, QColor::fromRgbF(0, 0, 0, area.alpha));
            }
        }
        painter.end();
        canvas.drawImage(0, 0, layer);
    }
};
