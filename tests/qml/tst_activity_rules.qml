import QtQuick
import QtTest
import "../../app" as App
import "../../app/Rules.js" as Rules

TestCase {
    id: suite
    name: "ActivityRules"
    property string saved: ""
    property bool fail: false
    property int reads: 0
    property var frequencyLibrary: ({
            data: {
                bands: [],
                entries: []
            }
        })
    function readActivity(url) {
        ++reads;
        return saved ? {
            json: saved
        } : {
            missing: true
        };
    }
    function writeActivity(url, text, csv) {
        if (fail)
            return "write";
        saved = text;
        return "";
    }
    function save() {
        return true;
    }
    function init() {
        saved = "";
        fail = false;
        reads = 0;
    }
    Component {
        id: fixture
        App.ActivityStore {
            backend: suite
            library: suite.frequencyLibrary
            device: "synthetic"
            disabled: false
            scanner: App.ChannelMonitor {
                host: suite
                original: undefined
                disabled: false
                library: suite.frequencyLibrary
                status: ({
                        running: true,
                        centerHz: 14192000,
                        rate: 192000
                    })
            }
        }
    }
    function test_disabled() {
        const a = createTemporaryObject(fixture, this, {
            disabled: true
        });
        compare(reads, 0);
        verify(!a.ready);
        verify(!a.save([]));
        compare(saved, "");
    }
    function test_invalid() {
        saved = "{}";
        const a = createTemporaryObject(fixture, this);
        verify(!a.ready);
        verify(!a.save([]));
        compare(saved, "{}");
    }
    function test_watch() {
        const a = createTemporaryObject(fixture, this);
        verify(a.ready);
        const m = a.scanner;
        compare(m.edit(0, {
            hz: 14192000,
            mode: "AM",
            width: 12000
        }), "");
        compare(m.edit(0, {
            hz: 14240000,
            mode: "AM",
            width: 12000
        }), "");
        a.watch();
        verify(a.parallel);
        a.fft([-90, -90, -50, -65], 1000000, 14192000, 192000);
        a.fft([-90, -90, -51, -60], 1200000, 14192000, 192000);
        a.fft([-90, -90, -51, -60], 1300000, 14193000, 192000);
        verify(!a.parallel);
        compare(a.rows.length, 2);
        compare(a.rows[0].reason, "grid");
        compare(a.rows[0].elapsed, 200);
        a.flush();
        const b = createTemporaryObject(fixture, this);
        compare(b.rows.length, 2);
        verify(!b.parallel);
    }
    function test_ruleWrite() {
        const a = createTemporaryObject(fixture, this);
        const r = Object.assign(Rules.draft(), {
            name: "Example",
            enabled: true
        });
        fail = true;
        verify(!a.change(-1, r));
        compare(a.rules.length, 0);
        fail = false;
        verify(a.change(-1, r));
        a.inspect("example.json");
        verify(!a.pending[0].enabled);
        verify(a.rules[0].enabled);
        verify(a.preview(r));
        verify(a.log[0].simulated);
    }
}
