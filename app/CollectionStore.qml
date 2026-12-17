import QtQuick
import "ObservationStats.js" as Stats
import "Archive.js" as Archive
import "Activity.js" as Activity

QtObject {
    id: collection
    required property var backend
    required property bool disabled
    property bool statsReady: false
    property bool archiveReady: false
    property var data: Stats.empty()
    property bool dirty: false
    property string inspectedUrl: ""
    property bool trimmed: false
    property var rows: []
    property var files: []
    property var plan: Archive.plan("both", 192000, 60, 1024, -1)
    property string statsError: ""
    property string error: ""
    function read(kind) {
        const file = backend.readCollection(kind);
        if (file.error)
            throw new Error(file.error);
        if (file.missing)
            return null;
        const doc = JSON.parse(file.json);
        if (!doc || doc.version !== 1)
            throw new Error("read");
        return doc;
    }
    function load() {
        if (disabled)
            return;
        try {
            const doc = read("statistics");
            if (doc)
                data = Stats.restore(doc.rows, doc.trimmed);
            refresh();
            statsReady = true;
        } catch (e) {
            statsError = "read";
        }
        try {
            const doc = read("archive");
            if (doc) {
                if (!Array.isArray(doc.files) || doc.files.length > 256 || new Set(doc.files.map(r => r.url)).size !== doc.files.length)
                    throw new Error("read");
                const checked = doc.files.map(Archive.validate);
                const p = doc.plan;
                plan = Archive.plan(p.kind, p.rate, p.minutes, p.part, -1);
                files = checked;
            }
            archiveReady = true;
        } catch (e) {
            error = "read";
        }
    }
    Component.onCompleted: load()
    function observe(points, ms, now, threshold, events) {
        if (!disabled && statsReady && Stats.observe(data, points, ms, now, threshold, events))
            dirty = true;
    }
    function reset() {
        Stats.reset(data);
    }
    function refresh() {
        trimmed = data.trimmed;
        rows = Array.from(data.bins.values()).map(r => Object.assign({}, r));
    }
    function flush() {
        if (!dirty || disabled || !statsReady)
            return;
        refresh();
        statsError = backend.writeCollection("statistics", JSON.stringify({
            version: 1,
            rows: rows,
            trimmed: data.trimmed
        }));
        dirty = !!statsError;
    }
    function exportStats(url, csv, filtered) {
        if (!statsReady || disabled || !String(url))
            return;
        const text = csv ? Stats.csv(filtered, Activity.cell) : JSON.stringify({
            version: 1,
            rows: Stats.exportRows(filtered)
        });
        statsError = backend.writeActivity(url, text, csv);
    }
    function commit(list, estimate) {
        if (disabled || !archiveReady)
            return false;
        const next = estimate || plan;
        error = backend.writeCollection("archive", JSON.stringify({
            version: 1,
            files: list,
            plan: next
        }));
        if (error)
            return false;
        files = list;
        plan = next;
        return true;
    }
    function available(folder) {
        if (disabled || !String(folder))
            return -1;
        return backend.recordingSpace(folder);
    }
    function savePlan(kind, rate, minutes, part) {
        try {
            return commit(files, Archive.plan(kind, rate, minutes, part, -1));
        } catch (e) {
            error = "input";
            return false;
        }
    }
    function inspect(url) {
        if (disabled || !archiveReady || !String(url))
            return false;
        try {
            const file = backend.inspectRecording(url);
            if (file.error)
                throw new Error(file.error);
            if (!commit(Archive.upsert(files, file)))
                return false;
            inspectedUrl = file.url;
            return true;
        } catch (e) {
            error = e.message;
            return false;
        }
    }
    function update(row, values) {
        if (!archiveReady || disabled || !row)
            return false;
        try {
            const list = files.slice();
            const i = list.findIndex(f => f.url === row.url);
            if (i < 0)
                throw new Error("input");
            if (values.sample !== undefined)
                list[i] = Archive.mark(list[i], values.sample, values.name);
            else
                list[i] = Archive.edit(list[i], values.hz, values.mode, values.comment);
            return commit(list);
        } catch (e) {
            error = e.message;
            return false;
        }
    }
    readonly property Timer writer: Timer {
        running: collection.statsReady && !collection.disabled && collection.dirty
        interval: 30000
        repeat: true
        onTriggered: collection.flush()
    }
}
