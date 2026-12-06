import QtQuick
import Quickshell.Io
import "UserWidgetSpec.js" as Spec

QtObject {
    id: root
    required property string folder
    readonly property string widgetId: folder.split("/").pop()
    readonly property string widgetPath: folder + "/Widget.qml"
    readonly property url widgetUrl: "file://" + widgetPath.split("/").map(encodeURIComponent).join("/")
    readonly property var result: {
        if (!folder) return null;
        if (!Spec.idPattern.test(widgetId)) return { error: "folder name must be letters, digits, - or _" };
        if (manifest.problem === null || widget.problem === null) return null;
        if (manifest.problem) return { error: manifest.problem };
        if (widget.problem) return { error: widget.problem };
        try {
            const entry = Spec.parse(widgetId, manifest.contents);
            entry.path = widgetPath;
            entry.url = String(widgetUrl);
            entry.mtime = widget.started + "-" + manifest.revision + "-" + widget.revision;
            return { entry };
        } catch (error) {
            return { error: "widget.json: " + error.message };
        }
    }

    function reload() {
        if (!folder) return;
        manifest.reload();
        widget.reload();
    }

    component WidgetFile: FileView {
        required property string filename
        property var problem: null
        property string contents: ""
        readonly property double started: Date.now()
        property int revision: 0
        path: root.folder ? root.folder + "/" + filename : ""
        preload: true
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const next = text();
            if (problem !== "" || next !== contents)
                revision++;
            contents = next;
            problem = "";
        }
        onLoadFailed: error => {
            problem = error === FileViewError.FileNotFound ? "no " + filename
                : filename + ": " + FileViewError.toString(error);
        }
    }

    readonly property WidgetFile manifest: WidgetFile { id: manifest; filename: "widget.json" }
    readonly property WidgetFile widget: WidgetFile { id: widget; filename: "Widget.qml" }
}
