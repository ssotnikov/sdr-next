import QtQuick
import QtQuick.Controls
import QtTest
import "../../app" as App

TestCase {
    id: suite
    name: "Satellites"
    property int reads: 0
    property int writes: 0
    property bool rejectWrite: false
    property string stored: ""
    readonly property var config: ({
            name: "Vanguard",
            grid: "JN58",
            hz: 145800000,
            mask: 10,
            tle: "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753\n" + "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"
        })
    function init() {
        reads = 0;
        writes = 0;
        rejectWrite = false;
        stored = JSON.stringify({
            version: 1,
            config: config,
            plans: []
        });
    }
    function readCollection(kind) {
        ++reads;
        return {
            json: stored
        };
    }
    function writeCollection(kind, json) {
        ++writes;
        if (rejectWrite)
            return "write";
        stored = json;
        return "";
    }
    Component {
        id: fixture
        ApplicationWindow {
            id: win
            width: 1000
            height: 750
            visible: true
            property bool blocked: false
            property alias panel: popup
            property string language: "ru"
            property int reminders: 0
            property double prepared: 0
            function prepareActivity(hz) {
                prepared = hz;
                return "";
            }
            App.SatellitePanel {
                id: popup
                host: win
                backend: suite
                disabled: win.blocked
                onReminder: win.reminders++
            }
        }
    }
    function test_plan() {
        const win = createTemporaryObject(fixture, null);
        const panel = win.panel;
        verify(panel.ready);
        const row = {
            config: config,
            rise: 100000,
            peak: 110000,
            end: 120000,
            el: 30
        };
        panel.addPass(row);
        compare(panel.documentData.plans.length, 1);
        panel.addPass(row);
        compare(writes, 1);
        panel.checkReminders(40000);
        panel.checkReminders(100000);
        compare(win.reminders, 1);
        rejectWrite = true;
        panel.removePass(0);
        compare(panel.documentData.plans.length, 1);
        rejectWrite = false;
        panel.removePass(0);
        compare(JSON.parse(stored).plans.length, 0);
    }
    function test_prepare() {
        const win = createTemporaryObject(fixture, null);
        const panel = win.panel;
        panel.contextData = {
            config: config
        };
        panel.positionData = {
            time: 100000,
            az: 90,
            el: 25,
            km: 1000,
            visible: true,
            shift: -1000
        };
        panel.receiving = true;
        panel.prepare();
        compare(win.prepared, 0);
        panel.receiving = false;
        panel.prepare();
        compare(win.prepared, 145799000);
    }
    function test_disabled() {
        const panel = createTemporaryObject(fixture, null, {
            blocked: true
        }).panel;
        panel.calculate();
        verify(!panel.save(config, []));
        compare(reads, 0);
        compare(writes, 0);
    }
    function test_damaged() {
        stored = "{";
        const panel = createTemporaryObject(fixture, null).panel;
        verify(!panel.ready);
        verify(!panel.save(config, []));
        compare(writes, 0);
    }
}
