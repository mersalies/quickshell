import QtQuick
import QtQuick.Layouts

// Окно правки дела виджета «Планы»: заголовок, дата (мини-календарь), время напоминания,
// срочность, повтор, комментарий обычным текстом и подпункты с галочками.
// Сохраняет через `obsidian-tasks.py save <json>`: в markdown это строка задачи и блок под ней
// с отступом (комментарий — текстом, подпункты — `- [ ]`), как вложенный список в Obsidian.
// Enter в заголовке или Ctrl+Enter где угодно — сохранить, Esc — закрыть.
Rectangle {
    id: ed

    property var tw                      // DesktopTasks (данные, цвета, run)
    property var item: null              // пункт из списка или { isNew: true, title, date }
    readonly property bool isNew: !!item && !!item.isNew

    // --- поля ---
    property string date: ""             // ГГГГ-ММ-ДД или ""
    property string prio: "low"
    property string recur: ""            // правило Tasks: every week …
    property string customRecur: ""      // нестандартное правило из файла (показываем как есть)
    property var calMonth: new Date()

    readonly property var recurPresets: [
        { key: "", label: "нет" }, { key: "every day", label: "день" }, { key: "every weekday", label: "будни" },
        { key: "every week", label: "неделя" }, { key: "every month", label: "месяц" }, { key: "every year", label: "год" }
    ]

    implicitHeight: col.implicitHeight + 28
    height: implicitHeight
    radius: 18
    color: Qt.rgba(tw.bg.r, tw.bg.g, tw.bg.b, 0.94)
    border.width: 1
    border.color: Qt.rgba(tw.accent.r, tw.accent.g, tw.accent.b, 0.45)

    onItemChanged: load()
    function load() {
        if (!item) return
        titleIn.text = item.isNew ? (item.title || "") : (item.desc || item.title || "")
        var remindDate = item.remind ? item.remind.split(" ")[0] : ""
        date = item.isNew ? (item.date || "") : (item.due || remindDate || "")
        timeIn.text = item.isNew ? "" : (item.remind ? item.remind.split(" ")[1] : "")
        endIn.text = item.isNew ? "" : (item.end || "")
        prio = item.isNew ? "low" : (item.priority || "low")
        recur = item.isNew ? "" : (item.recurRule || "")
        var known = false
        for (var i = 0; i < recurPresets.length; i++) if (recurPresets[i].key === recur) known = true
        customRecur = known ? "" : recur
        noteIn.text = item.isNew ? "" : (item.note || "")
        subsModel.clear()
        var subs = item.isNew ? [] : (item.subs || [])
        for (var j = 0; j < subs.length; j++)
            subsModel.append({ text: subs[j].desc || subs[j].text, done: subs[j].done, raw: subs[j].raw })
        var base = date ? tw.parseIso(date) : (tw.today ? tw.parseIso(tw.today) : new Date())
        calMonth = new Date(base.getFullYear(), base.getMonth(), 1)
        Qt.callLater(function() { titleIn.forceActiveFocus(); titleIn.cursorPosition = titleIn.text.length })
    }

    function save() {
        if (titleIn.text.trim() === "") { titleIn.forceActiveFocus(); return }
        var subs = []
        for (var i = 0; i < subsModel.count; i++) {
            var s = subsModel.get(i)
            if (s.text.trim() !== "") subs.push({ text: s.text.trim(), done: s.done, raw: s.raw || "" })
        }
        var p = { title: titleIn.text.trim(), date: date, time: timeIn.text.trim(), end: endIn.text.trim(), prio: prio,
                  recur: recur, note: noteIn.text, subs: subs }
        if (!isNew) { p.file = item.file; p.line = item.line; p.raw = item.raw }
        tw.run(["save", JSON.stringify(p)])
        tw.closeEditor()
    }
    function addSub(at) {
        var i = at === undefined ? subsModel.count : at
        subsModel.insert(i, { text: "", done: false, raw: "" })
        Qt.callLater(function() { var r = subsRep.itemAt(i); if (r) r.focusInput() })
    }
    function shiftDays(n) {
        var t = tw.parseIso(tw.today)
        return tw.isoOf(new Date(t.getFullYear(), t.getMonth(), t.getDate() + n))
    }
    function pickDate(iso) {
        date = iso
        if (iso) { var d = tw.parseIso(iso); calMonth = new Date(d.getFullYear(), d.getMonth(), 1) }
    }

    // перехватываем клики, чтобы не уходили сквозь окно
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

    ListModel { id: subsModel }

    ColumnLayout {
        id: col
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 10

        // ---- шапка ----
        RowLayout {
            Layout.fillWidth: true
            Text {
                text: ed.isNew ? "󰐕  Новое дело" : "󰏫  Изменить"
                color: tw.fg
                font { family: tw.fontName; pixelSize: tw.fs(14); bold: true }
            }
            Item { Layout.fillWidth: true }
            Text {
                visible: !ed.isNew && !!ed.item && !!ed.item.file
                text: "󰈙 " + (ed.item && ed.item.source ? ed.item.source : "")
                color: srcMa.containsMouse ? tw.accent : tw.dim
                font { family: tw.fontName; pixelSize: tw.fs(10) }
                MouseArea {
                    id: srcMa
                    anchors.fill: parent; hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: tw.openItem(ed.item)
                }
            }
            Text {
                text: "󰅖"
                color: closeMa.containsMouse ? tw.danger : tw.dim
                font { family: tw.fontName; pixelSize: tw.fs(15) }
                MouseArea {
                    id: closeMa
                    anchors.fill: parent; anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: tw.closeEditor()
                }
            }
        }

        // ---- заголовок ----
        Field {
            Layout.fillWidth: true
            implicitHeight: 34
            focused: titleIn.activeFocus
            TextInput {
                id: titleIn
                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                verticalAlignment: TextInput.AlignVCenter
                color: tw.fg
                font { family: tw.fontName; pixelSize: tw.fs(13); bold: true }
                clip: true
                selectByMouse: true
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !titleIn.text
                    text: "Заголовок"
                    color: tw.dim
                    font: titleIn.font
                }
                Keys.onReturnPressed: ed.save()
                Keys.onEscapePressed: tw.closeEditor()
            }
        }

        // ---- дата ----
        Label { text: "Дата" }
        Flow {
            Layout.fillWidth: true
            spacing: 4
            Pill { label: "без даты"; on: ed.date === ""; onClicked: ed.pickDate("") }
            Pill { label: "сегодня"; on: ed.date === tw.today; onClicked: ed.pickDate(tw.today) }
            Pill { label: "завтра"; on: ed.date === ed.shiftDays(1); onClicked: ed.pickDate(ed.shiftDays(1)) }
            Pill { label: "через неделю"; on: ed.date === ed.shiftDays(7); onClicked: ed.pickDate(ed.shiftDays(7)) }
        }
        // мини-календарь
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: calCol.implicitHeight + 12
            radius: 12
            color: Qt.rgba(0, 0, 0, 0.22)
            ColumnLayout {
                id: calCol
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 6 }
                spacing: 2
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        text: "󰅁"; color: prevMa.containsMouse ? tw.accent : tw.dim
                        font { family: tw.fontName; pixelSize: tw.fs(14) }
                        MouseArea { id: prevMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: ed.calMonth = new Date(ed.calMonth.getFullYear(), ed.calMonth.getMonth() - 1, 1) }
                    }
                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: ["Январь", "Февраль", "Март", "Апрель", "Май", "Июнь", "Июль", "Август", "Сентябрь",
                               "Октябрь", "Ноябрь", "Декабрь"][ed.calMonth.getMonth()] + " " + ed.calMonth.getFullYear()
                        color: tw.fg
                        font { family: tw.fontName; pixelSize: tw.fs(11); bold: true }
                    }
                    Text {
                        text: "󰅂"; color: nextMa.containsMouse ? tw.accent : tw.dim
                        font { family: tw.fontName; pixelSize: tw.fs(14) }
                        MouseArea { id: nextMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: ed.calMonth = new Date(ed.calMonth.getFullYear(), ed.calMonth.getMonth() + 1, 1) }
                    }
                }
                Grid {
                    id: calGrid
                    Layout.fillWidth: true
                    columns: 7
                    readonly property real cell: width / 7
                    Repeater {
                        model: ["пн", "вт", "ср", "чт", "пт", "сб", "вс"]
                        Text {
                            required property var modelData
                            width: calGrid.cell; height: 18
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: modelData
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(9) }
                        }
                    }
                    Repeater {
                        model: 42
                        Rectangle {
                            required property int index
                            readonly property var d: {
                                var first = ed.calMonth
                                var lead = (first.getDay() + 6) % 7
                                return new Date(first.getFullYear(), first.getMonth(), 1 - lead + index)
                            }
                            readonly property string iso: tw.isoOf(d)
                            readonly property bool inMonth: d.getMonth() === ed.calMonth.getMonth()
                            readonly property bool sel: iso === ed.date
                            readonly property bool isToday: iso === tw.today
                            width: calGrid.cell; height: 24
                            radius: 7
                            color: sel ? tw.accent : (cellMa.containsMouse ? Qt.rgba(tw.fg.r, tw.fg.g, tw.fg.b, 0.08) : "transparent")
                            border.width: isToday && !sel ? 1 : 0
                            border.color: tw.accent
                            Text {
                                anchors.centerIn: parent
                                text: parent.d.getDate()
                                color: parent.sel ? tw.bg : (parent.inMonth ? (parent.iso < tw.today ? tw.dim : tw.fg)
                                                                            : Qt.rgba(tw.dim.r, tw.dim.g, tw.dim.b, 0.5))
                                font { family: tw.fontName; pixelSize: tw.fs(11); bold: parent.sel || parent.isToday }
                            }
                            MouseArea {
                                id: cellMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ed.pickDate(parent.sel ? "" : parent.iso)
                            }
                        }
                    }
                }
            }
        }

        // ---- время и срочность ----
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Label { text: "Время" }
            Field {
                implicitWidth: 70
                implicitHeight: 26
                focused: timeIn.activeFocus
                TextInput {
                    id: timeIn
                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                    verticalAlignment: TextInput.AlignVCenter
                    color: tw.fg
                    font { family: tw.fontName; pixelSize: tw.fs(12) }
                    maximumLength: 5
                    validator: RegularExpressionValidator { regularExpression: /^([01]?\d|2[0-3])?(:[0-5]?\d?)?$/ }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !timeIn.text
                        text: "ЧЧ:ММ"
                        color: tw.dim
                        font: timeIn.font
                    }
                    Keys.onReturnPressed: ed.save()
                    Keys.onEscapePressed: tw.closeEditor()
                }
            }
            Label { text: "до"; Layout.leftMargin: 4 }
            Field {
                implicitWidth: 70
                implicitHeight: 26
                focused: endIn.activeFocus
                TextInput {
                    id: endIn
                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                    verticalAlignment: TextInput.AlignVCenter
                    color: tw.fg
                    font { family: tw.fontName; pixelSize: tw.fs(12) }
                    maximumLength: 5
                    validator: RegularExpressionValidator { regularExpression: /^([01]?\d|2[0-3])?(:[0-5]?\d?)?$/ }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !endIn.text
                        text: "ЧЧ:ММ"
                        color: tw.dim
                        font: endIn.font
                    }
                    Keys.onReturnPressed: ed.save()
                    Keys.onEscapePressed: tw.closeEditor()
                }
            }
            Text {
                Layout.fillWidth: true
                text: endIn.text ? "дедлайн · напомню за сутки и за 2 ч" : (timeIn.text ? "напомню в это время" : "без напоминания")
                color: tw.dim
                elide: Text.ElideRight
                font { family: tw.fontName; pixelSize: tw.fs(9) }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Label { text: "Срочность"; Layout.rightMargin: 4 }
            Repeater {
                model: [{ key: "low", label: "не важно" }, { key: "medium", label: "средне" }, { key: "high", label: "срочно" }]
                Rectangle {
                    required property var modelData
                    readonly property bool on: ed.prio === modelData.key
                    readonly property color pc: root.prioColors[modelData.key]
                    implicitWidth: prioText.implicitWidth + 22
                    implicitHeight: 24
                    radius: 12
                    color: on ? Qt.rgba(pc.r, pc.g, pc.b, 0.9) : Qt.rgba(pc.r, pc.g, pc.b, 0.12)
                    border.width: 1
                    border.color: pc
                    Text {
                        id: prioText
                        anchors.centerIn: parent
                        text: modelData.label
                        color: parent.on ? tw.bg : parent.pc
                        font { family: tw.fontName; pixelSize: tw.fs(10); bold: parent.on }
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ed.prio = modelData.key }
                }
            }
        }

        // ---- повтор ----
        Label { text: "Повтор" }
        Flow {
            Layout.fillWidth: true
            spacing: 4
            Repeater {
                model: ed.recurPresets
                Pill {
                    required property var modelData
                    label: modelData.label
                    on: ed.recur === modelData.key
                    onClicked: ed.recur = modelData.key
                }
            }
            Pill {
                visible: ed.customRecur !== ""
                label: "󰑖 " + ed.customRecur
                on: ed.recur === ed.customRecur
                onClicked: ed.recur = ed.customRecur
            }
        }

        // ---- комментарий ----
        Label { text: "Комментарий" }
        Field {
            Layout.fillWidth: true
            implicitHeight: Math.max(56, noteIn.implicitHeight + 14)
            focused: noteIn.activeFocus
            TextEdit {
                id: noteIn
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 7; leftMargin: 10; rightMargin: 10 }
                color: tw.fg
                font { family: tw.fontName; pixelSize: tw.fs(12) }
                wrapMode: TextEdit.Wrap
                selectByMouse: true
                Text {
                    visible: !noteIn.text
                    width: parent.width
                    elide: Text.ElideRight
                    text: "Заметка обычным текстом, можно в несколько строк"
                    color: tw.dim
                    font: noteIn.font
                }
                Keys.onPressed: e => {
                    if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier)) { ed.save(); e.accepted = true }
                    else if (e.key === Qt.Key_Escape) { tw.closeEditor(); e.accepted = true }
                }
            }
        }

        // ---- подпункты ----
        RowLayout {
            Layout.fillWidth: true
            Label { text: "Подпункты" }
            Item { Layout.fillWidth: true }
            Text {
                text: "󰐕 подпункт"
                color: addSubMa.containsMouse ? tw.accent : tw.dim
                font { family: tw.fontName; pixelSize: tw.fs(10) }
                MouseArea { id: addSubMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ed.addSub() }
            }
        }
        Column {
            Layout.fillWidth: true
            spacing: 3
            Repeater {
                id: subsRep
                model: subsModel
                RowLayout {
                    id: subRow
                    required property int index
                    required property string text
                    required property bool done
                    function focusInput() { subIn.forceActiveFocus() }
                    width: parent ? parent.width : 0
                    spacing: 6
                    Rectangle {
                        implicitWidth: 14; implicitHeight: 14; radius: 4
                        color: subRow.done ? tw.accent : "transparent"
                        border.width: 1.5
                        border.color: subRow.done ? tw.accent : tw.dim
                        Text { anchors.centerIn: parent; visible: subRow.done; text: "󰄬"; color: tw.bg; font { family: tw.fontName; pixelSize: tw.fs(10) } }
                        MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor
                            onClicked: subsModel.setProperty(subRow.index, "done", !subRow.done) }
                    }
                    Field {
                        Layout.fillWidth: true
                        implicitHeight: 26
                        focused: subIn.activeFocus
                        TextInput {
                            id: subIn
                            anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                            verticalAlignment: TextInput.AlignVCenter
                            text: subRow.text
                            color: subRow.done ? tw.dim : tw.fg
                            font { family: tw.fontName; pixelSize: tw.fs(12); strikeout: subRow.done }
                            clip: true
                            selectByMouse: true
                            onTextEdited: subsModel.setProperty(subRow.index, "text", text)
                            Keys.onReturnPressed: e => {
                                if (e.modifiers & Qt.ControlModifier) ed.save(); else ed.addSub(subRow.index + 1)
                            }
                            Keys.onEscapePressed: tw.closeEditor()
                            Keys.onPressed: e => {
                                if (e.key === Qt.Key_Backspace && subIn.text === "") {
                                    var i = subRow.index
                                    subsModel.remove(i)
                                    Qt.callLater(function() { var r = subsRep.itemAt(Math.max(0, i - 1)); if (r) r.focusInput() })
                                    e.accepted = true
                                }
                            }
                        }
                    }
                    Text {
                        text: "󰅖"
                        color: rmMa.containsMouse ? tw.danger : tw.dim
                        font { family: tw.fontName; pixelSize: tw.fs(12) }
                        MouseArea { id: rmMa; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: subsModel.remove(subRow.index) }
                    }
                }
            }
            Text {
                visible: subsModel.count === 0
                text: "нет — нажми «󰐕 подпункт», Enter добавляет следующий"
                color: Qt.rgba(tw.dim.r, tw.dim.g, tw.dim.b, 0.7)
                font { family: tw.fontName; pixelSize: tw.fs(10) }
            }
        }

        // ---- кнопки ----
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 8
            Button {
                visible: !ed.isNew
                label: "󰆴 удалить"
                danger: true
                onClicked: {
                    tw.run(["delete", ed.item.file, String(ed.item.line), ed.item.raw])
                    tw.closeEditor()
                }
            }
            Item { Layout.fillWidth: true }
            Text {
                text: "Ctrl+Enter"
                color: Qt.rgba(tw.dim.r, tw.dim.g, tw.dim.b, 0.7)
                font { family: tw.fontName; pixelSize: tw.fs(9) }
            }
            Button { label: "отмена"; onClicked: tw.closeEditor() }
            Button { label: "сохранить"; primary: true; onClicked: ed.save() }
        }
    }

    // ---------- компоненты ----------
    component Label: Text {
        color: ed.tw.dim
        font { family: ed.tw.fontName; pixelSize: ed.tw.fs(10); bold: true; capitalization: Font.AllUppercase; letterSpacing: 0.5 }
    }

    component Field: Rectangle {
        property bool focused: false
        radius: 9
        color: Qt.rgba(0, 0, 0, 0.25)
        border.width: 1
        border.color: focused ? ed.tw.accent : Qt.rgba(ed.tw.fg.r, ed.tw.fg.g, ed.tw.fg.b, 0.06)
    }

    component Pill: Rectangle {
        property string label
        property bool on: false
        signal clicked()
        implicitWidth: pillText.implicitWidth + 16
        implicitHeight: 22
        radius: 11
        color: on ? ed.tw.accent : (pillMa.containsMouse ? Qt.rgba(ed.tw.fg.r, ed.tw.fg.g, ed.tw.fg.b, 0.1) : Qt.rgba(0, 0, 0, 0.25))
        Text {
            id: pillText
            anchors.centerIn: parent
            text: label
            color: on ? ed.tw.bg : ed.tw.fg
            font { family: ed.tw.fontName; pixelSize: ed.tw.fs(10); bold: on }
        }
        MouseArea { id: pillMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: parent.clicked() }
    }

    component Button: Rectangle {
        property string label
        property bool primary: false
        property bool danger: false
        signal clicked()
        implicitWidth: btnText.implicitWidth + 22
        implicitHeight: 28
        radius: 14
        color: primary ? (btnMa.containsMouse ? Qt.lighter(ed.tw.accent, 1.15) : ed.tw.accent)
                       : (btnMa.containsMouse ? Qt.rgba(ed.tw.fg.r, ed.tw.fg.g, ed.tw.fg.b, 0.12) : Qt.rgba(0, 0, 0, 0.25))
        Text {
            id: btnText
            anchors.centerIn: parent
            text: label
            color: primary ? ed.tw.bg : (danger ? ed.tw.danger : ed.tw.fg)
            font { family: ed.tw.fontName; pixelSize: ed.tw.fs(11); bold: primary }
        }
        MouseArea { id: btnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: parent.clicked() }
    }
}
