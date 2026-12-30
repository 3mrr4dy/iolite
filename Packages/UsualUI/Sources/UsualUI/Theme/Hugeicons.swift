#if os(iOS)
    import SwiftUI
    import UIKit

    /// iPhone's icons: Hugeicons (MIT), bundled as symbol images so they follow the text's size and
    /// colour as SF Symbols do. Views keep naming icons as SF Symbols does, which is what the Mac
    /// draws; here the same names give the Hugeicon that stands for them. One without a match stays
    /// Apple's.
    public enum Hugeicons {
        static func asset(for symbol: String) -> String? { assets[symbol] }

        /// For UIKit's menus and actions.
        public static func uiImage(_ symbol: String, configuration: UIImage.Configuration? = nil) -> UIImage? {
            asset(for: symbol).flatMap { UIImage(named: $0, in: .module, with: configuration) }
                ?? UIImage(systemName: symbol, withConfiguration: configuration)
        }

        /// For a navigation bar's button. The system makes its own button of the label, and drew nothing
        /// for a bundled symbol named the usual way (iOS 27.2); one already loaded, it draws.
        static func bar(_ symbol: String) -> Image {
            guard let image = uiImage(symbol) else { return Image(systemName: symbol) }
            return Image(uiImage: image).renderingMode(.template)
        }

        private static let assets: [String: String] = [
            "apple.terminal": "hg.ComputerTerminal01",
            "archivebox": "hg.Archive",
            "archivebox.fill": "hg.Archive",
            "arrow.clockwise": "hg.Refresh",
            "arrow.down": "hg.ArrowDown02",
            "arrow.down.circle": "hg.CircleArrowDown01",
            "arrow.forward": "hg.ArrowRight02.mirrored",
            "arrow.left": "hg.ArrowLeft02",
            "arrow.left.arrow.right": "hg.ArrowDataTransferHorizontal",
            "arrow.right": "hg.ArrowRight02",
            "arrow.triangle.branch": "hg.GitBranch",
            "arrow.triangle.merge": "hg.GitMerge",
            "arrow.triangle.pull": "hg.GitPullRequest",
            "arrow.up": "hg.ArrowUp02",
            "arrow.up.circle.fill": "hg.CircleArrowUp02.fill",
            "arrow.up.forward": "hg.ArrowUpRight01.mirrored",
            "arrow.up.forward.app": "hg.LinkSquare02.mirrored",
            "arrow.up.left.and.arrow.down.right": "hg.ArrowExpand01",
            "arrow.up.right.square": "hg.LinkSquare02",
            "arrow.uturn.backward": "hg.Undo02.mirrored",
            "arrow.uturn.down": "hg.ArrowTurnDown",
            "arrowshape.turn.up.left": "hg.ArrowTurnBackward.mirrored",
            "bell": "hg.Notification01",
            "bell.slash": "hg.NotificationOff01",
            "bell.slash.fill": "hg.NotificationOff01",
            "bolt.fill": "hg.Flash.fill",
            "book.closed": "hg.Book02",
            "book.closed.fill": "hg.Book02",
            "bookmark": "hg.Bookmark02",
            "brain": "hg.Brain02",
            "bubble.left": "hg.Message01",
            "bubble.left.and.bubble.right": "hg.BubbleChat",
            "calendar": "hg.Calendar03",
            "calendar.badge.clock": "hg.TimeSchedule",
            "calendar.badge.plus": "hg.CalendarAdd01",
            "camera": "hg.Camera01",
            "chart.bar": "hg.Analytics01",
            "checklist": "hg.CheckList",
            "checkmark": "hg.Tick02",
            "checkmark.circle": "hg.CheckmarkCircle02",
            "checkmark.circle.fill": "hg.CheckmarkCircle02.fill",
            "checkmark.seal": "hg.CheckmarkBadge01",
            "checkmark.seal.fill": "hg.CheckmarkBadge01.fill",
            "checkmark.shield": "hg.ShieldCheck",
            "checkmark.shield.fill": "hg.ShieldCheck.fill",
            "chevron.backward": "hg.ArrowLeft01.mirrored",
            "chevron.down": "hg.ArrowDown01",
            "chevron.forward": "hg.ArrowRight01.mirrored",
            "chevron.left": "hg.ArrowLeft01",
            "chevron.right": "hg.ArrowRight01",
            "chevron.up": "hg.ArrowUp01",
            "chevron.up.chevron.down": "hg.UnfoldMore",
            "circle.dashed": "hg.DashedLineCircle",
            "circle.dotted": "hg.DashedLineCircle",
            "circle.lefthalf.filled": "hg.Moon02",
            "clock": "hg.Clock01",
            "clock.arrow.circlepath": "hg.TransactionHistory.mirrored",
            "clock.badge.xmark": "hg.ClockAlert",
            "clock.fill": "hg.Clock01.fill",
            "command": "hg.Command",
            "cpu": "hg.AiChip",
            "creditcard": "hg.CreditCard",
            "desktopcomputer": "hg.Computer",
            "display": "hg.Computer",
            "doc": "hg.File02",
            "doc.on.clipboard": "hg.Copy01",
            "doc.on.doc": "hg.Copy01",
            "doc.richtext": "hg.Note01",
            "doc.text": "hg.File02",
            "doc.viewfinder": "hg.Scan",
            "ellipsis": "hg.MoreHorizontal",
            "ellipsis.bubble": "hg.BubbleChatQuestion",
            "envelope.badge": "hg.MailReceive01",
            "envelope.open": "hg.MailOpen01",
            "exclamationmark.arrow.circlepath": "hg.RefreshDot",
            "exclamationmark.circle": "hg.AlertCircle",
            "exclamationmark.circle.fill": "hg.AlertCircle.fill",
            "exclamationmark.shield.fill": "hg.ShieldAlert",
            "exclamationmark.triangle": "hg.Alert02",
            "exclamationmark.triangle.fill": "hg.Alert02.fill",
            "eye": "hg.View",
            "eye.slash": "hg.ViewOffSlash",
            "face.smiling": "hg.Smile",
            "face.smiling.inverse": "hg.Smile",
            "folder": "hg.Folder01",
            "folder.badge.minus": "hg.FolderMinus",
            "folder.badge.plus": "hg.FolderAdd",
            "fork.knife": "hg.Restaurant01",
            "gauge.with.dots.needle.33percent": "hg.DashboardSpeed01",
            "gearshape": "hg.Settings01",
            "gearshape.fill": "hg.Settings01",
            "globe": "hg.Globe02",
            "hand.raised.fill": "hg.Hand",
            "heart": "hg.Favourite",
            "heart.text.square": "hg.HeartPulse",
            "hourglass": "hg.Hourglass",
            "house": "hg.Home03",
            "key": "hg.Key01",
            "key.fill": "hg.Key01",
            "keyboard.chevron.compact.down": "hg.Keyboard",
            "line.3.horizontal": "hg.MenuTwoLine",
            "line.3.horizontal.decrease": "hg.FilterHorizontal",
            "line.3.horizontal.decrease.circle": "hg.FilterHorizontal",
            "line.3.horizontal.decrease.circle.fill": "hg.FilterHorizontal",
            "link": "hg.Link01",
            "list.bullet.indent": "hg.LeftToRightListBullet.mirrored",
            "lock": "hg.SquareLock01",
            "lock.fill": "hg.SquareLock01.fill",
            "lock.open": "hg.SquareUnlock01",
            "macwindow.badge.plus": "hg.Browser",
            "magnifyingglass": "hg.Search01",
            "map": "hg.Maps",
            "mappin": "hg.Location01",
            "mappin.and.ellipse": "hg.Location01",
            "message": "hg.Message01",
            "mic": "hg.Mic01",
            "mic.fill": "hg.Mic01",
            "mic.slash": "hg.MicOff01",
            "mic.slash.fill": "hg.MicOff01",
            "minus.magnifyingglass": "hg.ZoomOut",
            "moon.stars": "hg.Moon02",
            "moon.zzz": "hg.NotificationSnooze01",
            "network": "hg.Share08",
            "paperclip": "hg.Attachment01",
            "paperplane": "hg.Sent.mirrored",
            "paperplane.circle": "hg.Sent.mirrored",
            "pause": "hg.Pause.fill",
            "pause.circle": "hg.PauseCircle",
            "pause.fill": "hg.Pause.fill",
            "pencil": "hg.PencilEdit01",
            "pencil.tip": "hg.Pen01",
            "person.2": "hg.UserGroup",
            "person.crop.circle": "hg.UserCircle",
            "person.crop.circle.badge.exclamationmark": "hg.UserQuestion01",
            "person.crop.circle.badge.plus": "hg.UserAdd01",
            "phone": "hg.Call",
            "phone.down.fill": "hg.CallEnd01",
            "phone.fill": "hg.Call",
            "photo": "hg.Image02",
            "photo.on.rectangle": "hg.Album02",
            "pin": "hg.Pin",
            "pin.fill": "hg.Pin.fill",
            "pin.slash": "hg.PinOff",
            "play": "hg.Play.fill",
            "play.fill": "hg.Play.fill",
            "plus": "hg.PlusSign",
            "plus.magnifyingglass": "hg.ZoomIn",
            "plus.rectangle.on.rectangle": "hg.CopyPlus",
            "plus.viewfinder": "hg.CenterFocus",
            "puzzlepiece.extension": "hg.Puzzle",
            "qrcode.viewfinder": "hg.QrCodeScan",
            "questionmark.circle": "hg.HelpCircle",
            "rectangle.on.rectangle.angled": "hg.Layers01",
            "return": "hg.ArrowMoveDownLeft.mirrored",
            "robot": "hg.ChatBot",
            "safari": "hg.Compass",
            "scribble": "hg.QuillWrite01",
            "selection.pin.in.out": "hg.CenterFocus",
            "server.rack": "hg.ServerStack01",
            "sidebar.left": "hg.SidebarLeft.mirrored",
            "slider.horizontal.3": "hg.PreferenceHorizontal",
            "smallcircle.filled.circle": "hg.CircleDot",
            "sparkles": "hg.Sparkles",
            "speaker.slash.fill": "hg.VolumeOff",
            "speaker.wave.2": "hg.VolumeHigh",
            "square.and.arrow.down": "hg.Download04",
            "square.and.arrow.up": "hg.Share03",
            "square.and.arrow.up.trianglebadge.exclamationmark": "hg.Share03",
            "square.and.pencil": "hg.PencilEdit02",
            "square.grid.2x2": "hg.GridView",
            "square.grid.2x2.fill": "hg.GridView",
            "square.on.square": "hg.Copy01",
            "square.stack": "hg.Layers01",
            "stop": "hg.Stop",
            "stop.circle": "hg.StopCircle",
            "stop.fill": "hg.Stop.fill",
            "sun.max": "hg.Sun03",
            "sunrise": "hg.Sunrise",
            "terminal": "hg.ComputerTerminal01",
            "text.alignleft": "hg.TextAlignLeft.mirrored",
            "text.append": "hg.TextAlignLeft.mirrored",
            "text.bubble": "hg.BubbleChatQuestion",
            "text.line.last.and.arrowtriangle.forward": "hg.ArrowMoveDownRight.mirrored",
            "text.magnifyingglass": "hg.SearchList01",
            "text.quote": "hg.QuoteUp",
            "trash": "hg.Delete02",
            "tray": "hg.Inbox",
            "tray.and.arrow.down": "hg.InboxDownload",
            "tray.and.arrow.up": "hg.InboxUpload",
            "video.slash": "hg.VideoOff",
            "viewfinder": "hg.CenterFocus",
            "wand.and.stars": "hg.MagicWand01",
            "waveform": "hg.AudioWave01",
            "wifi.exclamationmark": "hg.WifiError01",
            "wifi.slash": "hg.WifiOff01",
            "wrench.and.screwdriver": "hg.Wrench01",
            "xmark": "hg.Cancel01",
            "xmark.circle": "hg.CancelCircle",
            "xmark.circle.fill": "hg.CancelCircle.fill",
            "xmark.octagon": "hg.CancelCircle",
            "xmark.octagon.fill": "hg.CancelCircle.fill",
            "xmark.shield": "hg.ShieldX",
        ]
    }

    // These take the place of SwiftUI's own of the same shape in this module. A button's action has to
    // be a closure written at the call (`{ save() }`): a method's name (`action: save`) still picks
    // SwiftUI's, with Apple's icon.

    extension Image {
        nonisolated init(systemName: String) {
            if let asset = Hugeicons.asset(for: systemName) {
                self.init(asset, bundle: .module)
            } else {
                self.init(systemName: systemName, variableValue: nil)
            }
        }
    }

    extension Label where Title == Text, Icon == Image {
        nonisolated init(_ titleKey: LocalizedStringKey, systemImage name: String) {
            self.init {
                Text(titleKey)
            } icon: {
                Image(systemName: name)
            }
        }

        @_disfavoredOverload
        nonisolated init<S: StringProtocol>(_ title: S, systemImage name: String) {
            self.init {
                Text(title)
            } icon: {
                Image(systemName: name)
            }
        }
    }

    extension Button where Label == SwiftUI.Label<Text, Image> {
        init(
            _ titleKey: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil,
            action: @escaping () -> Void
        ) {
            self.init(role: role, action: action) { SwiftUI.Label(titleKey, systemImage: systemImage) }
        }

        @_disfavoredOverload
        init<S: StringProtocol>(
            _ title: S, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void
        ) {
            self.init(role: role, action: action) { SwiftUI.Label(title, systemImage: systemImage) }
        }
    }

    extension Menu where Label == SwiftUI.Label<Text, Image> {
        init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) {
            self.init(content: content) { SwiftUI.Label(titleKey, systemImage: systemImage) }
        }
    }

    extension Toggle where Label == SwiftUI.Label<Text, Image> {
        init(_ titleKey: LocalizedStringKey, systemImage: String, isOn: Binding<Bool>) {
            self.init(isOn: isOn) { SwiftUI.Label(titleKey, systemImage: systemImage) }
        }
    }

    extension ContentUnavailableView
    where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
        init(_ title: LocalizedStringKey, systemImage name: String, description: Text? = nil) {
            self.init {
                SwiftUI.Label(title, systemImage: name)
            } description: {
                description
            } actions: {
                EmptyView()
            }
        }
    }
#endif
