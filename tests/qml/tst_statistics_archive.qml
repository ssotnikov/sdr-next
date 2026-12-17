import QtQuick
import QtTest
import QtQuick.Controls
import "../../app" as App

TestCase {
    id: suite
    name: "StatisticsArchive"
    property var documents: ({})
    property bool fail: false
    property int calls: 0
    function init() {
        documents = {};
        fail = false;
        calls = 0;
    }
    function readCollection(kind) {
        ++calls;
        return documents[kind] ? {
            json: documents[kind]
        } : {
            missing: true
        };
    }
    function writeCollection(kind, json) {
        ++calls;
        if (fail)
            return "write";
        documents[kind] = json;
        return "";
    }
    function inspectRecording(url) {
        ++calls;
        return {
            url: String(url),
            kind: "wav",
            name: "audio.wav",
            bytes: 96044
        };
    }
    function recordingSpace(url) {
        ++calls;
        return 1000000;
    }
    Component {
        id: fixture
        App.CollectionStore {
            backend: suite
            disabled: false
        }
    }
    Component {
        id: panelFixture
        ApplicationWindow {
            id: hostWindow
            property string language: "ru"
            property string recordingFolder: "file:///example"
            property alias collection: archiveStore
            App.CollectionStore {
                id: archiveStore
                backend: suite
                disabled: false
            }
            property alias panel: dialog
            width: 1000
            height: 650
            visible: true
            App.CollectionPanel {
                id: dialog
                host: hostWindow
                store: hostWindow.collection
                bands: []
                events: []
            }
        }
    }
    function test_panel() {
        const w = createTemporaryObject(panelFixture, this);
        verify(w !== null);
        const a = w.collection;
        const point = {
            hz: 14192000,
            channel: 1,
            source: "fft",
            device: "synthetic",
            db: -95
        };
        a.observe([point], 0, 3600000, -75, []);
        a.observe([point], 500, 3600500, -75, []);
        const panel = w.panel;
        panel.open();
        tryCompare(panel, "opened", true);
        const tabs = findChild(panel.contentItem, "collectionTabs");
        const stats = findChild(panel.contentItem, "statisticsPane");
        compare(stats.hour, 1);
        compare(stats.cell.percent, 0);
        compare(stats.selected.cells[0], null);
        tabs.currentIndex = 1;
        const archive = findChild(panel.contentItem, "archivePane");
        archive.inspect("file:///example/one.wav");
        archive.saveEdit({
            sample: 12000,
            name: "first"
        });
        archive.inspect("file:///example/two.wav");
        archive.inspect("file:///example/one.wav");
        compare(archive.row.url, "file:///example/one.wav");
        const marks = findChild(panel.contentItem, "archiveMarks");
        marks.currentIndex = 0;
        marks.activated(0);
        compare(archive.sample, 12000);
        tabs.currentIndex = 2;
        compare(panel.freeBytes, 1000000);
        compare(panel.result.enough, false);
        findChild(panel.contentItem, "estimateMinutes").text = "0";
        compare(panel.result, null);
        w.language = "en";
        compare(tabs.itemAt(2).text, "Recording size");
        panel.close();
        w.hide();
    }
    function test_disabled() {
        const a = createTemporaryObject(fixture, this, {
            disabled: true
        });
        compare(a.available("file:///example"), -1);
        verify(!a.inspect("file:///example/test.wav"));
        verify(!a.savePlan("both", 192000, 60, 512));
        compare(calls, 0);
    }
    function test_separateDocuments() {
        documents.statistics = "{}";
        const a = createTemporaryObject(fixture, this);
        verify(!a.statsReady);
        verify(a.archiveReady);
        verify(a.inspect("file:///example/test.wav"));
        verify(a.update(a.files[0], {
            sample: 1000,
            name: "Start"
        }));
        fail = true;
        verify(!a.update(a.files[0], {
            sample: 2000,
            name: "End"
        }));
        compare(a.files[0].marks.length, 1);
        fail = false;
        verify(a.savePlan("wav", 48000, 5, 128));
        const b = createTemporaryObject(fixture, this);
        compare(b.files[0].marks[0].sample, 1000);
        compare(b.plan.minutes, 5);
        compare(documents.statistics, "{}");
    }
    function test_emptyInterval() {
        const a = createTemporaryObject(fixture, this);
        const p = {
            hz: 14192000,
            channel: 1,
            source: "fft",
            device: "synthetic",
            db: -95
        };
        a.observe([p], 1000, 1000, -75, []);
        a.observe([p], 1200, 1200, -75, []);
        a.reset();
        a.observe([p], 1500, 1500, -75, []);
        a.flush();
        const b = createTemporaryObject(fixture, this);
        compare(b.rows.length, 1);
        compare(b.rows[0].observed, 200);
        compare(b.rows[0].busy, 0);
    }
}
