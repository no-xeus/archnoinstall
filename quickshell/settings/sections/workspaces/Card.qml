import QtQuick

// Rounded panel of the Workspaces layout. Children go into `body` (a Column
// under the optional title row); `trailing` items sit right of the title.
// `highlight` flashes the border (StepGuide points at a card this way).
Rectangle {
    id: card
    property var theme
    property string title: ""
    property string help: ""          // "?" hover tip next to the title
    property bool highlight: false
    property int padding: 14
    default property alias body: bodyCol.data
    property alias trailing: trailingRow.data
    property alias spacing: bodyCol.spacing

    implicitHeight: bodyCol.implicitHeight + (titleRow.visible ? titleRow.height + 10 : 0) + padding * 2
    radius: 10
    color: theme.darkBackground
    border.width: highlight ? 2 : 1
    border.color: highlight ? theme.accent : theme.selection
    Behavior on border.color { ColorAnimation { duration: 150 } }

    Item {
        id: titleRow
        visible: card.title !== ""
        x: card.padding; y: card.padding
        width: card.width - card.padding * 2
        height: 22

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: card.title
                color: card.theme.foreground
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }
            HelpIcon { anchors.verticalCenter: parent.verticalCenter; visible: card.help !== ""; theme: card.theme; tip: card.help }
        }
        Row {
            id: trailingRow
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6
        }
    }

    Column {
        id: bodyCol
        x: card.padding
        y: card.padding + (titleRow.visible ? titleRow.height + 10 : 0)
        width: card.width - card.padding * 2
        spacing: 10
    }
}
