import QtQuick

// Заголовок дня в виде недели виджета «Планы» (DesktopTasks.qml)
Item {
    id: dh
    property var day
    property var tw   // окно виджета (цвета, шрифт, сегодняшняя дата)
    property bool selected: false
    readonly property bool isToday: !!day && day.iso === tw.today
    readonly property bool past: !!day && day.iso < tw.today
    implicitHeight: 20
    Rectangle {
        anchors.fill: parent
        radius: 6
        visible: dh.selected
        color: Qt.rgba(tw.accent.r, tw.accent.g, tw.accent.b, 0.18)
        border.width: 1
        border.color: tw.accent
    }
    Text {
        id: dhName
        anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
        text: dh.day ? ["Вс", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"][dh.day.date.getDay()] : ""
        color: dh.isToday ? tw.accent : (dh.past ? tw.dim : tw.fg)
        font { family: tw.fontName; pixelSize: 12; bold: true }
    }
    Text {
        anchors { left: dhName.right; leftMargin: 6; verticalCenter: parent.verticalCenter }
        text: dh.day ? dh.day.date.getDate() + " " + tw.months[dh.day.date.getMonth()] : ""
        color: dh.isToday ? tw.accent : tw.dim
        font { family: tw.fontName; pixelSize: 10 }
    }
    Text {
        anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
        visible: !!dh.day && dh.day.open > 0
        text: dh.day ? dh.day.open : ""
        color: tw.dim
        font { family: tw.fontName; pixelSize: 10 }
    }
}
