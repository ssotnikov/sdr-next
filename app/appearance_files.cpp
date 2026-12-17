#include "controller.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>

namespace {
constexpr int limit = 256 * 1024;
const QStringList kinds{"ui-theme", "spectrum-style", "waterfall-style", "color-map"};
bool blocked() {
    return QCoreApplication::arguments().contains("--endurance-dir");
}
bool link(const QFileInfo &info) {
    return info.isSymLink() || info.isJunction();
}
QString directory(const QString &settings, const QString &kind) {
    auto root = QFileInfo(settings).absolutePath() + "/appearance";
    auto folder = root + "/" + kind + "s";
    if (!kinds.contains(kind) || link(QFileInfo(root)) || link(QFileInfo(folder)))
        return {};
    return folder;
}
bool shallow(const QByteArray &data) {
    int depth = 0;
    bool quoted = false, escape = false;
    for (char c : data) {
        if (escape)
            escape = false;
        else if (quoted && c == '\\')
            escape = true;
        else if (c == '"')
            quoted = !quoted;
        else if (!quoted && (c == '[' || c == '{')) {
            if (++depth > 8)
                return false;
        } else if (!quoted && (c == ']' || c == '}'))
            --depth;
    }
    return true;
}
QVariantMap readFile(const QFileInfo &info) {
    QFile file(info.absoluteFilePath());
    if (!link(info) && info.isFile() && info.size() <= limit && file.open(QIODevice::ReadOnly)) {
        auto bytes = file.read(limit + 1);
        if (bytes.size() <= limit && file.atEnd() && bytes.isValidUtf8() && shallow(bytes) &&
            QJsonDocument::fromJson(bytes).isObject())
            return {{"json", QString::fromUtf8(bytes)}};
    }
    return {{"error", info.fileName() + " (UTF-8 JSON, 256 KiB, depth 8)"}};
}
} // namespace
QVariantMap Controller::readAppearance(const QUrl &url) const {
    if (blocked() || !url.isLocalFile() || !url.host().isEmpty())
        return {{"error", "Local file required"}};
    return readFile(QFileInfo(url.toLocalFile()));
}
QVariantList Controller::appearanceFiles() const {
    QVariantList files;
    if (blocked())
        return files;
    for (const auto &kind : kinds) {
        auto path = directory(settings_path_, kind);
        if (path.isEmpty())
            continue;
        int n = 0;
        for (const auto &info : QDir(path).entryInfoList({"*.json"}, QDir::Files, QDir::Name)) {
            if (++n > 128) {
                files.append(QVariantMap{{"error", kind + " > 128"}});
                break;
            }
            auto item = readFile(info);
            item.insert("directoryKind", kind);
            files.append(item);
        }
    }
    return files;
}
QString Controller::writeAppearance(const QVariantMap &resource, const QUrl &url,
                                    bool replace) const {
    if (blocked())
        return "Disabled";
    const QString kind = resource.value("kind").toString(), id = resource.value("id").toString();
    const auto bytes =
        QJsonDocument(QJsonObject::fromVariantMap(resource)).toJson(QJsonDocument::Compact);
    static const QRegularExpression validId("^[a-z0-9][a-z0-9-]{0,63}\\z");
    if (!validId.match(id).hasMatch() || !kinds.contains(kind) || bytes.size() > limit ||
        !shallow(bytes))
        return "Invalid resource";
    QString path;
    if (url.isEmpty()) {
        const auto folder = directory(settings_path_, kind);
        if (folder.isEmpty() || !QDir().mkpath(folder))
            return "Invalid folder";
        const auto entries = QDir(folder).entryInfoList({"*.json"}, QDir::Files, QDir::Name);
        if (entries.size() > 128)
            return "Limit 128";
        for (const auto &entry : entries) {
            const auto obj =
                QJsonDocument::fromJson(readFile(entry).value("json").toString().toUtf8()).object();
            if (obj.value("id").toString() != id)
                continue;
            if (!replace || !path.isEmpty() || obj.value("kind").toString() != kind)
                return "ID conflict";
            path = entry.absoluteFilePath();
        }
        if (path.isEmpty()) {
            if (entries.size() >= 128)
                return "Limit 128";
            path = folder + "/" + id + ".json";
            if (QFileInfo::exists(path))
                return "File exists";
        }
    } else {
        if (!url.isLocalFile() || !url.host().isEmpty())
            return "Local file required";
        path = url.toLocalFile();
        if (QFileInfo::exists(path) || !path.endsWith(".json", Qt::CaseInsensitive))
            return "Choose a new .json file";
    }
    if (link(QFileInfo(path)))
        return "Invalid path";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        return file.errorString();
    return {};
}
