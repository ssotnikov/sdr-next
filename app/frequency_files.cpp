#include "controller.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QSaveFile>

namespace {
constexpr int limit = 1024 * 1024;

QString libraryPath(const QString &settings, const QUrl &url) {
    if (QCoreApplication::arguments().contains("--endurance-dir"))
        return {};
    const auto local = QFileInfo(settings).absoluteDir().filePath("frequency-library.json");
    if (url.isEmpty())
        return local;
    if (!url.isLocalFile() || !url.host().isEmpty())
        return {};
    const auto path = QDir::cleanPath(url.toLocalFile());
    if (!path.endsWith(".json", Qt::CaseInsensitive) || path.startsWith("//") ||
        QFileInfo(path) == QFileInfo(local) || QFileInfo(path) == QFileInfo(settings))
        return {};
    return path;
}
} // namespace

QVariantMap Controller::readFrequencies(const QUrl &url) const {
    const auto path = libraryPath(settings_path_, url);
    const QFileInfo info(path);
    if (path.isEmpty() || info.isSymLink() || info.isJunction())
        return {{"error", "Invalid path"}};
    if (url.isEmpty() && !info.exists())
        return {{"missing", true}};
    QFile file(path);
    if (!info.isFile() || info.size() > limit || !file.open(QIODevice::ReadOnly))
        return {{"error", "Cannot read frequency library (1 MiB)"}};
    const auto bytes = file.read(limit + 1);
    if (bytes.size() > limit || file.error() != QFileDevice::NoError || !bytes.isValidUtf8() ||
        !QJsonDocument::fromJson(bytes).isObject())
        return {{"error", "Invalid UTF-8 JSON"}};
    return {{"json", QString::fromUtf8(bytes)}};
}
QString Controller::writeFrequencies(const QUrl &url, const QString &json) const {
    const auto path = libraryPath(settings_path_, url);
    const QFileInfo info(path);
    if (path.isEmpty() || info.isSymLink() || info.isJunction() ||
        (!url.isEmpty() && info.exists()))
        return "Choose a new local JSON file";
    const auto bytes = json.toUtf8();
    if (bytes.size() > limit || !QJsonDocument::fromJson(bytes).isObject())
        return "Invalid JSON or size above 1 MiB";
    if (url.isEmpty() && !QDir().mkpath(info.absolutePath()))
        return "Cannot create frequency library directory";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        return file.errorString();
    return {};
}
