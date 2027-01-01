"""Build a disposable instrumented copy for the manual simulator workflow only."""
from pathlib import Path
import shutil
import sys

root = Path(__file__).resolve().parents[2]
target = Path(sys.argv[1]).resolve()
target.mkdir(mode=0o700, exist_ok=False)
for folder in ("Packages/UsualUI", "Packages/HermesKit", "Mobile/ios", "Mobile/shared"):
    shutil.copytree(root / folder, target / folder,
                    ignore=shutil.ignore_patterns(".build", ".swiftpm", "xcuserdata", "__pycache__"))

ui = target / "Packages/UsualUI/Sources/UsualUI"
ios = target / "Mobile/ios"
shutil.copyfile(Path(__file__).with_name("LayoutPasses.swift"), ui / "LayoutPasses.swift")


def replace(file, old, new):
    text = file.read_text()
    if text.count(old) != 1:
        raise ValueError(f"Update the instrumented location in {file.name}: {old}")
    file.write_text(text.replace(old, new))


def body(path, name, signature="var body: some View {"):
    file = ui / path
    text = file.read_text()
    anchor = text.index(signature, text.index("struct " + name))
    pos = anchor + len(signature)
    mark = '\n        let _ = LayoutPasses.note("' + name + '")'
    if name == "ThreadPane":
        mark += """
        let _ = Self._printChanges()
        return withObservationTracking {
            measuredContent
        } onChange: {
            LayoutPasses.invalidated()
        }
    }

    @ViewBuilder private var measuredContent: some View {"""
    file.write_text(text[:pos] + mark + text[pos:])


body("RootView.swift", "RootView")
body("RootView.swift", "ContactsSplitView")
body("Phone/PhoneFrame.swift", "PhoneFrame")
body("Phone/PhoneFrame.swift", "PhoneChatDestination")
pane = "Thread/ThreadPane.swift"
body(pane, "ThreadPane")
body(pane, "NamePill")
body(pane, "ChatBars", "func body(content: Content) -> some View {")
body("Thread/ConversationScroll.swift", "ConversationScroll")
body("Thread/MessageBox.swift", "MessageBox")
place = "if let id = opened ?? last {"
replace(ui / "Phone/PhoneFrame.swift", place, place + '\n                                let _ = LayoutPasses.note("destination")')
detail = "private func phoneChat(_ contact: Contact) -> some View {"
replace(ui / "RootView.swift", detail, detail + '\n            LayoutPasses.note("phoneChat")')
panel = "return ProfilePanel("
replace(ui / "RootView.swift", panel, 'LayoutPasses.note("profile")\n                    ' + panel)
for key, value in (("homeIndicator", "home"), ("keyboardLift", "lift"), ("barWidth", "$0")):
    assignment = key + " = " + value
    replace(ui / pane, assignment, 'LayoutPasses.note("' + key + '"); ' + assignment)
viewport = "private func viewportChanged(_ viewport: ConversationViewport, reach: (Int) -> Bool) {"
replace(ui / "Thread/ConversationScroll.swift", viewport, viewport + '\n        LayoutPasses.note("viewport")')
marker = 'let ready = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Ready")'
replace(ios / "App/ConversationController.swift", marker, marker + '\n            LayoutPasses.save()')

# Time spent on CPU is more useful than elapsed time alone on a shared build host.
watch = ios / "Tests/launch-watch.c"
replace(watch, "#include <libproc.h>", "#include <libproc.h>\n#include <mach/mach_time.h>")
replace(watch, "pid_t sampler = -1;", """pid_t sampler = -1;
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS) return 2;
    double cpu = 0, next = 1;""")
replace(watch, "launched = usage.ri_proc_start_abstime;", """launched = usage.ri_proc_start_abstime;
            cpu = (usage.ri_user_time + usage.ri_system_time) * (double)timebase.numer / timebase.denom / 1e9;
            if (now() - start >= next) {
                printf("wall=%.2f cpu=%.2f footprint=%llu MiB\\n", now() - start, cpu, usage.ri_phys_footprint / mib);
                next = now() - start + 1;
            }""")
replace(watch, "return opened ? 0 : 1;", """printf("cpu=%.2f seconds\\n", cpu);
    return opened ? 0 : 1;""")
# Reuse the actual build and signing settings. This separate probe does not replace release tests.
script = (ios / "ci.sh").read_text()
prefix = script[:script.index("launched=$(xcrun simctl launch")]
watcher = script[script.index("stuck=0"):script.index("for screen in Home")]
(target / "Mobile/ios/measure.sh").write_text(prefix + watcher + Path(__file__).with_name("rounds.sh").read_text())
