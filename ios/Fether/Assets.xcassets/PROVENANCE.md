# Asset provenance

The logo is the team's own artwork, supplied as `fether-icon.svg` at the repo root (a white and orange feather on black).

- `branding/fether-icon.svg`: the same geometry with the embedded C2PA metadata stripped. Master for the icon.
- `branding/fether-mark.svg`: the mark alone on a transparent ground, tight viewBox.
- `branding/fether-mark-gray.svg`: the same mark in grayscale (`#E8EAED` and `#828A96`). Also `LogoMarkGray.imageset/LogoMarkGray.svg`, used by `FetherMark` in Fether/Theme.swift for every in-app appearance of the logo.
- `branding/fether-icon-1024.png`: the App Store marketing icon, 1024x1024 sRGB PNG, opaque (no alpha), no rounded corners.
- `AppIcon.appiconset`: `AppIcon.png` (any), `AppIcon-Dark.png` (mark on transparent, the system supplies the dark ground) and `AppIcon-Tinted.png` (grayscale). Xcode derives every device size from these.

The PNGs were rasterized from the SVGs with AppKit. To regenerate, render the SVG to a 1024px bitmap and keep the "any" and tinted files opaque.

## Color rule

The logo's orange (`#FF9900`) and white are brand colors and appear only in the logo files and the app icon. In-app, the logo is the grayscale mark. Inside the app, accents and highlights are grayscale or translucent (`Theme.accent` is near-white ink). Signal colors are reserved for state. The rest of the palette is Celsius's (see `Theme.swift`).

`LaunchPlate` and `LaunchBar` are 9-slice rounded rects for the launch skeleton (`LaunchScreen.storyboard`), drawn by `ios/Tools/launch_slices.py` in `Theme.enamelRaised` and `Theme.enamelHigh`. Launch screens can't round corners in code.
