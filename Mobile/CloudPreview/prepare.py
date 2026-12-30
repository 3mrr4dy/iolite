"""Export only the actual iPhone navigation views plus a small offline SwiftUI host."""
from pathlib import Path
from textwrap import dedent, indent

root = Path(__file__).resolve().parents[2]
phone = root / "Packages/UsualUI/Sources/UsualUI/Phone"


def view(file, start, indent=4):
    lines = (phone / (file + ".swift")).read_text().splitlines()
    first = next(i for i, line in enumerate(lines) if line.startswith(" " * indent + start))
    last = lines.index(" " * indent + "}", first + 1)
    return dedent("\n".join(line.rstrip() for line in lines[first:last + 1]))


shell = "PhoneShell"
sources = [
    view(shell, "enum PhoneTab:"),
    view(shell, "struct CountBadge:"),
    view(shell, "struct PhoneTabBar:"),
    view("PhonePage", "struct PhoneRowPress:"),
    view("PhoneDrawer", "struct PhoneSessionLine:"),
]
host = Path(__file__).with_name("Preview.swift.in").read_text()
sidebar = view("PhoneDrawer", "private var destinations:", 8)
result = host.replace("    // DESTINATIONS", indent(sidebar, "    ")).replace("// COMPONENTS", "\n\n".join(sources))

# The SwiftUI WebAssembly runtime supports button taps but failed to commit the native drag.
# Fail on source drift rather than quietly replacing the wrong view.
def replace_once(before, after):
    global result
    if result.count(before) != 1:
        raise ValueError(f"Review the Cloud preview adapter for {before!r}")
    result = result.replace(before, after)


tap_bar = Path(__file__).with_name("TapBar.swift.in").read_text()
start = "        GeometryReader { area in"
replace_once(start, "        #if arch(wasm32)\n" + indent(tap_bar, "        ") + "        #else\n" + start)
trait = "        .accessibilityAddTraits(.isTabBar)"
replace_once(trait, trait + "\n        #endif")
icons = '        case .bots: "robot"\n        case .routines: "calendar.badge.clock"'
replace_once(icons, '        #if arch(wasm32)\n        case .bots: "person"\n        case .routines: "calendar"\n        #else\n' + icons + "\n        #endif")
style = "        .buttonStyle(PhoneRowPress(radius: showsTime ? 0 : 16))"
replace_once(style, "        #if arch(wasm32)\n        .buttonStyle(.plain)\n        #else\n" + style + "\n        #endif")
replace_once("CountBadge(count: waiting).offset", "CountBadge(count: waiting).frame(width: 17, height: 17).offset")
out = root / "build/CloudPreview/Iolite.swift"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(result)
print(out)
