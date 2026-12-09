import QtQuick
Item {
    id: root
    width: 480; height: 420
    property real fraction: 0.35
    property int created: 0
    property int destroyed: 0
    Rectangle {
        x: 12; y: 12; width: 456; height: 396
        color: "#f7fafd"
        Rectangle {
            width: parent.width; height: 24; color: "#d6e0e8"
            Rectangle { x: 0; width: 68; height: 24; color: "#b3d9f0"; Text { anchors.centerIn: parent; text: stationModel.count; font.family: "Liberation Sans"; font.pixelSize: 12 } }
            Rectangle { x: 70; width: 68; height: 24; color: "#d6e0e8"; Text { anchors.centerIn: parent; text: stationModel.count === 10000 ? 100000 : 10000; font.family: "Liberation Sans"; font.pixelSize: 12 } }
            Text { x: 144; anchors.verticalCenter: parent.verticalCenter; text: stationModel.reversed ? "Reverse ↑" : "Reverse ↓"; font.family: "Liberation Sans"; font.pixelSize: 12 }
        }
        Rectangle {
            y: 24; width: parent.width; height: 24; color: "#e0e8ed"
            Text { x: 5; anchors.verticalCenter: parent.verticalCenter; text: "ID"; font.family: "Liberation Sans"; font.pixelSize: 12 }
            Rectangle { x: 438*root.fraction; width: 1; height: parent.height; color: "#8b9ba5" }
            Text { x: 438*root.fraction+5; anchors.verticalCenter: parent.verticalCenter; text: "Station"; font.family: "Liberation Sans"; font.pixelSize: 12 }
        }
        ListView {
            id: list
            objectName: "stationList"
            y: 48; width: 438; height: 348
            clip: true
            reuseItems: true
            cacheBuffer: 0
            model: stationModel
            delegate: Rectangle {
                id: row
                required property int index
                required property int recordId
                objectName: "stationRow"
                width: 438; height: 24
                property int stableId: recordId
                property bool chosen: recordId === stationModel.selected
                color: chosen ? "#b3d9f0" : ((index % 2) ? "#edf2f7" : "#f7fafd")
                Component.onCompleted: root.created++
                Component.onDestruction: root.destroyed++
                Text { x: 5; anchors.verticalCenter: parent.verticalCenter; text: row.recordId; font.family: "Liberation Sans"; font.pixelSize: 13 }
                Text { x: 438*root.fraction+5; anchors.verticalCenter: parent.verticalCenter; text: "Station " + row.recordId; font.family: "Liberation Sans"; font.pixelSize: 13 }
            }
        }
        Rectangle { x: 438; y: 48; width: 18; height: 348; color: "#d4dfe3"
            Rectangle { x: 4; width: 10; height: 24; y: Math.min(324, 324 * list.contentY / Math.max(1, list.contentHeight - list.height)); color: "#879aa5" }
        }
    }
}
