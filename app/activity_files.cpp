#include "controller.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QSaveFile>

namespace {
constexpr int limit = 2 * 1024 * 1024;

QString activityPath(const QString &settings, const QUrl &url, bool csv) {
    if (QCoreApplication::arguments().contains("--endurance-dir"))
        return {};
    const auto path = QFileInfo(settings).absoluteDir().filePath("activity-v1.json");
    if (url.isEmpty())
        return csv ? QString{} : path;
    if (!url.isLocalFile() || !url.host().isEmpty())
        return {};
    const auto target = QDir::cleanPath(url.toLocalFile());
    if (target.startsWith("//") || !target.endsWith(csv ? ".csv" : ".json", Qt::CaseInsensitive) ||
        QFileInfo(target) == QFileInfo(path) || QFileInfo(target) == QFileInfo(settings))
        return {};
    return target;
}
} // namespace

QVariantMap Controller::readActivity(const QUrl &url) const {
    const auto path = activityPath(settings_path_, url, false);
    const QFileInfo info(path);
    if (path.isEmpty() || info.isSymLink() || info.isJunction())
        return {{"error", "path"}};
    if (url.isEmpty() && !info.exists())
        return {{"missing", true}};
    QFile file(path);
    if (!info.isFile() || info.size() > limit || !file.open(QIODevice::ReadOnly))
        return {{"error", "read"}};
    const auto bytes = file.read(limit + 1);
    if (bytes.size() > limit || file.error() != QFileDevice::NoError || !bytes.isValidUtf8())
        return {{"error", "read"}};
    return {{"json", QString::fromUtf8(bytes)}};
}

QString Controller::writeActivity(const QUrl &url, const QString &text, bool csv) const {
    const auto path = activityPath(settings_path_, url, csv);
    const QFileInfo info(path);
    if (path.isEmpty() || info.isSymLink() || info.isJunction() || (!url.isEmpty() && info.exists()))
        return "path";
    const auto bytes = text.toUtf8();
    if (bytes.size() > limit || (!csv && !QJsonDocument::fromJson(bytes).isObject()))
        return "size";
    if (url.isEmpty() && !QDir().mkpath(info.absolutePath()))
        return "write";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        return "write";
    return {};
}
