# Generates the launch skeleton: the panel's Drive tab in portrait and the gamepad
# (on GamepadView's 2622 x 1206 canvas) at compact height. Rounded blocks use the
# LaunchPlate/LaunchBar images, because launch screens allow no runtime attributes.
# Usage (from ios/): python3 Tools/launch_screen.py Fether/LaunchScreen.storyboard
import itertools, sys
ids = itertools.count(1)
def nid(p): return f"{p}-{next(ids):03d}"

BG = (0.086, 0.094, 0.114)
RAISED = (0.114, 0.125, 0.149)
HIGH = (0.149, 0.165, 0.192)
RULE = (0.212, 0.231, 0.267)

def color(key, c):
    return f'<color key="{key}" red="{c[0]}" green="{c[1]}" blue="{c[2]}" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>'

def block(vid, c, radius, sub="", extra=""):
    # Launch screens allow no runtime attributes, so rounded blocks are 9-slice images.
    if radius:
        img = "LaunchPlate" if c == RAISED else "LaunchBar"
        return f'''<imageView clipsSubviews="YES" userInteractionEnabled="NO" contentMode="scaleToFill" translatesAutoresizingMaskIntoConstraints="NO" image="{img}" id="{vid}"/>'''
    return f'''<view contentMode="scaleToFill" translatesAutoresizingMaskIntoConstraints="NO" id="{vid}">{color("backgroundColor", c)}</view>'''

def k(first, fa, rel=None, second=None, sa=None, const=None, mult=None, prio=None, rel_kind=None):
    cid = nid("cst")
    s = f'<constraint firstItem="{first}" firstAttribute="{fa}"'
    if rel_kind: s += f' relation="{rel_kind}"'
    if second: s += f' secondItem="{second}" secondAttribute="{sa}"'
    if mult is not None: s += f' multiplier="{mult:.5f}"'
    if const is not None: s += f' constant="{const}"'
    if prio: s += f' priority="{prio}"'
    return cid, s + f' id="{cid}"/>'

def fixed(v, w=None, h=None):
    out = []
    if w is not None: out.append(k(v, "width", const=w)[1])
    if h is not None: out.append(k(v, "height", const=h)[1])
    return out

# ---------- Landscape: gamepad on the 2622 x 1206 canvas ----------
W, H = 2622.0, 1206.0
canvas = "LSC-cnv"
rects = []
# D-pad keys: the drawn key sits inset from each arm's bounds, ~140 units square,
# centered 175 units out from (343, 360).
key = 140.0
for dx, dy in [(0, -175), (0, 175), (-175, 0), (175, 0)]:
    rects.append(((343.0 + dx - key/2, 360.4 + dy - key/2, key, key), RAISED, 6))
for x, y in [(743.2, 46.6), (743.2, 268.5), (1351.1, 46.6), (1351.1, 268.5)]:
    rects.append(((x, y, 527.7, 183.8), RAISED, 6))
for x in (632.4, 1351.1):
    rects.append(((x, 521.6, 638.4, 638.4), RAISED, 8))
for cx, cy in [(2261.6, 157.9), (2059.2, 360.4), (2464.1, 360.4), (2261.6, 562.8)]:
    rects.append(((cx-key/2, cy-key/2, key, key), RAISED, 6))
# Status corners: two short bars where the status and mode clusters sit.
rects.append(((40, 1060, 330, 46), HIGH, 4))
rects.append(((40, 1124, 220, 36), HIGH, 4))
rects.append(((2252, 1060, 330, 46), HIGH, 4))
rects.append(((2362, 1124, 220, 36), HIGH, 4))

canvas_subs, canvas_cons = [], []
for (x, y, rw, rh), col, rad in rects:
    v = nid("blk")
    canvas_subs.append(block(v, col, rad))
    canvas_cons.append(k(v, "centerX", second=canvas, sa="centerX", mult=2*(x+rw/2)/W)[1])
    canvas_cons.append(k(v, "centerY", second=canvas, sa="centerY", mult=2*(y+rh/2)/H)[1])
    canvas_cons.append(k(v, "width", second=canvas, sa="width", mult=rw/W)[1])
    canvas_cons.append(k(v, "height", second=canvas, sa="height", mult=rh/H)[1])

land = "LSC-lnd"
land_safe = "LSC-lsa"
land_cons = [
    k(canvas, "width", second=canvas, sa="height", mult=W/H)[1],
    k(canvas, "centerX", second=land_safe, sa="centerX")[1],
    k(canvas, "centerY", second=land_safe, sa="centerY")[1],
    k(canvas, "width", rel_kind="lessThanOrEqual", second=land_safe, sa="width", const=-16)[1],
    k(canvas, "height", rel_kind="lessThanOrEqual", second=land_safe, sa="height", const=-20)[1],
    k(canvas, "width", second=land_safe, sa="width", const=-16, prio=750)[1],
    k(canvas, "height", second=land_safe, sa="height", const=-20, prio=750)[1],
]
canvas_xml = f'''<view contentMode="scaleToFill" translatesAutoresizingMaskIntoConstraints="NO" id="{canvas}"><subviews>{"".join(canvas_subs)}</subviews><constraints>{"".join(canvas_cons)}</constraints>{color("backgroundColor", BG)}</view>'''
land_xml = f'''<view contentMode="scaleToFill" translatesAutoresizingMaskIntoConstraints="NO" id="{land}"><subviews>{canvas_xml}</subviews><viewLayoutGuide key="safeArea" id="{land_safe}"/><constraints>{"".join(land_cons)}</constraints>{color("backgroundColor", BG)}</view>'''

# ---------- Portrait: the panel's Drive tab ----------
port = "LSC-prt"
port_safe = "LSC-psa"
subs, cons = [], []
def add(v_xml): subs.append(v_xml)

# Header: wordmark (mark + word) on the left, state on the right.
mark, word, state_dot, state_word = nid("blk"), nid("blk"), nid("blk"), nid("blk")
for v, col, rad in [(mark, HIGH, 13), (word, HIGH, 4), (state_dot, HIGH, 3), (state_word, HIGH, 4)]:
    add(block(v, col, rad))
cons += fixed(mark, 26, 26) + fixed(word, 66, 16) + fixed(state_dot, 12, 12) + fixed(state_word, 84, 12)
cons += [k(mark, "leading", second=port_safe, sa="leading", const=20)[1],
         k(mark, "top", second=port_safe, sa="top", const=6)[1],
         k(word, "leading", second=mark, sa="trailing", const=8)[1],
         k(word, "centerY", second=mark, sa="centerY")[1],
         k(port_safe, "trailing", second=state_word, sa="trailing", const=20)[1],
         k(state_word, "centerY", second=mark, sa="centerY")[1],
         k(state_word, "leading", second=state_dot, sa="trailing", const=8)[1],
         k(state_dot, "centerY", second=mark, sa="centerY")[1]]
rule = nid("blk")
add(block(rule, RULE, 0))
cons += [k(rule, "height", const=1)[1],
         k(rule, "leading", second=port, sa="leading")[1],
         k(rule, "trailing", second=port, sa="trailing")[1],
         k(rule, "top", second=mark, sa="bottom", const=10)[1]]

# Drive tab body, top to bottom, 20 pt margins.
def row(v, top_item, top_attr, spacing, h, col=RAISED, rad=6, width=None):
    add(block(v, col, rad))
    out = [k(v, "leading", second=port_safe, sa="leading", const=20)[1],
           k(v, "top", second=top_item, sa=top_attr, const=spacing)[1],
           k(v, "height", const=h)[1]]
    if width is None:
        out.append(k(port_safe, "trailing", second=v, sa="trailing", const=20)[1])
    else:
        out.append(k(v, "width", const=width)[1])
    return out

head_mark, head_word, head_detail = nid("blk"), nid("blk"), nid("blk")
add(block(head_mark, HIGH, 4)); add(block(head_word, HIGH, 4)); add(block(head_detail, HIGH, 3))
cons += fixed(head_mark, 22, 22) + fixed(head_word, 150, 26) + fixed(head_detail, 120, 10)
cons += [k(head_mark, "leading", second=port_safe, sa="leading", const=20)[1],
         k(head_word, "top", second=rule, sa="bottom", const=20)[1],
         k(head_mark, "centerY", second=head_word, sa="centerY")[1],
         k(head_word, "leading", second=head_mark, sa="trailing", const=14)[1],
         k(head_detail, "leading", second=head_word, sa="leading")[1],
         k(head_detail, "top", second=head_word, sa="bottom", const=8)[1]]

en, dis = nid("blk"), nid("blk")
add(block(en, RAISED, 6)); add(block(dis, RAISED, 6))
cons += [k(en, "leading", second=port_safe, sa="leading", const=20)[1],
         k(en, "top", second=head_detail, sa="bottom", const=22)[1],
         k(en, "height", const=96)[1],
         k(dis, "leading", second=en, sa="trailing", const=12)[1],
         k(port_safe, "trailing", second=dis, sa="trailing", const=20)[1],
         k(dis, "top", second=en, sa="top")[1],
         k(dis, "height", second=en, sa="height")[1],
         k(dis, "width", second=en, sa="width")[1]]

lbl1, seg, lbl2, plate = nid("blk"), nid("blk"), nid("blk"), nid("blk")
cons += row(lbl1, en, "bottom", 22, 10, HIGH, 3, width=44)
cons += row(seg, lbl1, "bottom", 8, 52)
cons += row(lbl2, seg, "bottom", 22, 10, HIGH, 3, width=52)
cons += row(plate, lbl2, "bottom", 8, 196)

# Tab bar: rule above, three items over the bottom safe area.
tab_rule = nid("blk")
add(block(tab_rule, RULE, 0))
cons += [k(tab_rule, "height", const=1)[1],
         k(tab_rule, "leading", second=port, sa="leading")[1],
         k(tab_rule, "trailing", second=port, sa="trailing")[1],
         k(port_safe, "bottom", second=tab_rule, sa="bottom", const=54)[1]]
for m in (1/3, 1.0, 5/3):
    icon, text = nid("blk"), nid("blk")
    add(block(icon, HIGH, 4)); add(block(text, HIGH, 3))
    cons += fixed(icon, 22, 20) + fixed(text, 36, 8)
    cons += [k(icon, "centerX", second=port_safe, sa="centerX", mult=m)[1],
             k(icon, "top", second=tab_rule, sa="bottom", const=8)[1],
             k(text, "centerX", second=icon, sa="centerX")[1],
             k(text, "top", second=icon, sa="bottom", const=6)[1]]

port_xml = f'''<view contentMode="scaleToFill" translatesAutoresizingMaskIntoConstraints="NO" id="{port}"><subviews>{"".join(subs)}</subviews><viewLayoutGuide key="safeArea" id="{port_safe}"/><constraints>{"".join(cons)}</constraints>{color("backgroundColor", BG)}</view>'''

# ---------- Root: one skeleton per orientation ----------
root = "LSC-root"
def pin(v):
    return [k(v, a, second=root, sa=a) for a in ("top", "bottom", "leading", "trailing")]
pp, lp = pin(port), pin(land)
root_cons = "".join(s for _, s in pp + lp)
def refs(lst): return "".join(f'<exclude reference="{i}"/>' for i, _ in lst)
def incs(lst): return "".join(f'<include reference="{i}"/>' for i, _ in lst)

xml = f'''<?xml version="1.0" encoding="UTF-8"?>
<!-- Generated launch skeleton: portrait draws the panel, compact height draws the gamepad. -->
<document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="23504" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="LSC-vc">
    <dependencies>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="23506"/>
        <capability name="Safe area layout guides" minToolsVersion="9.0"/>
        <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
    </dependencies>
    <scenes>
        <scene sceneID="LSC-scn">
            <objects>
                <viewController id="LSC-vc" sceneMemberID="viewController">
                    <view key="view" contentMode="scaleToFill" id="{root}">
                        <rect key="frame" x="0.0" y="0.0" width="393" height="852"/>
                        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
                        <subviews>{port_xml}{land_xml}</subviews>
                        {color("backgroundColor", BG)}
                        <constraints>{root_cons}</constraints>
                        <variation key="default">
                            <mask key="subviews"><exclude reference="{land}"/></mask>
                            <mask key="constraints">{refs(lp)}</mask>
                        </variation>
                        <variation key="heightClass=compact">
                            <mask key="subviews"><include reference="{land}"/><exclude reference="{port}"/></mask>
                            <mask key="constraints">{incs(lp)}{refs(pp)}</mask>
                        </variation>
                    </view>
                </viewController>
                <placeholder placeholderIdentifier="IBFirstResponder" id="LSC-fr" userLabel="First Responder" sceneMemberID="firstResponder"/>
            </objects>
        </scene>
    </scenes>
    <resources>
        <image name="LaunchPlate" width="12" height="12"/>
        <image name="LaunchBar" width="6" height="6"/>
    </resources>
</document>
'''
open(sys.argv[1], "w").write(xml)
