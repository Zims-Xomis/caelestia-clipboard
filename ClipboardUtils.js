// Stateless UI helpers shared by the clipboard panel.
function number(value, fallback, min, max) {
    return typeof value === "number" && Number.isFinite(value)
        ? Math.max(min, Math.min(max, value)) : fallback;
}

function normalizeSettings(value) {
    const v = value && typeof value === "object" ? value : {};
    return {
        language: v.language === "en" ? "en" : "ru",
        width: Math.round(number(v.width, 630, 360, 1400)),
        height: Math.round(number(v.height, 440, 240, 1000)),
        animationScale: number(v.animationScale, 1, 0.25, 2),
        scrollVelocity: Math.round(number(v.scrollVelocity, 3000, 300, 6000)),
        fullTextSearch: typeof v.fullTextSearch === "boolean" ? v.fullTextSearch : true
    };
}

const labels = {
    historyError: ["Не удалось прочитать историю", "Could not read history"],
    pinError: ["Не удалось изменить закрепление", "Could not change pin"],
    copyError: ["Не удалось восстановить запись", "Could not restore entry"],
    deleteError: ["Не удалось удалить запись", "Could not delete entry"],
    wipeError: ["Не удалось очистить буфер", "Could not clear clipboard"],
    confirmWipe: ["Очистить незакреплённое?", "Clear unpinned entries?"],
    history: ["История буфера обмена", "Clipboard history"],
    image: ["Изображение", "Image"],
    emptyEntry: ["Пустая запись", "Empty entry"],
    emptyHistory: ["История пуста", "History is empty"],
    noMatches: ["Ничего не найдено", "No matches"],
    noImages: ["Нет изображений", "No images"],
    noEntries: ["Нет записей", "No entries"],
    search: ["Поиск по истории...", "Search history..."],
    searching: ["Поиск по содержимому...", "Searching contents..."],
    partialSearch: ["Поиск ограничен: показаны доступные совпадения", "Search limited: showing available matches"]
};

function label(key, language) {
    const pair = labels[key];
    return pair ? pair[language === "en" ? 1 : 0] : key;
}

function matching(key, rows, query, fullIds) {
    const needle = query.toLowerCase();
    return rows.filter(e => (key === "all" || (key === "image" ? e.image : !e.image))
        && (!needle || (e.displayPreview || e.preview).toLowerCase().includes(needle) || e.preview.toLowerCase().includes(needle) || fullIds[e.uid] === true));
}

// Evaluate text matching once per query, then partition by type.
function partitionMatches(rows, query, fullIds) {
    const all = matching("all", rows, query, fullIds);
    const text = [], image = [];
    for (const row of all) (row.image ? image : text).push(row);
    return { all, text, image };
}

function sameRow(a, b) {
    return a.uid === b.uid && a.preview === b.preview && a.displayPreview === b.displayPreview && a.mime === b.mime
        && a.image === b.image && a.pinned === b.pinned && a.sourceUid === b.sourceUid;
}

// Keep delegates and their transitions alive. Unchanged rows are not rewritten,
// and newly inserted IDs never require a linear scan of the model.
function reconcileRows(model, rows) {
    const wanted = new Set(rows.map(r => r.uid));
    const existing = new Set();
    // Remove contiguous ranges as one model operation; retain the same
    // delegate remove transitions while reducing change notifications.
    for (let j = model.count - 1; j >= 0;) {
        const uid = model.get(j).uid;
        if (wanted.has(uid)) {
            existing.add(uid);
            --j;
            continue;
        }
        const end = j;
        while (j >= 0 && !wanted.has(model.get(j).uid)) --j;
        model.remove(j + 1, end - j);
    }
    for (let i = 0; i < rows.length; ++i) {
        const next = rows[i];
        if (!existing.has(next.uid)) {
            model.insert(i, next);
            existing.add(next.uid);
            continue;
        }
        let j = i;
        while (j < model.count && model.get(j).uid !== next.uid) ++j;
        if (j === model.count) {
            model.insert(i, next);
            continue;
        }
        if (j !== i) model.move(j, i, 1);
        if (!sameRow(model.get(i), next)) model.set(i, next);
    }
}
