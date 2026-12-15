# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

FRC team drivers and pit crew (students) holding an iPhone (sideways to drive, upright for the control panel): practice driving, pit testing, and outreach demos. Often under bright gym lights or outdoors, in noisy environments, with time pressure and quick one-handed grabs. Confirmed. Outreach visitors picking it up cold were not selected as a target audience.

## Product Purpose

Fether drives an FRC Systemcore robot from an iPhone: on-screen sticks and buttons, or a USB/Bluetooth game controller. The phone is the robot's Driver Station: it speaks the official FRC Driver Station protocol, enables the robot in Teleop or Auto, appears to robot code as an Xbox controller, and shows robot state, battery and console lines. Success: a driver connects, enables, and drives with confidence, and can disable instantly.

## Positioning

A tether to the robot that weighs almost nothing: no Driver Station laptop, just the phone. The name is a portmanteau, "tether" + "feather": the light version of the tether.

## Operating Context

iPhone only, iOS 17+. Landscape is the controller; portrait is the control panel. Local network to the robot (Driver Station protocol: UDP 1110, TCP 1740). Intended for practice, outreach and pit testing. Not competition (FMS supports only the official Driver Station). Robot code needs no changes: it reads `XboxController(0)`.

## Capabilities and Constraints

- Screens: landscape controller (fixed gamepad, status corners, edge glow for safety state, three-finger enable/disable gestures, first-run gesture tutorial); portrait panel with Drive, Log and Settings tabs. A game controller is mirrored live on both.
- Safety-critical affordances (Enable/Disable, connection state) must never be ambiguous or decoratively obscured.
- Logo: white and orange feather, supplied by the team (`fether-icon.svg`; derived assets in `branding/` and `ios/Fether/Assets.xcassets`).
- Color: the Celsius palette (graphite ground `#16181D`, text `#E8EAED`). Orange belongs to the logo, app icon and launch screen only; the logo shown inside the app is the grayscale mark (`branding/fether-mark-gray.svg`). In-app accents and highlights (pressed, selected, tint) are grayscale or translucent; the only color in the UI is state (lime enabled, gold pending, coral disabled/fault, blue no link).
- Naming: the product name is **Fether** (not "Feather"). The codebase was renamed from PhoneDrive to Fether everywhere. The NT4 `/Fether/...` topics and the `FetherController` robot libraries were later replaced by the Driver Station protocol; robot code that used them should switch to `XboxController(0)`.

## Brand Commitments

Name: Fether. Concept: tether + feather (a light tether). No other binding assets, colors, or fonts.

Typography: IBM Plex Sans for words, IBM Plex Mono for anything measured or stated (OFL, bundled in `ios/Fether/Fonts/`). Nine roles in `Theme.swift` (`fetherDisplay` through `fetherOverline`), all relative to system text styles so they follow Dynamic Type; the wide uppercase mono chrome is capped at `xxxLarge`, the landscape controller at `xxxLarge`, the portrait panel at `accessibility3`. Plex PostScript names are irregular (`IBMPlexSans-Medm`, `-SmBld`); use the role fonts, never `.custom` directly.

## Evidence on Hand

README.md describes setup, wire format, safety model. The logo lives in `branding/`. Do not fabricate user numbers or team names.

## Product Principles

1. Safety state is always legible at a glance: stopped, disabled, enabled, and disconnected must be unmistakable even in glare.
2. Light, not flimsy: the brand idea is lightness, but controls must feel precise and trustworthy.
3. The controls are the interface; chrome stays out of the driver's thumbs.
4. One name everywhere: Fether in the app, repo, command-line tool and docs.

## Accessibility & Inclusion

High contrast for outdoor/gym glare; state must not rely on color alone (text labels and shapes accompany color). Large hit targets for stressed, one-handed use.
