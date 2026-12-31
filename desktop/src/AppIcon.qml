import QtQuick

Item {
    id: root
    property string name: ""
    property color iconColor: theme.muted
    property int iconSize: 16
    property real strokeWidth: 1.75

    implicitWidth: iconSize
    implicitHeight: iconSize
    width: iconSize
    height: iconSize

    function pathMarkup(n) {
        switch (n) {
        case "home":
            return '<path d="M3 10.8 12 3.5l9 7.3V20a1 1 0 0 1-1 1h-5.2v-5.8H9.2V21H4a1 1 0 0 1-1-1z"/>'
        case "search":
            return '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.6-3.6"/>'
        case "book":
            return '<path d="M12 6.5C10.4 5 8.2 4.2 5 4.2v13c3.2 0 5.4.8 7 2.3 1.6-1.5 3.8-2.3 7-2.3v-13c-3.2 0-5.4.8-7 2.3zM12 6.5v13"/>'
        case "bookOpen":
            return '<path d="M4 5.2c2.6-.5 5.2-.1 7.5 1.2v12.4c-2.3-1.3-4.9-1.7-7.5-1.2zM20 5.2c-2.6-.5-5.2-.1-7.5 1.2v12.4c2.3-1.3 4.9-1.7 7.5-1.2z"/>'
        case "clock":
            return '<circle cx="12" cy="12" r="8.5"/><path d="M12 7v5l3.2 2"/>'
        case "sliders":
            return '<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><circle cx="15" cy="7" r="2"/><circle cx="9" cy="17" r="2"/>'
        case "plus":
            return '<path d="M12 5v14M5 12h14"/>'
        case "refresh":
            return '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 5v6h-6"/>'
        case "chevronRight":
            return '<path d="m9 5 7 7-7 7"/>'
        case "chevronLeft":
            return '<path d="m15 6-6 6 6 6"/>'
        case "arrowRight":
            return '<path d="M4 12h15M13 6l6 6-6 6"/>'
        case "arrowLeft":
            return '<path d="M20 12H5M11 6l-6 6 6 6"/>'
        case "collapse":
            return '<path d="M11 6l-6 6 6 6M18 6l-6 6 6 6"/>'
        case "expand":
            return '<path d="M6 6l6 6-6 6M13 6l6 6-6 6"/>'
        case "upload":
            return '<path d="M12 16V4M7.5 8.5 12 4l4.5 4.5M4 16v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/>'
        case "sparkles":
            return '<path d="M12 3.5l1.8 5 5 1.8-5 1.8-1.8 5-1.8-5-5-1.8 5-1.8zM19 15.5l.8 2.2 2.2.8-2.2.8-.8 2.2-.8-2.2-2.2-.8 2.2-.8z"/>'
        case "grid":
            return '<rect x="3.5" y="4.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="4.5" width="7" height="7" rx="1.6"/><rect x="3.5" y="14.5" width="7" height="7" rx="1.6"/><rect x="13.5" y="14.5" width="7" height="7" rx="1.6"/>'
        case "list":
            return '<path d="M4 6h16M4 12h16M4 18h10"/>'
        case "layers":
            return '<path d="m12 3 9 5-9 5-9-5z"/><path d="m3 12 9 5 9-5M3 16l9 5 9-5"/>'
        case "type":
            return '<path d="M5 6h14M12 6v13M8.5 19h7"/>'
        case "calendar":
            return '<rect x="3.5" y="5" width="17" height="15" rx="3"/><path d="M8 3v4M16 3v4M3.5 10h17"/>'
        case "chat":
            return '<path d="M12 4a8 8 0 0 1 8 8 8 8 0 0 1-11.6 7.1L4 20l1-4.2A8 8 0 0 1 12 4z"/>'
        case "settings":
            return '<circle cx="12" cy="12" r="3"/><path d="M12 3v2M12 19v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M3 12h2M19 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>'
        case "close":
            return '<path d="M18 6 6 18M6 6l12 12"/>'
        case "check":
            return '<path d="m5 12 5 5 9-10"/>'
        case "chevronDown":
            return '<path d="m6 9 6 6 6-6"/>'
        case "export":
            return '<path d="M12 3v12M8 11l4 4 4-4M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-2"/>'
        case "phone":
            return '<rect x="6.5" y="3" width="11" height="18" rx="2.2"/><path d="M11 17.5h2"/>'
        default:
            return ""
        }
    }

    function svgColor(c) {
        const r = Math.round(c.r * 255)
        const g = Math.round(c.g * 255)
        const b = Math.round(c.b * 255)
        return "rgb(" + r + "," + g + "," + b + ")"
    }

    Image {
        anchors.fill: parent
        sourceSize.width: root.iconSize * 2
        sourceSize.height: root.iconSize * 2
        fillMode: Image.PreserveAspectFit
        smooth: true
        opacity: root.iconColor.a
        source: {
            const body = root.pathMarkup(root.name)
            if (!body) return ""
            const col = root.svgColor(root.iconColor)
            const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="'
                        + col + '" stroke-width="' + root.strokeWidth
                        + '" stroke-linecap="round" stroke-linejoin="round">' + body + '</svg>'
            return "data:image/svg+xml;utf8," + encodeURIComponent(svg)
        }
    }
}
