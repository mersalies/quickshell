import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts

// Одна карточка виджета «Планы» (данные и настройки — в DesktopTasks.qml, он же tw).
// Живёт на слое Bottom (под окнами, как обои), перетаскивается за шапку.
// Окно прозрачное на весь экран, ввод принимает только карточка и окно редактора (mask),
// поэтому при перетаскивании двигается карточка внутри окна, а не само окно (без рывков).
// ПКМ по шапке — на другой монитор, двойной клик — свернуть, 󰒓 — настройки карточки.
PanelWindow {
    id: cw

    required property var tw
    required property string key        // main | plans | todos
    property string title: "Планы"
    property bool showPlans: true       // фильтры, неделя, дедлайны
    property bool showTodos: true       // «Дела и напоминания» и поле ввода
    property bool active: true

    readonly property var c: tw.conf(key)
    // позиция: берём из настроек, пока карточку не тащат (присваивание не рвёт связь с настройками)
    property real posX: 0
    property real posY: 0
    property bool dragging: false
    function syncPos() { if (!dragging) { posX = c.x; posY = c.y; Qt.callLater(clampPos) } }
    onCChanged: syncPos()
    Component.onCompleted: syncPos()
    readonly property bool collapsed: c.collapsed
    property bool settingsOpen: false
    readonly property bool weekMode: showPlans && tw.filter === "week" && !collapsed
    readonly property bool editorHere: tw.editorItem !== null && tw.editorCard === key

    readonly property int autoWidth: weekMode && tw.weekLayout === "columns" ? 920 : 380
    // размер мышью: пока тянешь за край — liveW/liveH, при отпускании сохраняется в настройки
    property bool resizing: false
    property real liveW: 0
    property real liveH: 0
    readonly property int minW: 300
    readonly property int minH: 140
    readonly property int cardWidth: resizing && liveW > 0 ? liveW : c.width > 0 ? c.width : autoWidth
    onCardWidthChanged: if (!resizing) Qt.callLater(clampPos)

    // через строку: экран переназначается только когда имя реально сменилось
    // (иначе каждая запись настроек дёргала бы setScreen)
    readonly property string screenName: c.screen
    screen: {
        var list = Quickshell.screens
        for (var i = 0; i < list.length; i++) if (list[i].name === screenName) return list[i]
        return list.length ? list[0] : null
    }
    visible: active && tw.shown && tw.loaded && !tw.remapping
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-desktop-tasks"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    mask: Region {
        item: card
        Region { item: cw.editorHere ? editor : null }
    }

    function savePos() {
        tw.saveCard(key, { x: Math.round(posX), y: Math.round(posY), screen: screen ? screen.name : "" })
    }
    function clampPos() {
        // по размеру экрана, а не окна: окно поначалу бывает меньше и «съедало» сохранённые координаты
        if (!screen || screen.width <= 0 || screen.height <= 0) return
        posX = Math.max(0, Math.min(posX, screen.width - cardWidth))
        posY = Math.max(0, Math.min(posY, screen.height - Math.min(card.height, 120)))
    }
    function setCollapsed(v) { tw.saveCard(key, { collapsed: v }) }

    Connections {
        target: cw.tw
        function onDayPicked() { if (cw.showTodos && cw.active) addInput.forceActiveFocus() }
    }

    // ---------- карточка ----------
    Rectangle {
        id: card
        x: Math.round(cw.posX)
        y: Math.round(cw.posY)
        width: cw.cardWidth
        // высота: своя из настроек или по содержимому (не выше 85% экрана)
        readonly property real natural: content.implicitHeight + 24
        height: cw.collapsed ? natural
              : cw.resizing && cw.liveH > 0 ? cw.liveH
              : cw.c.height > 0 ? cw.c.height
              : Math.min(natural, cw.height > 0 ? cw.height * 0.85 : natural)
        radius: 18
        color: Qt.rgba(tw.bg.r, tw.bg.g, tw.bg.b, cw.c.opacity)
        border.width: 1
        border.color: Qt.rgba(tw.fg.r, tw.fg.g, tw.fg.b, 0.08)
        clip: true

        ColumnLayout {
            id: content
            anchors { fill: parent; margins: 12 }
            spacing: 10

            // ---- шапка (за неё таскаем) ----
            Item {
                Layout.fillWidth: true
                implicitHeight: 30

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    // координаты в системе окна (= экрана), не зависят от сдвига карточки
                    property point start
                    property real startX: 0
                    property real startY: 0
                    property bool moved: false
                    onPressed: m => {
                        cw.dragging = true
                        start = mapToItem(null, m.x, m.y)
                        startX = cw.posX; startY = cw.posY
                        moved = false
                    }
                    onPositionChanged: m => {
                        if (!(m.buttons & Qt.LeftButton)) return
                        var p = mapToItem(null, m.x, m.y)
                        var dx = p.x - start.x, dy = p.y - start.y
                        if (!moved && Math.abs(dx) + Math.abs(dy) < 3) return
                        moved = true
                        cw.posX = startX + dx
                        cw.posY = startY + dy
                        cw.clampPos()
                    }
                    onReleased: m => { if (moved) cw.savePos(); cw.dragging = false }
                    onCanceled: cw.dragging = false
                    onClicked: m => {
                        if (m.button !== Qt.RightButton) return
                        var list = Quickshell.screens
                        if (list.length < 2) return
                        var i = 0
                        for (; i < list.length; i++) if (list[i] === cw.screen) break
                        tw.saveCard(cw.key, { screen: list[(i + 1) % list.length].name })
                        Qt.callLater(function() { cw.clampPos(); cw.savePos() })
                    }
                    onDoubleClicked: cw.setCollapsed(!cw.collapsed)
                }

                RowLayout {
                    anchors.fill: parent
                    spacing: 8
                    Text {
                        text: cw.showPlans ? "󰃭" : "󰄲"
                        color: tw.accent
                        font { family: tw.fontName; pixelSize: tw.fs(18) }
                    }
                    ColumnLayout {
                        spacing: 0
                        Text {
                            text: cw.title
                            color: tw.fg
                            font { family: tw.fontName; pixelSize: tw.fs(14); bold: true }
                        }
                        Text {
                            visible: tw.today !== ""
                            text: tw.today ? (tw.wdays[tw.parseIso(tw.today).getDay()] + ", "
                                  + tw.parseIso(tw.today).getDate() + " " + tw.months[tw.parseIso(tw.today).getMonth()]) : ""
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(10) }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        visible: cw.collapsed
                        text: cw.showPlans ? (tw.count("today") > 0 ? tw.count("today") + " на сегодня" : "")
                                           : (tw.openTodos > 0 ? tw.openTodos + " дел" : "")
                        color: tw.accent
                        font { family: tw.fontName; pixelSize: tw.fs(11) }
                    }
                    IconBtn { visible: cw.showTodos; icon: "󰐕"; tip: "Новое дело"; onClicked: tw.newItem(cw.key, "") }
                    IconBtn { icon: "󰠮"; tip: "Сегодняшний дневник"; onClicked: Quickshell.execDetached(["python3", tw.script, "daily"]) }
                    IconBtn { icon: "󰑐"; tip: "Обновить"; onClicked: tw.refresh() }
                    IconBtn {
                        icon: "󰒓"; tip: "Настройки карточки"
                        color: cw.settingsOpen ? tw.accent : (hovered ? tw.accent : tw.dim)
                        onClicked: cw.settingsOpen = !cw.settingsOpen
                    }
                    IconBtn {
                        icon: cw.collapsed ? "󰅀" : "󰅃"
                        onClicked: cw.setCollapsed(!cw.collapsed)
                    }
                }
            }

            // ---- настройки карточки ----
            Rectangle {
                visible: cw.settingsOpen
                Layout.fillWidth: true
                implicitHeight: settingsCol.implicitHeight + 20
                radius: 12
                color: Qt.rgba(0, 0, 0, 0.25)
                ColumnLayout {
                    id: settingsCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                    spacing: 8
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 64
                            text: "Размер"
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(11) }
                        }
                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: (cw.c.width > 0 ? cw.c.width : "авто") + " × " + (cw.c.height > 0 ? cw.c.height : "авто")
                                  + "  ·  тяни за край карточки"
                            color: tw.fg
                            font { family: tw.fontName; pixelSize: tw.fs(10) }
                        }
                        IconBtn {
                            icon: "󰑓"; tip: "Размер по содержимому"
                            opacity: cw.c.width === 0 && cw.c.height === 0 ? 0.3 : 1
                            font.pixelSize: tw.fs(13)
                            onClicked: tw.saveCard(cw.key, { width: 0, height: 0 })
                        }
                    }
                    SettingSlider {
                        label: "Фон"; from: 0; to: 1; step: 0.01
                        value: cw.c.opacity
                        showReset: false
                        valueText: Math.round(value * 100) + "%"
                        onCommitted: v => tw.saveCard(cw.key, { opacity: Math.round(v * 100) / 100 })
                    }
                    SettingSlider {
                        label: "Текст"; from: 0.8; to: 1.6; step: 0.05
                        value: tw.fontScale
                        showReset: false
                        valueText: Math.round(value * 100) + "%"
                        onCommitted: v => tw.setFontScale(v)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            Layout.preferredWidth: 64
                            text: "Вид"
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(11) }
                        }
                        Segmented {
                            options: [{ key: "one", label: "одна карточка" }, { key: "split", label: "󰕰 отдельные" }]
                            current: tw.split ? "split" : "one"
                            onPicked: k => tw.setSplit(k === "split")
                        }
                        Item { Layout.fillWidth: true }
                    }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: tw.split ? "«Планы» и «Дела» — отдельные карточки: двигай и настраивай каждую."
                                       : "Разделить на «Планы» (дедлайны, неделя) и «Дела» с заметками."
                        color: tw.dim
                        font { family: tw.fontName; pixelSize: tw.fs(10) }
                    }
                }
            }

            // ---- фильтры ----
            RowLayout {
                visible: cw.showPlans && !cw.collapsed
                Layout.fillWidth: true
                spacing: 4
                Chip { key: "overdue"; label: "Просрочка"; visible: tw.count("overdue") > 0; warn: true }
                Chip { key: "today"; label: "Сегодня" }
                Chip { key: "tomorrow"; label: "Завтра" }
                Chip { key: "week"; label: "Неделя" }
                Item { Layout.fillWidth: true }
            }

            // ---- неделя: навигация и выбор вида ----
            RowLayout {
                visible: cw.weekMode
                Layout.fillWidth: true
                spacing: 6
                IconBtn { icon: "󰅁"; onClicked: tw.weekOffset-- }
                Text {
                    text: tw.weekTitle
                    color: tw.weekOffset === 0 ? tw.fg : tw.accent
                    font { family: tw.fontName; pixelSize: tw.fs(12); bold: true }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tw.weekOffset = 0 }
                }
                IconBtn { icon: "󰅂"; onClicked: tw.weekOffset++ }
                Item { Layout.fillWidth: true }
                Segmented {
                    options: [{ key: "rows", label: "󰕮 строки" }, { key: "columns", label: "󰕭 столбцы" }]
                    current: tw.weekLayout
                    onPicked: k => tw.setWeekLayout(k)
                }
            }

            // ---- прокручиваемое содержимое ----
            Flickable {
                id: body
                visible: !cw.collapsed
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 40
                implicitHeight: bodyCol.implicitHeight
                contentHeight: bodyCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: bodyCol
                    width: body.width
                    spacing: 8

                    // неделя строками: дни друг под другом
                    Column {
                        visible: cw.weekMode && tw.weekLayout === "rows"
                        width: parent.width
                        spacing: 6
                        Repeater {
                            model: cw.weekMode && tw.weekLayout === "rows" ? tw.weekDays : []
                            Column {
                                id: dayBlock
                                required property var modelData
                                width: bodyCol.width
                                spacing: 1
                                WeekDayHead {
                                    tw: cw.tw; width: parent.width; day: dayBlock.modelData
                                    selected: tw.pickedDay === dayBlock.modelData.iso
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: tw.pickDay(dayBlock.modelData.iso)
                                    }
                                }
                                Text {
                                    visible: dayBlock.modelData.items.length === 0
                                    leftPadding: 8
                                    text: "—"
                                    color: Qt.rgba(tw.dim.r, tw.dim.g, tw.dim.b, 0.6)
                                    font { family: tw.fontName; pixelSize: tw.fs(11) }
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

                    // неделя столбцами: дни в ряд
                    Row {
                        id: weekCols
                        visible: cw.weekMode && tw.weekLayout === "columns"
                        width: parent.width
                        spacing: 6
                        Repeater {
                            model: cw.weekMode && tw.weekLayout === "columns" ? tw.weekDays : []
                            Rectangle {
                                id: dayCol
                                required property var modelData
                                readonly property bool isToday: modelData.iso === tw.today
                                readonly property bool picked: tw.pickedDay === modelData.iso
                                width: (weekCols.width - weekCols.spacing * (tw.weekDays.length - 1)) / tw.weekDays.length
                                // все дни одной высоты — по самому заполненному
                                height: Math.max(colInner.implicitHeight + 10, 90, 34 + tw.weekMaxItems * 40)
                                radius: 10
                                color: isToday ? Qt.rgba(tw.accent.r, tw.accent.g, tw.accent.b, 0.10) : Qt.rgba(0, 0, 0, 0.18)
                                border.width: picked ? 2 : (isToday ? 1 : 0)
                                border.color: picked ? tw.accent : Qt.rgba(tw.accent.r, tw.accent.g, tw.accent.b, 0.5)
                                // клик по свободному месту столбца — выбрать день для нового дела
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: tw.pickDay(dayCol.modelData.iso)
                                }
                                Column {
                                    id: colInner
                                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 5 }
                                    spacing: 1
                                    WeekDayHead { tw: cw.tw; width: parent.width; day: dayCol.modelData }
                                    Text {
                                        visible: dayCol.modelData.items.length === 0
                                        width: parent.width
                                        topPadding: 6
                                        horizontalAlignment: Text.AlignHCenter
                                        text: dayCol.picked ? "день выбран" : "свободно"
                                        color: Qt.rgba(tw.dim.r, tw.dim.g, tw.dim.b, 0.6)
                                        font { family: tw.fontName; pixelSize: tw.fs(10) }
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

                    // дедлайны (сегодня / завтра / просрочка)
                    Column {
                        visible: cw.showPlans && !cw.weekMode
                        width: parent.width
                        spacing: 2
                        Text {
                            visible: tw.visibleDeadlines.length === 0
                            width: parent.width
                            topPadding: 6; bottomPadding: 6
                            horizontalAlignment: Text.AlignHCenter
                            text: "На эти дни ничего нет"
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(12) }
                        }
                        Repeater {
                            model: cw.showPlans && !cw.weekMode ? tw.visibleDeadlines : []
                            delegate: TaskRow {
                                required property var modelData
                                width: bodyCol.width
                                item: modelData
                                showDay: true
                            }
                        }
                    }

                    Rectangle {
                        visible: cw.showPlans && cw.showTodos
                        width: parent.width
                        height: 1
                        color: Qt.rgba(tw.fg.r, tw.fg.g, tw.fg.b, 0.08)
                    }

                    // дела и напоминания
                    Item {
                        visible: cw.showTodos
                        width: parent.width
                        height: 18
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰄲  Дела и напоминания"
                            color: tw.fg
                            font { family: tw.fontName; pixelSize: tw.fs(12); bold: true }
                        }
                        Text {
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            text: tw.openTodos
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(11) }
                        }
                    }
                    Column {
                        visible: cw.showTodos
                        width: parent.width
                        spacing: 2
                        Text {
                            visible: tw.todos.length === 0
                            width: parent.width
                            topPadding: 4; bottomPadding: 4
                            horizontalAlignment: Text.AlignHCenter
                            text: "Пусто, добавь первое дело ниже"
                            color: tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(12) }
                        }
                        Repeater {
                            model: cw.showTodos ? tw.todos : []
                            delegate: TaskRow {
                                required property var modelData
                                width: bodyCol.width
                                item: modelData
                                editable: true
                            }
                        }
                    }
                }
            }

            // ---- быстрое добавление ----
            Rectangle {
                visible: cw.showTodos && !cw.collapsed
                Layout.fillWidth: true
                implicitHeight: 34
                radius: 10
                color: Qt.rgba(0, 0, 0, 0.25)
                border.width: 1
                border.color: addInput.activeFocus ? tw.accent : "transparent"

                RowLayout {
                    anchors { fill: parent; leftMargin: 10; rightMargin: 6 }
                    spacing: 6
                    Text { text: "󰐕"; color: tw.accent; font { family: tw.fontName; pixelSize: tw.fs(14) } }
                    // выбранный день (клик по дню в неделе); ✕ — снять
                    Rectangle {
                        visible: tw.pickedDay !== ""
                        implicitWidth: pickText.implicitWidth + 12
                        implicitHeight: 20
                        radius: 10
                        color: tw.accent
                        Text {
                            id: pickText
                            anchors.centerIn: parent
                            text: tw.pickedDay ? tw.shortDay(tw.pickedDay) + "  ✕" : ""
                            color: tw.bg
                            font { family: tw.fontName; pixelSize: tw.fs(10); bold: true }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tw.pickedDay = "" }
                    }
                    TextInput {
                        id: addInput
                        Layout.fillWidth: true
                        color: tw.fg
                        font { family: tw.fontName; pixelSize: tw.fs(12) }
                        clip: true
                        selectByMouse: true
                        Text {
                            visible: !addInput.text
                            text: tw.pickedDay ? "Что сделать в этот день…  @18:30  !1"
                                               : "Новое дело…  @завтра 18:30  !1  ~неделя"
                            color: tw.dim
                            font: addInput.font
                        }
                        Keys.onReturnPressed: {
                            if (text.trim() === "") return
                            // день из выбора, если в тексте нет своей @даты
                            tw.run(tw.pickedDay ? ["add", text.trim(), tw.pickedDay] : ["add", text.trim()])
                            text = ""
                        }
                        Keys.onEscapePressed: { text = ""; tw.pickedDay = ""; focus = false }
                    }
                    // открыть окно с датой, срочностью, повтором, комментарием и подпунктами
                    Rectangle {
                        implicitWidth: moreText.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: moreMa.containsMouse ? tw.accent : Qt.rgba(tw.fg.r, tw.fg.g, tw.fg.b, 0.08)
                        Text {
                            id: moreText
                            anchors.centerIn: parent
                            text: "󰏫 подробно"
                            color: moreMa.containsMouse ? tw.bg : tw.dim
                            font { family: tw.fontName; pixelSize: tw.fs(10) }
                        }
                        MouseArea {
                            id: moreMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { tw.newItem(cw.key, addInput.text.trim()); addInput.text = "" }
                        }
                    }
                }
            }

            Text {
                visible: tw.errorText !== "" && !cw.collapsed
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "󰀦 " + tw.errorText
                color: tw.danger
                font { family: tw.fontName; pixelSize: tw.fs(11) }
            }
        }

        // ---- размер мышью: края и нижние углы; двойной клик по краю — снова «авто» ----
        HoverHandler { id: cardHover }
        Item {
            // уголок-подсказка из точек, виден при наведении на карточку
            anchors { right: parent.right; bottom: parent.bottom; margins: 6 }
            width: 11; height: 11
            visible: !cw.collapsed
            opacity: cw.resizing ? 0.9 : cardHover.hovered ? 0.5 : 0
            Behavior on opacity { NumberAnimation { duration: 150 } }
            Repeater {
                model: [[8, 0], [4, 4], [8, 4], [0, 8], [4, 8], [8, 8]]
                Rectangle {
                    x: modelData[0]; y: modelData[1]
                    width: 2.5; height: 2.5; radius: 1.25
                    color: cw.resizing ? tw.accent : tw.fg
                }
            }
        }
        ResizeGrip {
            growR: true; width: 7; cursorShape: Qt.SizeHorCursor
            anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: 18; anchors.bottomMargin: 18
        }
        ResizeGrip {
            growL: true; width: 7; cursorShape: Qt.SizeHorCursor
            anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
            anchors.topMargin: 18; anchors.bottomMargin: 18
        }
        ResizeGrip {
            growB: true; height: 7; enabled: !cw.collapsed; cursorShape: Qt.SizeVerCursor
            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
            anchors.leftMargin: 18; anchors.rightMargin: 18
        }
        ResizeGrip {
            growR: true; growB: true; width: 18; height: 18; enabled: !cw.collapsed; cursorShape: Qt.SizeFDiagCursor
            anchors.right: parent.right; anchors.bottom: parent.bottom
        }
        ResizeGrip {
            growL: true; growB: true; width: 18; height: 18; enabled: !cw.collapsed; cursorShape: Qt.SizeBDiagCursor
            anchors.left: parent.left; anchors.bottom: parent.bottom
        }
    }

    // ---------- окно редактора: рядом с карточкой, где есть место ----------
    TaskEditor {
        id: editor
        tw: cw.tw
        visible: cw.editorHere
        item: cw.editorHere ? tw.editorItem : null
        width: 380
        x: {
            var right = card.x + card.width + 12
            if (right + width <= cw.width) return right
            var left = card.x - width - 12
            if (left >= 0) return left
            return Math.max(0, Math.min(card.x + 20, cw.width - width))
        }
        y: Math.max(8, Math.min(card.y, cw.height - height - 8))
    }

    // ---------- компоненты ----------
    component IconBtn: Text {
        property string icon
        property string tip
        readonly property bool hovered: ma.containsMouse
        signal clicked()
        text: icon
        color: ma.containsMouse ? cw.tw.accent : cw.tw.dim
        font { family: cw.tw.fontName; pixelSize: cw.tw.fs(15) }
        MouseArea {
            id: ma
            anchors.fill: parent
            anchors.margins: -4
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }

    // тянешь за край — размер меняется сразу, сохраняется при отпускании
    component ResizeGrip: MouseArea {
        property bool growL: false
        property bool growR: false
        property bool growB: false
        property point start
        property real sx: 0
        property real sw: 0
        property real sh: 0
        property bool moved: false
        hoverEnabled: true
        preventStealing: true
        onPressed: m => {
            start = mapToItem(null, m.x, m.y)
            sx = cw.posX; sw = card.width; sh = card.height
            cw.liveW = sw; cw.liveH = sh
            moved = false
            cw.dragging = true
            cw.resizing = true
        }
        onPositionChanged: m => {
            if (!pressed) return
            var p = mapToItem(null, m.x, m.y)
            var dx = p.x - start.x, dy = p.y - start.y
            if (!moved && Math.abs(dx) + Math.abs(dy) < 3) return
            moved = true
            var W = cw.screen ? cw.screen.width : cw.width
            var H = cw.screen ? cw.screen.height : cw.height
            if (growR) cw.liveW = Math.max(cw.minW, Math.min(sw + dx, W - sx))
            if (growL) {
                var nw = Math.max(cw.minW, Math.min(sw - dx, sx + sw))
                cw.posX = sx + sw - nw
                cw.liveW = nw
            }
            if (growB) cw.liveH = Math.max(cw.minH, Math.min(sh + dy, H - cw.posY))
        }
        onReleased: {
            if (moved) {
                var patch = {}
                if (growL || growR) patch.width = Math.round(cw.liveW)
                if (growL) patch.x = Math.round(cw.posX)
                if (growB) patch.height = Math.round(cw.liveH)
                cw.tw.saveCard(cw.key, patch)
            }
            cw.resizing = false
            cw.dragging = false
        }
        onCanceled: { cw.resizing = false; cw.dragging = false; cw.syncPos() }
        onDoubleClicked: {
            var patch = {}
            if (growL || growR) patch.width = 0
            if (growB) patch.height = 0
            cw.tw.saveCard(cw.key, patch)
        }
    }

    component Chip: Rectangle {
        property string key
        property string label
        property bool warn: false
        readonly property bool active: cw.tw.filter === key
        readonly property int n: key === "week" ? cw.tw.weekOpen : cw.tw.count(key)
        implicitWidth: chipText.implicitWidth + 14
        implicitHeight: 24
        radius: 12
        color: active ? (warn ? cw.tw.danger : cw.tw.accent) : Qt.rgba(0, 0, 0, 0.25)
        Text {
            id: chipText
            anchors.centerIn: parent
            text: label + (n > 0 ? " " + n : "")
            color: active ? cw.tw.bg : (warn ? cw.tw.danger : cw.tw.fg)
            font { family: cw.tw.fontName; pixelSize: cw.tw.fs(11); bold: active }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: cw.tw.filter = key }
    }

    component Segmented: Rectangle {
        property var options: []
        property string current
        signal picked(string k)
        implicitWidth: segRow.implicitWidth + 4
        implicitHeight: 22
        radius: 11
        color: Qt.rgba(0, 0, 0, 0.25)
        Row {
            id: segRow
            anchors.centerIn: parent
            Repeater {
                model: options
                Rectangle {
                    required property var modelData
                    readonly property bool on: current === modelData.key
                    width: segText.implicitWidth + 14
                    height: 18
                    radius: 9
                    color: on ? cw.tw.accent : "transparent"
                    Text {
                        id: segText
                        anchors.centerIn: parent
                        text: modelData.label
                        color: parent.on ? cw.tw.bg : cw.tw.dim
                        font { family: cw.tw.fontName; pixelSize: cw.tw.fs(10); bold: parent.on }
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: picked(modelData.key) }
                }
            }
        }
    }

    // ползунок настройки: тянешь — меняется сразу, сохраняется при отпускании; ↺ — вернуть «авто»
    component SettingSlider: RowLayout {
        id: ss
        property string label
        property real from: 0
        property real to: 1
        property real step: 1
        property real value: 0
        property bool isAuto: false
        property bool showReset: true
        property string valueText
        property real live: value
        property bool dragging: false
        signal committed(real v)
        signal reset()
        onValueChanged: if (!dragging) live = value
        Layout.fillWidth: true
        spacing: 8
        Text {
            Layout.preferredWidth: 64
            text: ss.label
            color: cw.tw.dim
            font { family: cw.tw.fontName; pixelSize: cw.tw.fs(11) }
        }
        Item {
            id: track
            Layout.fillWidth: true
            implicitHeight: 18
            readonly property real frac: Math.max(0, Math.min(1, (ss.live - ss.from) / (ss.to - ss.from)))
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width; height: 4; radius: 2
                color: Qt.rgba(cw.tw.fg.r, cw.tw.fg.g, cw.tw.fg.b, 0.12)
                Rectangle { width: parent.width * track.frac; height: parent.height; radius: 2; color: ss.isAuto && !ss.dragging ? cw.tw.dim : cw.tw.accent }
            }
            Rectangle {
                x: track.frac * (track.width - width)
                anchors.verticalCenter: parent.verticalCenter
                width: 14; height: 14; radius: 7
                color: ss.isAuto && !ss.dragging ? cw.tw.dim : cw.tw.accent
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -4
                cursorShape: Qt.PointingHandCursor
                function at(mx) {
                    var f = Math.max(0, Math.min(1, mx / track.width))
                    var v = ss.from + f * (ss.to - ss.from)
                    return Math.round(v / ss.step) * ss.step
                }
                onPressed: m => { ss.dragging = true; ss.live = at(m.x) }
                onPositionChanged: m => { if (pressed) ss.live = at(m.x) }
                onReleased: { ss.committed(ss.live); ss.dragging = false }
            }
        }
        Text {
            Layout.preferredWidth: 52
            horizontalAlignment: Text.AlignRight
            text: ss.dragging ? (ss.to <= 1 ? Math.round(ss.live * 100) + "%" : Math.round(ss.live) + " px") : ss.valueText
            color: cw.tw.fg
            font { family: cw.tw.fontName; pixelSize: cw.tw.fs(10) }
        }
        Text {
            visible: ss.showReset
            opacity: ss.isAuto ? 0.3 : 1
            text: "󰑓"
            color: resetMa.containsMouse ? cw.tw.accent : cw.tw.dim
            font { family: cw.tw.fontName; pixelSize: cw.tw.fs(13) }
            MouseArea {
                id: resetMa
                anchors.fill: parent; anchors.margins: -3
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ss.reset()
            }
        }
    }

    component TaskRow: Rectangle {
        id: row
        property var item
        property bool showDay: false
        property bool showDate: true    // в виде недели дата не нужна — только время
        property bool compact: false    // узкий столбец
        property bool editable: false   // дела из Дела.md: можно удалить
        readonly property int diff: cw.tw.dayDiff(item.date)
        readonly property var subs: item.subs || []
        readonly property string note: item.note || ""
        readonly property bool hasBody: subs.length > 0 || note !== ""
        readonly property bool open: hasBody && !!cw.tw.expanded[cw.tw.itemKey(item)]
        readonly property int subsDone: { var n = 0; for (var i = 0; i < subs.length; i++) if (subs[i].done) n++; return n }
        implicitHeight: mainRow.implicitHeight + (open ? bodyBox.implicitHeight + 4 : 0)
        radius: 8
        readonly property bool important: item.priority === "high" && !item.done
        color: rowHover.hovered ? Qt.rgba(cw.tw.fg.r, cw.tw.fg.g, cw.tw.fg.b, 0.08)
               : (important ? Qt.rgba(root.prioColors.high.r, root.prioColors.high.g, root.prioColors.high.b, 0.13) : "transparent")

        HoverHandler { id: rowHover }

        // полоска слева у срочных дел
        Rectangle {
            visible: row.important
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom; topMargin: 4; bottomMargin: 4 }
            width: 3; radius: 2
            color: root.prioColors.high
        }

        RowLayout {
            id: mainRow
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: row.compact ? 3 : 6; rightMargin: row.compact ? 3 : 6 }
            implicitHeight: Math.max(28, titleCol.implicitHeight + 10)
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
                    color: cw.tw.bg
                    font { family: cw.tw.fontName; pixelSize: cw.tw.fs(11) }
                }
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: m => {
                        if (m.button === Qt.RightButton) {
                            var next = { low: "medium", medium: "high", high: "low" }[row.item.priority] || "medium"
                            cw.tw.run(["priority", row.item.file, String(row.item.line), row.item.raw, next])
                        } else {
                            cw.tw.run(["toggle", row.item.file, String(row.item.line), row.item.raw])
                        }
                    }
                }
            }

            // название (клик — открыть заметку в Obsidian / задание LMS на сайте) + откуда, повтор, подпункты
            Column {
                id: titleCol
                Layout.fillWidth: true
                spacing: 1
                Text {
                    width: parent.width
                    text: row.item.title
                    color: row.item.done ? cw.tw.dim : (titleMa.containsMouse ? cw.tw.accent : cw.tw.fg)
                    font { family: cw.tw.fontName; pixelSize: cw.tw.fs(12); bold: row.important; strikeout: row.item.done }
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    MouseArea {
                        id: titleMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: row.hasBody ? cw.tw.toggleExpanded(row.item) : cw.tw.openItem(row.item)
                    }
                }
                Text {
                    readonly property string src: row.editable ? "" : (row.item.kind === "event" ? "󰃭 Календарь" : "󰈙 " + row.item.source)
                    visible: text !== ""
                    width: parent.width
                    text: [src,
                           row.item.recur ? "󰑖 " + row.item.recur : "",
                           row.subs.length ? "󰄲 " + row.subsDone + "/" + row.subs.length : "",
                           row.note ? "󰆈" : ""].filter(function(x) { return x }).join("  ·  ")
                    color: cw.tw.dim
                    elide: Text.ElideRight
                    font { family: cw.tw.fontName; pixelSize: cw.tw.fs(9) }
                }
            }

            // раскрыть комментарий и подпункты
            Text {
                visible: row.hasBody && !row.compact
                text: row.open ? "󰅃" : "󰅀"
                color: expMa.containsMouse ? cw.tw.accent : cw.tw.dim
                font { family: cw.tw.fontName; pixelSize: cw.tw.fs(12) }
                MouseArea {
                    id: expMa
                    anchors.fill: parent; anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cw.tw.toggleExpanded(row.item)
                }
            }

            // дата/время
            Text {
                visible: row.showDate ? (row.showDay || row.item.date !== "") : row.item.time !== ""
                text: {
                    if (!row.showDate) return row.item.time
                    var s = row.item.date ? cw.tw.dayLabel(row.item.date) : ""
                    if (row.item.time) s = (row.diff === 0 ? "" : s + " ") + row.item.time
                    return s
                }
                color: row.item.done ? cw.tw.dim : (row.diff < 0 ? cw.tw.danger : (row.diff === 0 ? cw.tw.accent : cw.tw.dim))
                font { family: cw.tw.fontName; pixelSize: cw.tw.fs(10) }
            }

            // править в окне (любая задача, не событие календаря)
            Text {
                visible: row.item.kind === "task" && rowHover.hovered && !row.compact
                text: "󰏫"
                color: editMa.containsMouse ? cw.tw.accent : cw.tw.dim
                font { family: cw.tw.fontName; pixelSize: cw.tw.fs(13) }
                MouseArea {
                    id: editMa
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cw.tw.openEditor(row.item, cw.key)
                }
            }

            // удалить (только дела из Дела.md)
            Text {
                visible: row.editable && rowHover.hovered
                text: "󰅖"
                color: delMa.containsMouse ? cw.tw.danger : cw.tw.dim
                font { family: cw.tw.fontName; pixelSize: cw.tw.fs(13) }
                MouseArea {
                    id: delMa
                    anchors.fill: parent
                    anchors.margins: -3
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cw.tw.run(["delete", row.item.file, String(row.item.line), row.item.raw])
                }
            }
        }

        // комментарий и подпункты (раскрываются по клику на название или 󰅀)
        Column {
            id: bodyBox
            visible: row.open
            anchors { left: parent.left; right: parent.right; top: mainRow.bottom; leftMargin: 30; rightMargin: 8 }
            spacing: 2
            Text {
                visible: row.note !== ""
                width: parent.width
                text: row.note
                wrapMode: Text.Wrap
                color: cw.tw.dim
                font { family: cw.tw.fontName; pixelSize: cw.tw.fs(11) }
            }
            Repeater {
                model: row.open ? row.subs : []
                Row {
                    required property var modelData
                    spacing: 6
                    width: bodyBox.width
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 12; height: 12; radius: 3
                        color: modelData.done ? cw.tw.dim : "transparent"
                        border.width: 1.5
                        border.color: modelData.done ? cw.tw.dim : cw.tw.fg
                        Text {
                            anchors.centerIn: parent
                            visible: modelData.done
                            text: "󰄬"; color: cw.tw.bg
                            font { family: cw.tw.fontName; pixelSize: cw.tw.fs(9) }
                        }
                        MouseArea {
                            anchors.fill: parent; anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: cw.tw.run(["toggle", row.item.file, String(modelData.line), modelData.raw])
                        }
                    }
                    Text {
                        width: parent.width - 18
                        text: modelData.text
                        wrapMode: Text.Wrap
                        color: modelData.done ? cw.tw.dim : cw.tw.fg
                        font { family: cw.tw.fontName; pixelSize: cw.tw.fs(11); strikeout: modelData.done }
                    }
                }
            }
        }
    }
}

