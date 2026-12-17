#include "controller.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QStorageInfo>
#include <QtEndian>
#include <cmath>

namespace {
constexpr int limit = 8 * 1024 * 1024;
bool disabled() {
    return QCoreApplication::arguments().contains("--endurance-dir");
}
QString local(const QUrl &url) {
    if (disabled() || !url.isLocalFile() || !url.host().isEmpty())
        return {};
    const auto path = QDir::cleanPath(url.toLocalFile());
    const QFileInfo info(path);
    if (!info.isAbsolute() || path.startsWith("//") || info.isSymLink() || info.isJunction())
        return {};
    return path;
}
QString document(const QString &settings, const QString &kind) {
    if (disabled() || (kind != "statistics" && kind != "archive" && kind != "dsp" && kind != "swl" &&
                       kind != "antennas" && kind != "satellites" && kind != "sstv"))
        return {};
    const auto path = QFileInfo(settings).absoluteDir().filePath(kind + "-v1.json");
    return local(QUrl::fromLocalFile(path));
}
QVariantMap failure(const QString &key) {
    return {{"error", key}};
}
bool wavHeader(const QByteArray &h, qint64 size) {
    if (h.size() != 44 || !h.startsWith("RIFF") || h.mid(8, 8) != "WAVEfmt " ||
        h.mid(36, 4) != "data" || size <= 44 || size % 2)
        return false;
    const auto u16 = [&](int pos) { return qFromLittleEndian<quint16>(h.constData() + pos); };
    const auto u32 = [&](int pos) { return qFromLittleEndian<quint32>(h.constData() + pos); };
    return u32(4) == size - 8 && u32(16) == 16 && u16(20) == 1 && u16(22) == 1 &&
           u32(24) == 48000 && u32(28) == 96000 && u16(32) == 2 && u16(34) == 16 &&
           u32(40) == size - 44;
}
} // namespace

QVariantMap Controller::readTouchstone(const QUrl &url) const {
    const auto path = local(url);
    const QFileInfo info(path);
    const auto ext = info.suffix().toLower();
    if (path.isEmpty() || !info.isFile() || (ext != "s1p" && ext != "s2p"))
        return failure("path");
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return failure("read");
    constexpr int maxSize = 2 * 1024 * 1024;
    const auto bytes = file.read(maxSize + 1);
    if (bytes.size() > maxSize)
        return failure("size");
    if (file.error() != QFileDevice::NoError)
        return failure("read");
    return {{"ports", ext == "s1p" ? 1 : 2},
            {"text", bytes.isValidUtf8() ? QString::fromUtf8(bytes) : QString::fromLatin1(bytes)}};
}

QVariantMap Controller::readCollection(const QString &kind) const {
    const auto path = document(settings_path_, kind);
    if (path.isEmpty())
        return failure("path");
    QFile file(path);
    if (!file.exists())
        return {{"missing", true}};
    if (!QFileInfo(path).isFile() || !file.open(QIODevice::ReadOnly))
        return failure("read");
    const auto bytes = file.read(limit + 1);
    if (file.error() != QFileDevice::NoError || bytes.size() > limit || !bytes.isValidUtf8())
        return failure("read");
    return {{"json", QString::fromUtf8(bytes)}};
}
QString Controller::writeCollection(const QString &kind, const QString &json) const {
    const auto path = document(settings_path_, kind);
    if (path.isEmpty() || !QDir().mkpath(QFileInfo(path).absolutePath()))
        return "path";
    const auto bytes = json.toUtf8();
    const auto maxBytes = kind == "swl" ? 2 * 1024 * 1024 : limit;
    if (bytes.size() > maxBytes || !QJsonDocument::fromJson(bytes).isObject())
        return "size";
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        return "write";
    return {};
}
QVariantMap Controller::inspectRecording(const QUrl &url) const {
    const auto path = local(url);
    const QFileInfo info(path);
    if (path.isEmpty() || !info.isFile() || info.size() <= 0)
        return failure("path");
    QVariantMap result{{"name", info.fileName()}, {"bytes", info.size()},
                       {"url", QUrl::fromLocalFile(path).toString(QUrl::FullyEncoded)}};
    if (path.endsWith(".wav", Qt::CaseInsensitive)) {
        QFile wav(path);
        if (!wav.open(QIODevice::ReadOnly) || !wavHeader(wav.read(44), info.size()))
            return failure("metadata");
        result["kind"] = "wav";
    } else if (path.endsWith(".cf32", Qt::CaseInsensitive)) {
        const auto sidecar = local(QUrl::fromLocalFile(path + ".json"));
        QFile file(sidecar);
        if (sidecar.isEmpty() || !QFileInfo(sidecar).isFile() || !file.open(QIODevice::ReadOnly))
            return failure("metadata");
        const auto bytes = file.read(limit + 1);
        if (file.error() != QFileDevice::NoError || bytes.size() > limit || !bytes.isValidUtf8())
            return failure("metadata");
        const auto meta = QJsonDocument::fromJson(bytes);
        if (!meta.isObject())
            return failure("metadata");
        result["kind"] = "iq";
        result["meta"] = meta.object().toVariantMap();
    } else {
        return failure("metadata");
    }
    return result;
}
QVariantMap Controller::decoderAudio(const QUrl &url, double seconds) const {
    const auto path = local(url);
    if (!path.endsWith(".wav", Qt::CaseInsensitive) || !QFileInfo(path).isFile() ||
        !std::isfinite(seconds) || seconds < 0 || seconds > 45000)
        return failure("audio");
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return failure("read");
    const auto size = file.size();
    const auto sample = static_cast<qint64>(std::llround(seconds * 48000.0));
    const auto start = 44 + 2 * sample;
    if (!wavHeader(file.read(44), size) || start >= size || !file.seek(start))
        return failure("audio");
    const auto count = qMin<qint64>(size - start, 60 * 96000);
    const auto bytes = file.read(count);
    if (bytes.size() != count || file.error() != QFileDevice::NoError)
        return failure("read");
    return {{"bytes", bytes}, {"sample", sample}, {"name", QFileInfo(path).fileName()}};
}

QString Controller::saveRobotImage(const QUrl &url, const QString &hex) const {
    constexpr int width = 320, height = 240;
    if (disabled() || hex.size() != width * height * 6)
        return "image";
    const auto bytes = QByteArray::fromHex(hex.toLatin1());
    if (bytes.size() != width * height * 3)
        return "image";
    const QImage image(reinterpret_cast<const uchar *>(bytes.constData()), width, height,
                       width * 3, QImage::Format_RGB888);
    return saveWaterfall(url, image);
}

QVariantMap Controller::audioWindow(const QUrl &url, double seconds) const {
    const auto path = local(url);
    if (!path.endsWith(".wav", Qt::CaseInsensitive) || !QFileInfo(path).isFile() ||
        !std::isfinite(seconds) || seconds < 0 || seconds > 45000)
        return failure("audio");
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly) || !wavHeader(file.read(44), file.size()))
        return failure("audio");
    const auto sample = static_cast<qint64>(std::llround(seconds * 48000.0));
    if (!file.seek(44 + 2 * sample))
        return failure("audio");
    const auto bytes = file.read(4096);
    if (bytes.size() != 4096)
        return failure("audio");
    QVariantList pcm;
    pcm.reserve(2048);
    for (int i = 0; i < 2048; ++i)
        pcm.append(qFromLittleEndian<qint16>(bytes.constData() + 2 * i) / 32768.0);
    return {{"pcm", pcm}, {"sample", sample}, {"name", QFileInfo(path).fileName()}};
}

QString Controller::saveWaterfall(const QUrl &url, const QImage &image) const {
    const auto path = local(url);
    if (!path.endsWith(".png", Qt::CaseInsensitive) || image.isNull())
        return "path";
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly))
        return "path";
    if (!image.save(&file, "PNG") || !file.flush()) {
        file.remove();
        return "write";
    }
    return {};
}

qint64 Controller::recordingSpace(const QUrl &url) const {
    const auto path = local(url);
    if (path.isEmpty() || !QFileInfo(path).isDir())
        return -1;
    const QStorageInfo disk(path);
    return disk.isValid() && disk.isReady() && !disk.isReadOnly() ? disk.bytesAvailable() : -1;
}
