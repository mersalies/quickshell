import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// Виджет на рабочем столе: дедлайны и дела из Obsidian.
// Живёт на слое Bottom (под окнами, как обои), перетаскивается за шапку.
// Окно прозрачное на весь экран, ввод принимает только карточка (mask), поэтому
// при перетаскивании двигается карточка внутри окна, а не само окно (без рывков).
// Правый клик по шапке переносит его на другой монитор.
// Данные: scripts/obsidian-tasks.py, источник истины — markdown-файлы хранилища.
PanelWindow {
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

    // --- неделя: Пн–Сб (Вс — только если на него что-то есть) ---
    property string weekLayout: "rows"  // rows — дни друг под другом, columns — дни в ряд (широкая карточка)
    property int weekOffset: 0          // 0 — текущая неделя, ±1 — соседние
    property string pickedDay: ""       // день, выбранный кликом в неделе: новое дело пойдёт на него
    function pickDay(iso) {
        pickedDay = pickedDay === iso ? "" : iso
        if (pickedDay) addInput.forceActiveFocus()
    }
    function shortDay(iso) {
        var d = parseIso(iso)
        return wdays[d.getDay()] + " " + d.getDate() + " " + months[d.getMonth()]
    }
    property var weekData: ({})         // { "ГГГГ-ММ-ДД": {open, done, priority, items[]} }
    readonly property bool weekMode: filter === "week" && !collapsed
    property var weekStart: {
        if (!today) return new Date()
        var t = parseIso(today)
        var monday = new Date(t.getFullYear(), t.getMonth(), t.getDate() - (t.getDay() + 6) % 7 + 7 * weekOffset)
        return monday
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

    // --- положение ---
    property string screenName: ""
    property real posX: 60
    property real posY: 80
    property bool collapsed: false

    readonly property color bg: root.walBackground
    readonly property color fg: root.walForeground
    readonly property color accent: root.walColor5
    readonly property color dim: root.walColor8
    readonly property color danger: root.walColor1
    readonly property color ok: root.walColor2
    readonly property string fontName: "JetBrainsMono Nerd Font"

    screen: {
        var list = Quickshell.screens
        for (var i = 0; i < list.length; i++) if (list[i].name === screenName) return list[i]
        return list.length ? list[0] : null
    }
    visible: shown && loaded
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-desktop-tasks"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    mask: Region { item: card }
    readonly property int cardWidth: weekMode && weekLayout === "columns" ? 920 : 380
    onCardWidthChanged: Qt.callLater(clampPos)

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
    function savePos() {
        Quickshell.execDetached(["python3", script, "pos", String(Math.round(posX)), String(Math.round(posY)),
                                 screen ? screen.name : "", collapsed ? "true" : "false"])
    }
    function clampPos() {
        if (!screen) return
        if (width <= 0 || height <= 0) return
        posX = Math.max(0, Math.min(posX, width - cardWidth))
        posY = Math.max(0, Math.min(posY, height - Math.min(card.height, 120)))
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
                        if (st.x !== undefined) w.posX = st.x
                        if (st.y !== undefined) w.posY = st.y
                        if (st.screen) w.screenName = st.screen
                        if (st.collapsed !== undefined) w.collapsed = st.collapsed
                        if (st.weekLayout) w.weekLayout = st.weekLayout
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

    function openNote(file) { Quickshell.execDetached(["python3", script, "open", file]) }
    Component.onCompleted: refresh()

    // Видео-обои тоже на слое Bottom: после их перезапуска поднимаем виджет обратно наверх
    Connections {
        target: root
        function onVideoWallsChanged() { remapTimer.restart() }
    }
    Timer { id: remapTimer; interval: 400; onTriggered: { w.shown = false; Qt.callLater(function() { w.shown = true }) } }

    // ---------- вид ----------
    Rectangle {
        id: card
        x: Math.round(w.posX)
        y: Math.round(w.posY)
        width: w.cardWidth
        height: content.implicitHeight + 24
        radius: 18
        color: Qt.rgba(w.bg.r, w.bg.g, w.bg.b, 0.72)
        border.width: 1
        border.color: Qt.rgba(w.fg.r, w.fg.g, w.fg.b, 0.08)
        clip: true
        Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        ColumnLayout {
            id: content
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
            spacing: 10

            // ---- шапка (за неё таскаем) ----
            Item {
                Layout.fillWidth: true
                implicitHeight: 30

                MouseArea {
                    id: dragArea
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    // координаты в системе окна (= экрана), не зависят от сдвига карточки
                    property point start
                    property real startX: 0
                    property real startY: 0
                    property bool moved: false
                    onPressed: m => {
                        start = mapToItem(null, m.x, m.y)
                        startX = w.posX; startY = w.posY
                        moved = false
                    }
                    onPositionChanged: m => {
                        if (!(m.buttons & Qt.LeftButton)) return
                        var p = mapToItem(null, m.x, m.y)
                        var dx = p.x - start.x, dy = p.y - start.y
                        if (!moved && Math.abs(dx) + Math.abs(dy) < 3) return
                        moved = true
                        w.posX = startX + dx
                        w.posY = startY + dy
                        w.clampPos()
                    }
                    onReleased: m => { if (moved) w.savePos() }
                    onClicked: m => {
                        if (m.button !== Qt.RightButton) return
                        var list = Quickshell.screens
                        if (list.length < 2) return
                        var i = 0
                        for (; i < list.length; i++) if (list[i] === w.screen) break
                        w.screenName = list[(i + 1) % list.length].name
                        Qt.callLater(function() { w.clampPos(); w.savePos() })
                    }
                    onDoubleClicked: { w.collapsed = !w.collapsed; w.savePos() }
                }

                RowLayout {
                    anchors.fill: parent
                    spacing: 8
                    Text {
                        text: "󰃭"
                        color: w.accent
                        font { family: w.fontName; pixelSize: 18 }
                    }
                    ColumnLayout {
                        spacing: 0
                        Text {
                            text: "Планы"
                            color: w.fg
                            font { family: w.fontName; pixelSize: 14; bold: true }
                        }
                        Text {
                            visible: w.today !== ""
                            text: w.today ? (w.wdays[w.parseIso(w.today).getDay()] + ", "
                                  + w.parseIso(w.today).getDate() + " " + w.months[w.parseIso(w.today).getMonth()]) : ""
                            color: w.dim
                            font { family: w.fontName; pixelSize: 10 }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        visible: w.collapsed && w.count("today") > 0
                        text: w.count("today") + " на сегодня"
                        color: w.accent
                        font { family: w.fontName; pixelSize: 11 }
                    }
                    IconBtn { icon: "󰠮"; tip: "Сегодняшний дневник"; onClicked: Quickshell.execDetached(["python3", w.script, "daily"]) }
                    IconBtn { icon: "󰑐"; tip: "Обновить"; onClicked: w.refresh() }
                    IconBtn {
                        icon: w.collapsed ? "󰅀" : "󰅃"
                        onClicked: { w.collapsed = !w.collapsed; w.savePos() }
                    }
                }
            }

            // ---- фильтры ----
            RowLayout {
                visible: !w.collapsed
                Layout.fillWidth: true
                spacing: 4
                Chip { key: "overdue"; label: "Просрочка"; visible: w.count("overdue") > 0; warn: true }
                Chip { key: "today"; label: "Сегодня" }
                Chip { key: "tomorrow"; label: "Завтра" }
                Chip { key: "week"; label: "Неделя" }
                Item { Layout.fillWidth: true }
            }

            // ---- неделя: навигация и выбор вида ----
            RowLayout {
                visible: w.weekMode
                Layout.fillWidth: true
                spacing: 6
                IconBtn { icon: "󰅁"; onClicked: w.weekOffset-- }
                Text {
                    text: w.weekTitle
                    color: w.weekOffset === 0 ? w.fg : w.accent
                    font { family: w.fontName; pixelSize: 12; bold: true }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: w.weekOffset = 0 }
                }
                IconBtn { icon: "󰅂"; onClicked: w.weekOffset++ }
                Item { Layout.fillWidth: true }
                // переключатель вида
                Rectangle {
                    implicitWidth: layoutRow.implicitWidth + 4
                    implicitHeight: 22
                    radius: 11
                    color: Qt.rgba(0, 0, 0, 0.25)
                    Row {
                        id: layoutRow
                        anchors.centerIn: parent
                        Repeater {
                            model: [{ key: "rows", label: "󰕮 строки" }, { key: "columns", label: "󰕭 столбцы" }]
                            Rectangle {
                                required property var modelData
                                width: segText.implicitWidth + 14
                                height: 18
                                radius: 9
                                color: w.weekLayout === modelData.key ? w.accent : "transparent"
                                Text {
                                    id: segText
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: w.weekLayout === modelData.key ? w.bg : w.dim
                                    font { family: w.fontName; pixelSize: 10; bold: w.weekLayout === modelData.key }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: w.setWeekLayout(modelData.key)
                                }
                            }
                        }
                    }
                }
            }

            // ---- неделя строками: дни друг под другом ----
            Flickable {
                visible: w.weekMode && w.weekLayout === "rows"
                Layout.fillWidth: true
                implicitHeight: Math.min(weekRows.implicitHeight, 440)
                contentHeight: weekRows.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Column {
                    id: weekRows
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: w.weekDays
                        Column {
                            id: dayBlock
                            required property var modelData
                            width: weekRows.width
                            spacing: 1
                            WeekDayHead {
                                tw: w; width: parent.width; day: dayBlock.modelData
                                selected: w.pickedDay === dayBlock.modelData.iso
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: w.pickDay(dayBlock.modelData.iso)
                                }
                            }
                            Text {
                                visible: dayBlock.modelData.items.length === 0
                                leftPadding: 8
                                text: "—"
                                color: Qt.rgba(w.dim.r, w.dim.g, w.dim.b, 0.6)
                                font { family: w.fontName; pixelSize: 11 }
                            }
                            Repeater {
                                model: dayBlock.modelData.items
                                delegate: TaskRow {
                                    required property var modelData
                                    width: dayBlock.width
                                    item: modelData
                                    showDate: false
                                }
                            }
                        }
                    }
                }
            }

            // ---- неделя столбцами: дни в ряд ----
            Flickable {
                visible: w.weekMode && w.weekLayout === "columns"
                Layout.fillWidth: true
                implicitHeight: Math.min(weekCols.implicitHeight, 380)
                contentHeight: weekCols.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Row {
                    id: weekCols
                    width: parent.width
                    spacing: 6
                    Repeater {
                        model: w.weekDays
                        Rectangle {
                            id: dayCol
                            required property var modelData
                            readonly property bool isToday: modelData.iso === w.today
                            readonly property bool picked: w.pickedDay === modelData.iso
                            width: (weekCols.width - weekCols.spacing * (w.weekDays.length - 1)) / w.weekDays.length
                            // все дни одной высоты — по самому заполненному
                            height: Math.max(colInner.implicitHeight + 10, 90, 34 + w.weekMaxItems * 40)
                            radius: 10
                            color: isToday ? Qt.rgba(w.accent.r, w.accent.g, w.accent.b, 0.10) : Qt.rgba(0, 0, 0, 0.18)
                            border.width: picked ? 2 : (isToday ? 1 : 0)
                            border.color: picked ? w.accent : Qt.rgba(w.accent.r, w.accent.g, w.accent.b, 0.5)
                            // клик по свободному месту столбца — выбрать день для нового дела
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: w.pickDay(dayCol.modelData.iso)
                            }
                            Column {
                                id: colInner
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 5 }
                                spacing: 1
                                WeekDayHead { tw: w; width: parent.width; day: dayCol.modelData }
                                Text {
                                    visible: dayCol.modelData.items.length === 0
                                    width: parent.width
                                    topPadding: 6
                                    horizontalAlignment: Text.AlignHCenter
                                    text: dayCol.picked ? "пиши ниже ↓" : "свободно"
                                    color: Qt.rgba(w.dim.r, w.dim.g, w.dim.b, 0.6)
                                    font { family: w.fontName; pixelSize: 10 }
                                }
                                Repeater {
                                    model: dayCol.modelData.items
                                    delegate: TaskRow {
                                        required property var modelData
                                        width: colInner.width
                                        item: modelData
                                        showDate: false
                                        compact: true
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ---- дедлайны ----
            Flickable {
                visible: !w.collapsed && !w.weekMode
                Layout.fillWidth: true
                implicitHeight: Math.min(deadlineCol.implicitHeight, 260)
                contentHeight: deadlineCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: deadlineCol
                    width: parent.width
                    spacing: 2

                    Text {
                        visible: w.visibleDeadlines.length === 0
                        width: parent.width
                        topPadding: 6; bottomPadding: 6
                        horizontalAlignment: Text.AlignHCenter
                        text: "На эти дни ничего нет"
                        color: w.dim
                        font { family: w.fontName; pixelSize: 12 }
                    }

                    Repeater {
                        model: w.visibleDeadlines
                        delegate: TaskRow {
                            required property var modelData
                            width: deadlineCol.width
                            item: modelData
                            showDay: true
                        }
                    }
                }
            }

            Rectangle {
                visible: !w.collapsed
                Layout.fillWidth: true
                implicitHeight: 1
                color: Qt.rgba(w.fg.r, w.fg.g, w.fg.b, 0.08)
            }

            // ---- дела и напоминания ----
            RowLayout {
                visible: !w.collapsed
                Layout.fillWidth: true
                Text {
                    text: "󰄲  Дела и напоминания"
                    color: w.fg
                    font { family: w.fontName; pixelSize: 12; bold: true }
                }
                Item { Layout.fillWidth: true }
                Text {
                    property int open: { var n = 0; for (var i = 0; i < w.todos.length; i++) if (!w.todos[i].done) n++; return n }
                    text: open
                    color: w.dim
                    font { family: w.fontName; pixelSize: 11 }
                }
            }

            Flickable {
                visible: !w.collapsed
                Layout.fillWidth: true
                implicitHeight: Math.min(todoCol.implicitHeight, 240)
                contentHeight: todoCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: todoCol
                    width: parent.width
                    spacing: 2
                    Text {
                        visible: w.todos.length === 0
                        width: parent.width
                        topPadding: 4; bottomPadding: 4
                        horizontalAlignment: Text.AlignHCenter
                        text: "Пусто, добавь первое дело ниже"
                        color: w.dim
                        font { family: w.fontName; pixelSize: 12 }
                    }
                    Repeater {
                        model: w.todos
                        delegate: TaskRow {
                            required property var modelData
                            width: todoCol.width
                            item: modelData
                            editable: true
                        }
                    }
                }
            }

            // ---- поле ввода ----
            Rectangle {
                visible: !w.collapsed
                Layout.fillWidth: true
                implicitHeight: 34
                radius: 10
                color: Qt.rgba(0, 0, 0, 0.25)
                border.width: 1
                border.color: addInput.activeFocus ? w.accent : "transparent"

                RowLayout {
                    anchors { fill: parent; leftMargin: 10; rightMargin: 6 }
                    spacing: 6
                    Text { text: "󰐕"; color: w.accent; font { family: w.fontName; pixelSize: 14 } }
                    // выбранный день (клик по дню в неделе); ✕ — снять
                    Rectangle {
                        visible: w.pickedDay !== ""
                        implicitWidth: pickText.implicitWidth + 12
                        implicitHeight: 20
                        radius: 10
                        color: w.accent
                        Text {
                            id: pickText
                            anchors.centerIn: parent
                            text: w.pickedDay ? w.shortDay(w.pickedDay) + "  ✕" : ""
                            color: w.bg
                            font { family: w.fontName; pixelSize: 10; bold: true }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: w.pickedDay = "" }
                    }
                    TextInput {
                        id: addInput
                        Layout.fillWidth: true
                        color: w.fg
                        font { family: w.fontName; pixelSize: 12 }
                        clip: true
                        selectByMouse: true
                        Text {
                            visible: !addInput.text
                            text: w.pickedDay ? "Что сделать в этот день…  @18:30  !1"
                                              : "Новое дело…  @завтра 18:30  !1  ~неделя"
                            color: w.dim
                            font: addInput.font
                        }
                        Keys.onReturnPressed: {
                            if (text.trim() === "") return
                            // день из выбора, если в тексте нет своей @даты
                            w.run(w.pickedDay ? ["add", text.trim(), w.pickedDay] : ["add", text.trim()])
                            text = ""
                        }
                        Keys.onEscapePressed: { text = ""; w.pickedDay = ""; focus = false }
                    }
                }
            }

            Text {
                visible: w.errorText !== ""
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "󰀦 " + w.errorText
                color: w.danger
                font { family: w.fontName; pixelSize: 11 }
            }
        }
    }

    // ---------- компоненты ----------
    component IconBtn: Text {
        property string icon
        property string tip
        signal clicked()
        text: icon
        color: ma.containsMouse ? w.accent : w.dim
        font { family: w.fontName; pixelSize: 15 }
        MouseArea {
            id: ma
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }

    component Chip: Rectangle {
        property string key
        property string label
        property bool warn: false
        readonly property bool active: w.filter === key
        readonly property int n: key === "week" ? w.weekOpen : w.count(key)
        implicitWidth: chipText.implicitWidth + 14
        implicitHeight: 24
        radius: 12
        color: active ? (warn ? w.danger : w.accent) : Qt.rgba(0, 0, 0, 0.25)
        Text {
            id: chipText
            anchors.centerIn: parent
            text: label + (n > 0 ? " " + n : "")
            color: active ? w.bg : (warn ? w.danger : w.fg)
            font { family: w.fontName; pixelSize: 11; bold: active }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: w.filter = key }
    }

    component TaskRow: Rectangle {
        id: row
        property var item
        property bool showDay: false
        property bool showDate: true    // в виде недели дата не нужна — только время
        property bool compact: false    // узкий столбец
        property bool editable: false
        property bool editing: false
        readonly property int diff: w.dayDiff(item.date)
        implicitHeight: Math.max(28, titleCol.implicitHeight + 10)
        radius: 8
        color: rowHover.hovered ? Qt.rgba(w.fg.r, w.fg.g, w.fg.b, 0.06) : "transparent"

        HoverHandler { id: rowHover }

        RowLayout {
            anchors { fill: parent; leftMargin: row.compact ? 3 : 6; rightMargin: row.compact ? 3 : 6 }
            spacing: row.compact ? 5 : 8

            // чекбокс: цвет рамки = приоритет (красный срочно / жёлтый средне / зелёный не важно)
            // ЛКМ — выполнено, ПКМ — сменить приоритет
            Rectangle {
                readonly property color prio: root.prioColors[row.item.priority] || root.prioColors.low
                implicitWidth: 16; implicitHeight: 16
                radius: row.item.kind === "event" ? 4 : 8
                color: row.item.done ? root.prioColors.done : Qt.rgba(prio.r, prio.g, prio.b, 0.15)
                border.width: 2
                border.color: row.item.done ? root.prioColors.done : prio
                Text {
                    anchors.centerIn: parent
                    visible: row.item.done
                    text: "󰄬"
                    color: w.bg
                    font { family: w.fontName; pixelSize: 11 }
                }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: m => {
                        if (m.button === Qt.RightButton) {
                            var next = { low: "medium", medium: "high", high: "low" }[row.item.priority] || "medium"
                            w.run(["priority", row.item.file, String(row.item.line), row.item.raw, next])
                        } else {
                            w.run(["toggle", row.item.file, String(row.item.line), row.item.raw])
                        }
                    }
                }
            }

            // название (клик — открыть заметку в Obsidian) + откуда пункт и повтор
            Column {
                id: titleCol
                visible: !row.editing
                Layout.fillWidth: true
                spacing: 1
                Text {
                    width: parent.width
                    text: row.item.title
                    color: row.item.done ? w.dim : (titleMa.containsMouse ? w.accent : w.fg)
                    font { family: w.fontName; pixelSize: 12; strikeout: row.item.done }
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    MouseArea {
                        id: titleMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: w.openNote(row.item.file)
                    }
                }
                Text {
                    readonly property string src: row.editable ? "" : (row.item.kind === "event" ? "󰃭 Календарь" : "󰈙 " + row.item.source)
                    visible: text !== ""
                    width: parent.width
                    text: [src, row.item.recur ? "󰑖 " + row.item.recur : ""].filter(function(x) { return x }).join("  ·  ")
                    color: w.dim
                    elide: Text.ElideRight
                    font { family: w.fontName; pixelSize: 9 }
                }
            }
            TextInput {
                id: editInput
                visible: row.editing
                Layout.fillWidth: true
                color: w.fg
                font { family: w.fontName; pixelSize: 12 }
                selectByMouse: true
                clip: true
                Keys.onReturnPressed: {
                    if (text.trim() !== "" && text.trim() !== row.item.title)
                        w.run(["edit", row.item.file, String(row.item.line), row.item.raw, text.trim()])
                    row.editing = false
                }
                Keys.onEscapePressed: row.editing = false
                onActiveFocusChanged: if (!activeFocus) row.editing = false
            }

            // дата/время
            Text {
                visible: !row.editing && (row.showDate ? (row.showDay || row.item.date !== "") : row.item.time !== "")
                text: {
                    if (!row.showDate) return row.item.time
                    var s = row.item.date ? w.dayLabel(row.item.date) : ""
                    if (row.item.time) s = (row.diff === 0 ? "" : s + " ") + row.item.time
                    return s
                }
                color: row.item.done ? w.dim : (row.diff < 0 ? w.danger : (row.diff === 0 ? w.accent : w.dim))
                font { family: w.fontName; pixelSize: 10 }
            }

            // править (только дела из Дела.md)
            Text {
                visible: row.editable && rowHover.hovered && !row.editing && !row.item.done
                text: "󰏫"
                color: editMa.containsMouse ? w.accent : w.dim
                font { family: w.fontName; pixelSize: 13 }
                MouseArea {
                    id: editMa
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { row.editing = true; editInput.text = row.item.title; editInput.forceActiveFocus() }
                }
            }

            // удалить (только дела из Дела.md)
            Text {
                visible: row.editable && rowHover.hovered && !row.editing
                text: "󰅖"
                color: delMa.containsMouse ? w.danger : w.dim
                font { family: w.fontName; pixelSize: 13 }
                MouseArea {
                    id: delMa
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: w.run(["delete", row.item.file, String(row.item.line), row.item.raw])
                }
            }
        }
    }
}

