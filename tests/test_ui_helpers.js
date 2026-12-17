// Run with: node tests/test_ui_helpers.js
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const context = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, "..", "ClipboardUtils.js"), "utf8"), context);
const { normalizeSettings, label, matching, reconcileRows, partitionMatches } = context;
const normalize = value => JSON.parse(JSON.stringify(value));
assert.deepEqual(normalize(normalizeSettings({})), {
    language: "ru", width: 630, height: 440, animationScale: 1,
    scrollVelocity: 3000, fullTextSearch: true
});
assert.equal(normalizeSettings({ width: 9999, animationScale: 0 }).width, 1400);
assert.equal(normalizeSettings({ animationScale: 0 }).animationScale, 0.25);
assert.equal(normalizeSettings({ height: "bad" }).height, 440);
assert.equal(label("history", "en"), "Clipboard history");
const row = (uid, preview = uid) => ({ uid, preview, mime: "", image: false, pinned: false, sourceUid: "" });
class Model {
    constructor(rows) { this.rows = rows.map(r => ({ ...r })); this.writes = 0; }
    get count() { return this.rows.length; }
    get(i) { return this.rows[i]; }
    insert(i, row) { this.rows.splice(i, 0, { ...row }); this.writes++; }
    remove(i, count = 1) { this.rows.splice(i, count); this.writes++; }
    move(from, to, n) { this.rows.splice(to, 0, ...this.rows.splice(from, n)); this.writes++; }
    set(i, row) { this.rows[i] = { ...row }; this.writes++; }
}
const initial = [row("1"), row("2"), row("3")];
const model = new Model(initial);
reconcileRows(model, initial);
assert.equal(model.writes, 0);
const changed = [row("3"), row("4"), row("1", "updated")];
reconcileRows(model, changed);
assert.deepEqual(model.rows, changed);
reconcileRows(model, []);
assert.equal(model.count, 0);
const found = matching("text", [row("1", "prefix"), row("2", "needle")], "needle", { "1": true });
assert.deepEqual(normalize(found.map(r => r.uid)), ["1", "2"]);
const previewModel = new Model([row("5", "short")]);
reconcileRows(previewModel, [{ ...row("5", "short"), displayPreview: "short expanded" }]);
assert.equal(previewModel.rows[0].displayPreview, "short expanded");
assert.deepEqual(normalize(matching("text", previewModel.rows, "expanded", {}).map(r => r.uid)), ["5"]);
const settings = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "settings.example.json"), "utf8"));
assert.deepEqual(normalize(normalizeSettings({})), settings);
assert.equal(normalizeSettings({fullTextSearch: "false"}).fullTextSearch, true);
assert.equal(normalizeSettings({fullTextSearch: false}).fullTextSearch, false);
const partition = partitionMatches([row("1", "needle"), {...row("2", "needle"), image: true}], "needle", {});
assert.deepEqual(normalize(partition.all.map(r => r.uid)), ["1", "2"]);
assert.deepEqual(normalize(partition.text.map(r => r.uid)), ["1"]);
assert.deepEqual(normalize(partition.image.map(r => r.uid)), ["2"]);
const largeModel = new Model(Array.from({length: 750}, (_, i) => row(String(i))));
reconcileRows(largeModel, largeModel.rows.slice(0, 5));
assert.equal(largeModel.writes, 1);
assert.equal(largeModel.count, 5);
console.log("UI helper tests passed");
