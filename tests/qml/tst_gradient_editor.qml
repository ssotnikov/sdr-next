import QtQuick
import QtTest

TestCase {
    name: "GradientEditor"
    when: windowShown
    property var win
    property var dialog
    function initTestCase() {
        const c = Qt.createComponent("../../app/Main.qml");
        compare(c.status, Component.Ready, c.errorString());
        win = c.createObject(null);
        verify(win !== null);
        dialog = findChild(win, "appearanceDialog");
        verify(dialog !== null);
    }
    function init() {
        dialog.open();
        tryCompare(dialog, "visible", true);
    }
    function cleanup() {
        dialog.close();
        tryCompare(dialog, "visible", false);
    }
    function cleanupTestCase() {
        win.destroy();
    }
    function test_draft() {
        dialog.choose(3, "builtin:next");
        const id = dialog.saved.colorMapId;
        const first = dialog.original.stops[0].color;
        const count = dialog.points.length;
        compare(dialog.alter(0, "add", 0), 1);
        compare(dialog.points.length, count + 1);
        compare(dialog.original.stops.length, count);
        compare(dialog.alter(1, "move", .05), 1);
        compare(dialog.points[1].pos, .05);
        dialog.alter(1, "move", 0);
        compare(dialog.points[1].pos, .05);
        verify(!dialog.change(0, "#112233ff"));
        compare(dialog.points[0].color, first);
        verify(dialog.change(0, "#112233"));
        compare(dialog.original.stops[0].color, first);
        dialog.showDraft(false);
        compare(dialog.saved.colorMapId, id);
        compare(dialog.current[3].stops[0].color, "#112233");
        dialog.close();
        tryCompare(dialog, "visible", false);
        compare(dialog.preview, null);
        compare(dialog.saved.colorMapId, id);
    }
    function test_graphical_point_edit() {
        dialog.choose(3, "builtin:next");
        const editor = findChild(dialog, "gradientEditor");
        const rail = findChild(dialog, "gradientRail");
        const original = findChild(dialog, "originalSample");
        const draft = findChild(dialog, "draftSample");
        tryVerify(() => rail.width > 100 && rail.visible);
        const x = rail.width * dialog.points[1].pos;
        mousePress(rail, x, 16, Qt.LeftButton);
        mouseMove(rail, rail.width * .28, 16, 10, Qt.LeftButton);
        mouseRelease(rail, rail.width * .28, 16, Qt.LeftButton);
        compare(editor.selected, 1);
        verify(Math.abs(dialog.points[1].pos - .28) < .01);
        compare(dialog.original.stops[1].pos, .2);
        const baseline = original.samples[128];
        editor.gamma = 2;
        verify(original.samples[128] !== baseline);
        verify(original.samples[128] !== draft.samples[128]);
        editor.setByte(0, 255);
        compare(editor.hex.slice(1, 3), "ff");
        dialog.restoreOriginal();
        compare(editor.gamma, 1);
        compare(dialog.dirty, false);
        compare(dialog.points[1].pos, .2);
        compare(original.samples[128], draft.samples[128]);
    }
    function test_fixed_map() {
        dialog.choose(3, "builtin:ocean");
        const editor = findChild(dialog, "gradientEditor");
        editor.selected = 19;
        verify(editor.fixed);
        verify(!editor.movable);
        const old = editor.hex;
        editor.alter("reverse", 0);
        compare(editor.selected, 236);
        compare(editor.hex, old);
    }
    function test_role_alpha() {
        dialog.choose(1, "builtin:default");
        const editor = findChild(dialog, "gradientEditor");
        verify(editor.alpha);
        editor.setByte(3, 128);
        compare(editor.hex.slice(7), "80");
        const before = dialog.original.variants[dialog.variant].colors.traceFill;
        verify(dialog.change("traceFill", "#12345600"));
        compare(dialog.roles.traceFill, "#12345600");
        compare(dialog.original.variants[dialog.variant].colors.traceFill, before);
        verify(!dialog.change("trace", "#ff000011"));
    }
}
