import QtQuick

Rectangle {
    id: root
    color: "#ffffff"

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
        x: 12
        y: 8
        text: "Qt Quick list, drawn by Qt"
        font.pixelSize: 13
        color: "#1a7f4b"
        Accessible.ignored: true
    }

    ListView {
        id: chats
        objectName: "chats"
        anchors {
            top: title.bottom
            topMargin: 6
            left: parent.left
            right: parent.right
            bottom: fieldBox.top
            bottomMargin: 8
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

        model: ListModel {
            ListElement { name: "Alice Wong"; last: "See you at ten tomorrow"; time: "10:42" }
            ListElement { name: "Bob Martin"; last: "The photos are in the group"; time: "10:31" }
            ListElement { name: "Carol Diaz"; last: "Thanks, that works"; time: "09:58" }
            ListElement { name: "Dmitri Volkov"; last: "Calling you in five minutes"; time: "09:12" }
            ListElement { name: "Emma Stone"; last: "Voice message"; time: "08:47" }
            ListElement { name: "Farid Haddad"; last: "Can you send the link again?"; time: "Mon" }
            ListElement { name: "Grace Lee"; last: "The train is late"; time: "Mon" }
            ListElement { name: "Hiro Tanaka"; last: "Meeting moved to Thursday"; time: "Sun" }
            ListElement { name: "Ines Costa"; last: "Happy birthday!"; time: "Sun" }
            ListElement { name: "Jonas Berg"; last: "I will bring the charger"; time: "Sat" }
            ListElement { name: "Kemal Aydin"; last: "Done, check the file"; time: "Sat" }
            ListElement { name: "Lena Fischer"; last: "Where are you now?"; time: "Fri" }
            ListElement { name: "Marta Nowak"; last: "The address is in my profile"; time: "Fri" }
            ListElement { name: "Nikhil Rao"; last: "Good night"; time: "Thu" }
            ListElement { name: "Olga Petrova"; last: "Sending the draft now"; time: "Thu" }
            ListElement { name: "Pierre Dubois"; last: "Merci, a demain"; time: "Wed" }
            ListElement { name: "Quinn Murphy"; last: "Lunch at one?"; time: "Wed" }
            ListElement { name: "Rosa Garcia"; last: "The kids loved it"; time: "Tue" }
            ListElement { name: "Sven Larsen"; last: "New version is out"; time: "Tue" }
            ListElement { name: "Tara Singh"; last: "On my way"; time: "Mon" }
            ListElement { name: "Umar Farooq"; last: "Call me back please"; time: "Mon" }
            ListElement { name: "Vera Novak"; last: "Tickets booked"; time: "Sun" }
            ListElement { name: "Wei Chen"; last: "Ok, see you there"; time: "Sat" }
            ListElement { name: "Yara Haddad"; last: "The last row of the list"; time: "Fri" }
        }

        delegate: Rectangle {
            id: row
            required property int index
            required property string name
            required property string last
            required property string time
            width: ListView.view.width
            height: 64
            focus: ListView.isCurrentItem
            color: ListView.isCurrentItem && chats.activeFocus ? "#dbe9ff" : "#ffffff"
            Accessible.role: Accessible.ListItem
            Accessible.name: name + ", " + last + ", " + time
            Accessible.focusable: true

            Image {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 44
                height: 44
                source: "avatar.png"
                sourceSize: Qt.size(88, 88)
                Accessible.ignored: true
            }
            Text {
                x: 68
                y: 10
                text: row.name
                font.pixelSize: 16
                font.bold: true
                color: "#111111"
                Accessible.ignored: true
            }
            Text {
                x: 68
                y: 34
                width: row.width - 140
                elide: Text.ElideRight
                text: row.last
                font.pixelSize: 14
                color: "#555555"
                Accessible.ignored: true
            }
            Text {
                anchors {
                    right: parent.right
                    rightMargin: 12
                    top: parent.top
                    topMargin: 10
                }
                text: row.time
                font.pixelSize: 12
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
            margins: 8
        }
        height: 44
        radius: 6
        border.width: field.activeFocus ? 2 : 1
        border.color: field.activeFocus ? "#1a7f4b" : "#bbbbbb"

        Text {
            anchors {
                fill: parent
                leftMargin: 10
            }
            verticalAlignment: Text.AlignVCenter
            visible: field.text.length === 0 && field.preeditText.length === 0
            text: "Qt message field"
            font.pixelSize: 16
            color: "#999999"
            Accessible.ignored: true
        }

        TextInput {
            id: field
            objectName: "field"
            anchors {
                fill: parent
                leftMargin: 10
                rightMargin: 10
            }
            verticalAlignment: TextInput.AlignVCenter
            font.pixelSize: 16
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
