#include "controller.hpp"
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>

namespace {
QString localIq(const QUrl &url) {
    if (QCoreApplication::arguments().contains("--endurance-dir") ||
        !url.isLocalFile() || !url.host().isEmpty())
        return {};
    const auto path = QDir::cleanPath(url.toLocalFile());
    const QFileInfo info(path);
    if (!info.isAbsolute() || path.startsWith("//") || info.isSymLink() || info.isJunction())
        return {};
    return path;
}
QVariantMap failIq(const QString &code) {
    return {{"error", code}};
}
QString paired(QString path, const QString &suffix) {
    path.chop(4); // .sigmf-meta / .sigmf-data
    return path + suffix;
}
QString dataPath(const QUrl &url) {
    auto path = localIq(url);
    if (path.endsWith(".sigmf-meta"))
        path = localIq(QUrl::fromLocalFile(paired(path, "data")));
    if (path.endsWith(".sigmf-data") || path.endsWith(".cf32", Qt::CaseInsensitive) ||
        path.endsWith(".wav", Qt::CaseInsensitive))
        return path;
    return {};
}
QString stamp(const QFileInfo &info) {
    return QString::number(info.size()) + "-" + QString::number(info.lastModified().toMSecsSinceEpoch());
}
bool openInput(QFile &file, const QUrl &url, const QString &token, qint64 offset, qint64 length) {
    const auto path = dataPath(url);
    const QFileInfo info(path);
    if (path.isEmpty() || !info.isFile() || stamp(info) != token || offset < 0 ||
        length <= 0 || offset > info.size() - length)
        return false;
    file.setFileName(path);
    return file.open(QIODevice::ReadOnly) && file.seek(offset);
}
} // namespace

QVariantMap Controller::inspectIq(const QUrl &url) const {
    const auto path = dataPath(url);
    const QFileInfo info(path);
    if (path.isEmpty() || !info.isFile() || info.size() <= 0)
        return failIq("path");
    QVariantMap result{{"size", info.size()}, {"token", stamp(info)}, {"name", info.fileName()}};
    if (path.endsWith(".wav", Qt::CaseInsensitive)) {
        QFile wav(path);
        if (!wav.open(QIODevice::ReadOnly))
            return failIq("read");
        result["kind"] = "wav";
        result["header"] = wav.read(65536);
    } else {
        const bool sig = path.endsWith(".sigmf-data");
        const auto side = localIq(QUrl::fromLocalFile(sig ? paired(path, "meta") : path + ".json"));
        QFile metadata(side);
        if (side.isEmpty() || !QFileInfo(side).isFile() || !metadata.open(QIODevice::ReadOnly))
            return failIq("metadata");
        constexpr int limit = 2 * 1024 * 1024;
        const auto bytes = metadata.read(limit + 1);
        if (bytes.size() > limit || !bytes.isValidUtf8() || metadata.error() != QFileDevice::NoError)
            return failIq("metadata");
        result["kind"] = sig ? "sigmf" : "cf32";
        result["json"] = QString::fromUtf8(bytes);
    }
    return result;
}

QByteArray Controller::iqWindow(const QUrl &url, const QString &token, qint64 offset, qint64 length) const {
    QFile input;
    if (length > 4096 * 8 || !openInput(input, url, token, offset, length))
        return {};
    const auto bytes = input.read(length);
    return bytes.size() == length ? bytes : QByteArray{};
}

QString Controller::exportIq(const QUrl &url, const QString &token, qint64 offset, qint64 length,
                             const QUrl &destination, const QString &json) const {
    const auto path = localIq(destination);
    if (!path.endsWith(".sigmf-data") || !QJsonDocument::fromJson(json.toUtf8()).isObject())
        return "path";
    const auto side = localIq(QUrl::fromLocalFile(paired(path, "meta")));
    QFile input;
    if (length > 32 * 1024 * 1024)
        return "limit";
    if (!openInput(input, url, token, offset, length))
        return "read";
    QFile output(path), meta(side);
    if (side.isEmpty() || !output.open(QIODevice::WriteOnly | QIODevice::NewOnly))
        return "path";
    if (!meta.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        output.remove();
        return "path";
    }
    bool ok = true;
    for (qint64 left = length; left > 0 && ok;) {
        const auto bytes = input.read(qMin<qint64>(left, 256 * 1024));
        ok = !bytes.isEmpty() && output.write(bytes) == bytes.size();
        left -= bytes.size();
    }
    const auto utf8 = json.toUtf8();
    if (!ok || !output.flush() || meta.write(utf8) != utf8.size() || !meta.flush()) {
        output.remove();
        meta.remove();
        return "write";
    }
    return {};
}
