# iolite SwiftUI preview

Run `python3 Mobile/CloudPreview/prepare.py` from the repository. It writes one Swift file at
`build/CloudPreview/Iolite.swift` from the current phone tab bar, drawer destinations, row
press style, badge and session row. The host supplies sample records, text avatars and a
small theme. The exported file contains no accounts, gateway addresses, chat history or signing files.

In Codex, select Cloud and open a private iPhone preview of the exported file. Try a tap and
a drag across the bottom bar, select a session, and filter by Arabic text. Apply any accepted
UI edits to the corresponding components under `Packages/UsualUI/Sources/UsualUI/Phone`
and regenerate. The export never modifies the app.

Cloud previews use a SwiftUI subset. Keep any preview-only replacements for system icons,
glass, haptics and unavailable modifiers separate from the shipping code. Check native
gestures, the keyboard, voice, file permissions and connectivity on an iPhone. Use the existing
mobile workflow for a full native build of a published revision. For unpublished local work
build only the device target with one job and reuse DerivedData. No simulator is needed for that.
