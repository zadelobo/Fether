---
version: 1
slug: "ios-fether-contentview-swift"
primary_target: "ios/Fether/ContentView.swift"
related_targets: ["ios/Fether/Controls.swift","ios/Fether/RobotControls.swift","ios/Fether/SettingsView.swift","ios/Fether/LogView.swift"]
---

# Surface brief: Fether drive screen + brand

Mode: Operate (iOS, landscape, SwiftUI). Scope: brand mark, app icon, launch screen, wordmark, and restyle of drive screen, Settings, Log, gamepad panel. Code-led.

Audience/job: FRC drivers and pit crew drive a robot, switch mode, enable, and e-stop; read link health at a glance under gym glare. Safety state must never rely on color alone.

## Direction contract

THESIS: Fether is a tether drawn as a transit line: the link from phone to robot is one legible route with stations whose state you can read at a glance. Refuses the generic dark gamepad HUD with one neon accent.

OWN-WORLD: Midnight-blue enamel ground, porcelain-white ticks and text, four line inks (scarlet = stop/fault, amber = pending/warn, green = live/go, cobalt = interaction/tint). Humanist legibility face Atkinson Hyperlegible Next for all display and labels; native iOS controls everywhere. The mark is a bundle of four parallel line-ink strokes of graded length springing from one interchange ring: a feather and a route bundle at once.

STORY: The driver sees the chain phone, network, robot, enabled light up in order, trusts it, enables, drives; if anything breaks one station strikes out and says why in words.

FIRST VIEWPORT: Landscape. Top row: wordmark at left, the transit-line chain across the center (four stations with labels and latency; filled = holds, hollow = waiting, struck = fault), host and layout name at right, settings gear. Second row: native Teleop/Auto segmented control, Enable/Disable, robot state, Log, E-STOP (scarlet, always at the right thumb edge, 44pt+). Below: floating sticks left and right, button grid center as numbered station plates.

FORM: Midnight Transit Diagram (challenger, SEED REFERENCE seed: 9fbe5781; the roll's assigned grounded direction lost to the user's choice).

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
