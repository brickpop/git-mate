/// Every piece of text GitMate shows, in one place, so the shell holds no copy of its own.
public enum Strings {
    public static let appName = "GitMate"

    /// The standard menus of a Mac app.
    public enum Menu {
        public static let about = "About \(appName)"
        public static let hide = "Hide \(appName)"
        public static let hideOthers = "Hide Others"
        public static let showAll = "Show All"
        public static let quit = "Quit \(appName)"

        public static let file = "File"
        public static let close = "Close"

        public static let edit = "Edit"
        public static let undo = "Undo"
        public static let redo = "Redo"
        public static let cut = "Cut"
        public static let copy = "Copy"
        public static let paste = "Paste"
        public static let selectAll = "Select All"

        public static let window = "Window"
        public static let minimize = "Minimize"
        public static let zoom = "Zoom"
        public static let bringAllToFront = "Bring All to Front"
    }
}
