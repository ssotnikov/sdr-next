import QtQuick
import QtTest
import QtQuick.Controls
import "../../app" as App

TestCase {
    id: suite
    name: "OfflineDecoders"
    property string stored: ""
    property bool rejectWrite: false
    property int reads: 0
    function init() {
        stored = "";
        rejectWrite = false;
        reads = 0;
    }
    function readCollection(kind) {
        reads++;
        return stored ? {
            json: stored
        } : {
            missing: true
        };
    }
    function writeCollection(kind, json) {
        if (rejectWrite)
            return "write";
        stored = json;
        return "";
    }
    function decoderAudio(url, seconds) {
        reads++;
        return receiver.decoderAudio(url, seconds);
    }
    Component {
        id: fixture
        ApplicationWindow {
            id: win
            width: 1000
            height: 750
            visible: true
            property string language: "ru"
            property bool blocked: false
            property alias panel: popup
            App.DecoderPanel {
                id: popup
                host: win
                disabled: win.blocked
                backend: suite
            }
        }
    }
    function test_files() {
        const win = createTemporaryObject(fixture, null);
        const panel = win.panel;
        panel.open();
        tryCompare(panel, "opened", true);
        panel.sourceUrl = testHooks.decoderFixture(false);
        panel.decode();
        compare(panel.result.text, "S", panel.message);
        const tabs = findChild(panel.contentItem, "decoderTabs");
        verify(tabs);
        tabs.currentIndex = 1;
        panel.sourceUrl = testHooks.decoderFixture(true);
        panel.decode();
        tryVerify(() => !!panel.frame, 15000, panel.message);
        compare(panel.frame.hex.length, 460800);
        compare(receiver.saveRobotImage(testHooks.decoderPng(), panel.frame.hex), "");
        verify(testHooks.validDecoderPng());
        compare(receiver.saveRobotImage(testHooks.decoderPng(), panel.frame.hex), "path");
        panel.addFrame();
        compare(panel.images.length, 1);
        tabs.currentIndex = 2;
        tryVerify(() => !!panel.displayed);
        rejectWrite = true;
        panel.persist([]);
        compare(panel.images.length, 1);
        rejectWrite = false;
        panel.persist([]);
        compare(panel.images.length, 0);
        panel.close();
    }
    function test_disabled() {
        const win = createTemporaryObject(fixture, null, {
            blocked: true
        });
        win.panel.load();
        win.panel.decode();
        win.panel.persist([]);
        compare(reads, 0);
        compare(stored, "");
    }
}
