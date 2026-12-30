"""Export only the actual iPhone navigation views plus a small offline SwiftUI host."""
from pathlib import Path
from textwrap import dedent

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
result = host.replace("// DESTINATIONS", sidebar).replace("// COMPONENTS", "\n\n".join(sources))
# Cloud's SwiftUI subset lacks the system tab-bar trait. Keep it on Apple devices.
trait = ".accessibilityAddTraits(.isTabBar)"
result = result.replace(trait, f"#if !arch(wasm32)\n        {trait}\n        #endif")
out = root / "build/CloudPreview/Iolite.swift"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(result)
print(out)
