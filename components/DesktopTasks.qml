import Quickshell
import Quickshell.Io
import QtQuick

// Виджет «Планы» на рабочем столе: дедлайны и дела из Obsidian.
// Здесь только данные, процессы и настройки; карточки рисует TasksCard.qml.
// Карточек может быть одна («Планы» целиком) или две отдельные («Планы» и «Дела»,
// настройка «Отдельные карточки»): у каждой свои место, монитор, размер и прозрачность.
// Подробная правка дела — окно TaskEditor.qml (дата, срочность, повтор, комментарий, подпункты).
// Данные: scripts/obsidian-tasks.py, источник истины — markdown-файлы хранилища.
Scope {
    id: w

    property string script: root.configPath + "/scripts/obsidian-tasks.py"
    property bool shown: true

    // --- данные ---
    property var deadlines: []
    property var todos: []
    property string today: ""
    property string todoFile: ""
    property string errorText: ""
    property string filter: "week"      // overdue | today | tomorrow | week
    property bool loaded: false

    // --- настройки (state/desktop-widget.json) ---
    property real fontScale: 1.0        // масштаб текста виджета и окна редактора
    function fs(n) { return Math.max(7, Math.round(n * fontScale)) }
    function setFontScale(v) {
        fontScale = Math.round(v * 100) / 100
        Quickshell.execDetached(["python3", script, "set", "fontScale", String(fontScale)])
    }
    property bool split: false          // отдельные карточки «Планы» и «Дела»
    property var cards: ({})            // { main|plans|todos: {x, y, screen, collapsed, width, height, opacity} }
    readonly property var cardDefaults: ({
        main:  { x: 60,  y: 80, screen: "", collapsed: false, width: 0, height: 0, opacity: 0.72 },
        plans: { x: 60,  y: 80, screen: "", collapsed: false, width: 0, height: 0, opacity: 0.72 },
        todos: { x: 470, y: 80, screen: "", collapsed: false, width: 0, height: 0, opacity: 0.72 }
    })
    function conf(key) {
        var d = cardDefaults[key], c = cards[key] || {}, r = {}
        for (var k in d) r[k] = c[k] !== undefined ? c[k] : d[k]
        return r
    }
    function saveCard(key, patch) {
        var all = Object.assign({}, cards)
        all[key] = Object.assign(conf(key), patch)
        cards = all
        Quickshell.execDetached(["python3", script, "set", "cards." + key, JSON.stringify(all[key])])
    }
    function setSplit(v) {
        split = v
        Quickshell.execDetached(["python3", script, "set", "split", v ? "true" : "false"])
    }

    // --- раскрытые дела (комментарий и подпункты) ---
    property var expanded: ({})
    function itemKey(it) { return it.file + "|" + it.title }
    function toggleExpanded(it) {
        var e = Object.assign({}, expanded), k = itemKey(it)
        if (e[k]) delete e[k]; else e[k] = true
        expanded = e
    }

    // --- окно редактора: какое дело и в какой карточке открыто ---
    property var editorItem: null       // пункт из списка или { isNew: true, date }
    property string editorCard: ""
    function openEditor(item, cardKey) { editorItem = item; editorCard = cardKey }
    function newItem(cardKey, title) {
        openEditor({ isNew: true, title: title || "", date: pickedDay }, cardKey)
    }
    function closeEditor() { editorItem = null; editorCard = "" }

    // --- неделя: Пн–Сб (Вс — только если на него что-то есть) ---
    property string weekLayout: "rows"  // rows — дни друг под другом, columns — дни в ряд (широкая карточка)
    property int weekOffset: 0          // 0 — текущая неделя, ±1 — соседние
    property string pickedDay: ""       // день, выбранный кликом в неделе: новое дело пойдёт на него
    signal dayPicked()
    function pickDay(iso) {
        pickedDay = pickedDay === iso ? "" : iso
        if (pickedDay) dayPicked()
    }
    function shortDay(iso) {
        var d = parseIso(iso)
        return wdays[d.getDay()] + " " + d.getDate() + " " + months[d.getMonth()]
    }
    property var weekData: ({})         // { "ГГГГ-ММ-ДД": {open, done, priority, items[]} }
    property var weekStart: {
        if (!today) return new Date()
        var t = parseIso(today)
        return new Date(t.getFullYear(), t.getMonth(), t.getDate() - (t.getDay() + 6) % 7 + 7 * weekOffset)
    }
    function isoOf(d) {
        return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0")
    }
    property var weekDays: {
        var r = []
        for (var i = 0; i < 7; i++) {
            var d = new Date(weekStart.getFullYear(), weekStart.getMonth(), weekStart.getDate() + i)
            var iso = isoOf(d)
            var data = weekData[iso]
            if (i === 6 && !data) continue  // воскресенье показываем, только если есть планы
            r.push({ iso: iso, date: d, items: data ? data.items : [], open: data ? data.open : 0 })
        }
        return r
    }
    property int weekMaxItems: { var m = 0; for (var i = 0; i < weekDays.length; i++) m = Math.max(m, weekDays[i].items.length); return m }
    property int weekOpen: { var n = 0; for (var k in weekData) n += weekData[k].open; return n }
    readonly property string weekTitle: {
        var a = weekStart, b = new Date(a.getFullYear(), a.getMonth(), a.getDate() + 6)
        var s = a.getDate() + (a.getMonth() !== b.getMonth() ? " " + months[a.getMonth()] : "")
        return s + " – " + b.getDate() + " " + months[b.getMonth()]
    }
    function loadWeek() {
        if (!today) return
        weekProc.command = ["python3", script, "range", isoOf(weekStart),
                            isoOf(new Date(weekStart.getFullYear(), weekStart.getMonth(), weekStart.getDate() + 6))]
        if (!weekProc.running) weekProc.running = true
    }
    onWeekStartChanged: loadWeek()
    function setWeekLayout(l) {
        weekLayout = l
        Quickshell.execDetached(["python3", script, "set", "weekLayout", l])
    }

    // --- оформление ---
    readonly property color bg: root.walBackground
    readonly property color fg: root.walForeground
    readonly property color accent: root.walColor5
    readonly property color dim: root.walColor8
    readonly property color danger: root.walColor1
    readonly property color ok: root.walColor2
    readonly property string fontName: "JetBrainsMono Nerd Font"

    // ---------- даты ----------
    function parseIso(s) { var p = s.split("-"); return new Date(+p[0], +p[1] - 1, +p[2]) }
    function dayDiff(iso) {
        if (!iso || !today) return 999
        return Math.round((parseIso(iso) - parseIso(today)) / 86400000)
    }
    readonly property var wdays: ["вс", "пн", "вт", "ср", "чт", "пт", "сб"]
    readonly property var months: ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"]
    function dayLabel(iso) {
        var d = dayDiff(iso)
        if (d === 0) return "сегодня"
        if (d === 1) return "завтра"
        if (d === -1) return "вчера"
        var dt = parseIso(iso)
        return wdays[dt.getDay()] + " " + dt.getDate() + " " + months[dt.getMonth()]
    }
    function inFilter(item, f) {
        var d = dayDiff(item.date)
        if (f === "overdue") return d < 0
        if (f === "today") return d <= 0
        if (f === "tomorrow") return d === 1
        return true
    }
    function count(f) {
        var n = 0
        for (var i = 0; i < deadlines.length; i++) if (!deadlines[i].done && inFilter(deadlines[i], f)) n++
        return n
    }
    property var visibleDeadlines: {
        var r = []
        for (var i = 0; i < deadlines.length; i++) if (inFilter(deadlines[i], filter)) r.push(deadlines[i])
        return r
    }
    property int openTodos: { var n = 0; for (var i = 0; i < todos.length; i++) if (!todos[i].done) n++; return n }

    // ---------- процессы ----------
    function refresh() { if (!listProc.running) listProc.running = true; loadWeek() }
    function run(args) {
        errorText = ""
        actionQueue.push(["python3", script].concat(args))
        nextAction()
    }
    property var actionQueue: []
    function nextAction() {
        if (actionProc.running || actionQueue.length === 0) return
        actionProc.command = actionQueue.shift()
        actionProc.running = true
    }

    Process {
        id: listProc
        command: ["python3", w.script, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var d = JSON.parse(text)
                    if (!d.ok) { w.errorText = d.error || "ошибка"; return }
                    w.today = d.today
                    w.todoFile = d.todoFile
                    w.deadlines = d.deadlines
                    w.todos = d.todos
                    if (!w.loaded) {
                        var st = d.state || {}
                        var c = st.cards || {}
                        if (!c.main && st.x !== undefined)  // настройки до появления нескольких карточек
                            c.main = { x: st.x, y: st.y, screen: st.screen || "", collapsed: !!st.collapsed }
                        w.cards = c
                        w.split = st.split === true
                        if (st.weekLayout) w.weekLayout = st.weekLayout
                        if (st.fontScale) w.fontScale = st.fontScale
                        w.loaded = true
                    }
                } catch (e) { w.errorText = "не удалось прочитать хранилище" }
            }
        }
    }
    Process {
        id: weekProc
        stdout: StdioCollector {
            onStreamFinished: {
                try { var d = JSON.parse(text); if (d.ok) w.weekData = d.days } catch (e) {}
            }
        }
    }
    Process {
        id: actionProc
        stdout: StdioCollector {
            onStreamFinished: {
                try { var d = JSON.parse(text); if (!d.ok) w.errorText = d.error } catch (e) {}
            }
        }
        onExited: { w.refresh(); w.nextAction() }
    }

    Timer { interval: 30000; running: true; repeat: true; onTriggered: w.refresh() }

    // Уведомления: раз в минуту скрипт решает, о чём напомнить (сводка, ⏰, за час, накануне)
    Timer {
        interval: 60000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: Quickshell.execDetached(["python3", w.script, "notify"])
    }

    // LMS ТПУ: скрипт сам решает, пора ли (раз в 30 мин), и молча выходит, если токена нет
    Process {
        id: lmsProc
        command: ["python3", w.script, "lms-sync"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var d = JSON.parse(text)
                    if (d.ok && (d.added || d.closed || d.moved)) w.refresh()
                } catch (e) {}
            }
        }
    }
    Timer {
        interval: 300000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: if (!lmsProc.running) lmsProc.running = true
    }

    function openNote(file) { Quickshell.execDetached(["python3", script, "open", file]) }
    // задания из LMS открываем на сайте, остальное — заметкой в Obsidian
    function openItem(it) { if (it.url) Qt.openUrlExternally(it.url); else openNote(it.file) }
    Component.onCompleted: refresh()

    // Видео-обои тоже на слое Bottom: после их перезапуска поднимаем карточки обратно наверх
    property bool remapping: false
    Connections {
        target: root
        function onVideoWallsChanged() { remapTimer.restart() }
    }
    Timer { id: remapTimer; interval: 400; onTriggered: { w.remapping = true; Qt.callLater(function() { w.remapping = false }) } }

    // ---------- карточки ----------
    TasksCard { tw: w; key: "main";  title: "Планы"; showPlans: true;  showTodos: true;  active: !w.split }
    TasksCard { tw: w; key: "plans"; title: "Планы"; showPlans: true;  showTodos: false; active: w.split }
    TasksCard { tw: w; key: "todos"; title: "Дела";  showPlans: false; showTodos: true;  active: w.split }
}

