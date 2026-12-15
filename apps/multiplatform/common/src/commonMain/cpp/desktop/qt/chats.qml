import QtQuick

Rectangle {
    id: root
    color: "#ffffff"

    property real zoom: uiZoom
    property real fontZoom: uiZoom * uiFontScale
    property real rowHeight: 64 * zoom

    function focusEdge(edge) {
        if (edge === 1)
            chats.forceActiveFocus(Qt.TabFocusReason)
        else if (edge === 2)
            field.forceActiveFocus(Qt.BacktabFocusReason)
        else
            focusFallback.restart()
    }

    Timer {
        id: focusFallback
        interval: 150
        onTriggered: {
            if (!chats.activeFocus && !field.activeFocus)
                chats.forceActiveFocus(Qt.OtherFocusReason)
        }
    }

    Text {
        id: title
        x: 12 * root.zoom
        y: 8 * root.zoom
        text: "Qt Quick list, drawn by Qt"
        textFormat: Text.PlainText
        font.pixelSize: 13 * root.fontZoom
        color: "#1a7f4b"
        Accessible.ignored: true
    }

    ListModel {
        id: rows
        Component.onCompleted: {
            const data = [
                ["Alice Wong", "See you at ten tomorrow", "10:42"],
                ["Bob Martin", "The photos are in the group", "10:31"],
                ["Carol Diaz", "Thanks, that works", "09:58"],
                ["Dmitri Volkov", "Calling you in five minutes", "09:12"],
                ["Emma Stone", "Voice message", "08:47"],
                ["Farid Haddad", "Can you send the link again?", "Mon"],
                ["Grace Lee", "The train is late", "Mon"],
                ["Hiro Tanaka", "Meeting moved to Thursday", "Sun"],
                ["Ines Costa", "Happy birthday!", "Sun"],
                ["Jonas Berg", "I will bring the charger", "Sat"],
                ["Kemal Aydin", "Done, check the file", "Sat"],
                ["Lena Fischer", "Where are you now?", "Fri"],
                ["Mallory <img src=\"http://127.0.0.1:8765/name.png\">", "<b>bold</b> <a href=\"http://127.0.0.1:8765/link\">link</a>", "Fri"],
                ["Trudy Unc", "Good night", "Thu"],
                ["Ursula Unc", "Sending the draft now", "Thu"],
                ["Pierre Dubois", "Merci, a demain", "Wed"],
                ["Quinn Murphy", "Lunch at one?", "Wed"],
                ["Rosa Garcia", "The kids loved it", "Tue"],
                ["Sven Larsen", "New version is out", "Tue"],
                ["Tara Singh", "On my way", "Mon"],
                ["Umar Farooq", "Call me back please", "Mon"],
                ["Vera Novak", "Tickets booked", "Sun"],
                ["Wei Chen", "Ok, see you there", "Sat"],
                ["Yara Haddad", "The last row of the list", "Fri"]
            ]
            for (const [name, last, time] of data)
                rows.append({
                    name: name,
                    last: last,
                    time: time,
                    avatar: name.startsWith("Mallory") ? "http://127.0.0.1:8765/avatar.png"
                          : name.startsWith("Trudy") ? "file://127.0.0.1/share/avatar.png"
                          : name.startsWith("Ursula") ? "file:////127.0.0.1/share/x.png" : "avatar.png"
                })
        }
    }

    ListView {
        id: chats
        objectName: "chats"
        anchors {
            top: title.bottom
            topMargin: 6 * root.zoom
            left: parent.left
            right: parent.right
            bottom: fieldBox.top
            bottomMargin: 8 * root.zoom
        }
        clip: true
        activeFocusOnTab: true
        keyNavigationEnabled: true
        boundsBehavior: Flickable.StopAtBounds
        Accessible.role: Accessible.List
        Accessible.name: "Qt chats"
        Keys.onBacktabPressed: (event) => {
            bridge.tabOut(false)
            event.accepted = true
        }
        model: rows

        delegate: Rectangle {
            id: row
            required property int index
            required property string name
            required property string last
            required property string time
            required property string avatar
            width: ListView.view.width
            height: root.rowHeight
            focus: ListView.isCurrentItem
            color: ListView.isCurrentItem && chats.activeFocus ? "#dbe9ff" : "#ffffff"
            Accessible.role: Accessible.ListItem
            Accessible.name: name + ", " + last + ", " + time
            Accessible.focusable: true

            Image {
                x: 12 * root.zoom
                anchors.verticalCenter: parent.verticalCenter
                width: 44 * root.zoom
                height: 44 * root.zoom
                source: row.avatar
                sourceSize: Qt.size(88, 88)
                Accessible.ignored: true
            }
            Text {
                x: 68 * root.zoom
                y: 10 * root.zoom
                text: row.name
                textFormat: Text.PlainText
                font.pixelSize: 16 * root.fontZoom
                font.bold: true
                color: "#111111"
                Accessible.ignored: true
            }
            Text {
                x: 68 * root.zoom
                y: 34 * root.zoom
                width: row.width - 140 * root.zoom
                elide: Text.ElideRight
                text: row.last
                textFormat: Text.PlainText
                font.pixelSize: 14 * root.fontZoom
                color: "#555555"
                Accessible.ignored: true
            }
            Text {
                anchors {
                    right: parent.right
                    rightMargin: 12 * root.zoom
                    top: parent.top
                    topMargin: 10 * root.zoom
                }
                text: row.time
                textFormat: Text.PlainText
                font.pixelSize: 12 * root.fontZoom
                color: "#888888"
                Accessible.ignored: true
            }
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    chats.currentIndex = row.index
                    chats.forceActiveFocus(Qt.MouseFocusReason)
                }
            }
        }
    }

    Rectangle {
        id: fieldBox
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            margins: 8 * root.zoom
        }
        height: 44 * root.zoom
        radius: 6 * root.zoom
        border.width: field.activeFocus ? 2 : 1
        border.color: field.activeFocus ? "#1a7f4b" : "#bbbbbb"

        Text {
            anchors {
                fill: parent
                leftMargin: 10 * root.zoom
            }
            verticalAlignment: Text.AlignVCenter
            visible: field.text.length === 0 && field.preeditText.length === 0
            text: "Qt message field"
            textFormat: Text.PlainText
            font.pixelSize: 16 * root.fontZoom
            color: "#999999"
            Accessible.ignored: true
        }

        TextInput {
            id: field
            objectName: "field"
            anchors {
                fill: parent
                leftMargin: 10 * root.zoom
                rightMargin: 10 * root.zoom
            }
            verticalAlignment: TextInput.AlignVCenter
            font.pixelSize: 16 * root.fontZoom
            activeFocusOnTab: true
            Accessible.role: Accessible.EditableText
            Accessible.name: "Qt message"
            Keys.onTabPressed: (event) => {
                bridge.tabOut(true)
                event.accepted = true
            }
        }
    }
}
