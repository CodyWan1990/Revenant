import QtQuick
import Quickshell
import "components" as Components

ShellRoot {
    id: root
    function check(condition, message) {
        if (!condition) throw new Error(message);
        console.warn("  ok:", message);
    }
    function textIn(row) {
        return row.children.map(child => child.text).filter(text => text !== undefined).join("|");
    }
    Item {
        Components.MiniGraph {
            id: graph
            visible: false
            name: "Download"
            name2: "Upload"
            values: [3, 1]
            values2: [5, 8]
            format2: value => value + " MB/s"
        }
    }
    Component.onCompleted: {
        try {
            const legend = graph.children.find(item => item.itemAt !== undefined);
            const download = legend.itemAt(0);
            const upload = legend.itemAt(1);
            check(textIn(download) === "Download|1%|peak 3%" && textIn(upload) === "Upload|8 MB/s|peak 8 MB/s",
                  "both legend rows show their latest and peak values in their own units");
            graph.values = [43, 8];
            graph.values2 = [];
            check(legend.itemAt(0) === download && legend.itemAt(1) === upload,
                  "new samples retain both legend rows while the graph is hidden");
            check(textIn(download) === "Download|8%|peak 43%" && textIn(upload) === "Upload|–|peak –",
                  "retained rows update their latest and peak labels");
            graph.name = "";
            check(legend.count === 1 && textIn(legend.itemAt(0)) === "Upload|–|peak –",
                  "an unnamed series is omitted without changing the other series");
            console.warn("RESULT: all mini-graph tests passed");
        } catch (error) {
            console.warn("RESULT: mini-graph tests FAILED:", error);
        }
    }
}
