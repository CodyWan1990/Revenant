// CopyQ evaluates this script against its private History tab.
function displayText(data) {
    var text = str(data);
    if (!text || text.indexOf("\0") !== -1) return "";
    // Older CopyQ releases can still validate the same UTF-8 round trip.
    var valid = typeof data.equals === "function" && typeof fromUnicode === "function"
        ? data.equals(fromUnicode(text, "UTF-8"))
        : toBase64(text) === toBase64(data);
    return valid ? text : "";
}

(function (action, id) {
    tab("History");
    var length = size();
    var rows = [];
    for (var row = 0; row < length; row++) {
        if (action === "clear") {
            rows.push(row);
            continue;
        }
        var data = read(mimeText, row);
        var text = displayText(data);
        if (!text) continue;
        if (action === "count") {
            rows.push(row);
        } else if (action === "list") {
            var preview = text.slice(0, 20000);
            var lines = preview.replace(/\n$/, "").split("\n");
            var display = lines[0];
            if (lines.length > 1) display += " (" + lines.length + " lines)";
            rows.push({ id: toBase64(sha256sum(data)), display: display, text: preview });
        } else if (toBase64(sha256sum(data)) === id) {
            // Rows can shift while the panel is open. Operate on the matching content.
            if (action === "remove") remove(row);
            else if (action === "copy") {
                if (!copy(mimeText, data)) fail();
                copySelection(mimeText, data);
            }
            return;
        }
    }
    if (action === "clear") {
        if (rows.length) remove.apply(null, rows);
    } else if (action === "count") {
        return rows.length;
    } else if (action === "list") {
        return JSON.stringify(rows);
    } else {
        fail();
    }
})(str(arguments[1]), str(arguments[2] || ""));
