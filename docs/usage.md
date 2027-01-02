# Usage guide

Minamo stays in the menu bar and keeps sending video even when its window is closed.

The interface is in Japanese, so this guide gives the Japanese labels where you need to find them.

## How a scene works

```
source → effects → merge → effects → final output → virtual camera
```

| Node | Japanese | What it does |
|---|---|---|
| Source | ソース | Video from a Syphon app, an image, text, a solid color, or a moving pattern (模様) |
| Effect | エフェクト | One filter with its settings |
| Stack | エフェクト合成 | Applies the connected effects to one video, from the top down |
| Merge | レイヤー合成 | Layers several videos. Higher inputs are in front |
| Value | 値 | A number that can drive several settings at once |
| Number cycle | 数値の周期 | Picks a new random number at each interval |
| On/off cycle | オン・オフの周期 | Switches a node on for a while at each interval |
| Final output | 最終出力 | What the camera shows |

New sources go in front of everything else. Every setting is changed on the node itself.

## Preview

| Action | Result |
|---|---|
| Drag | Move, snapping to edges and centers. The selected source can be dragged even when it is covered |
| Drag a corner or an edge | Resize. Hold Shift to change the aspect ratio |
| Option + drag a corner or an edge | Crop. Filters apply to the cropped shape |
| Hold Command | Turn off snapping |
| Arrow keys | Move by 1 pixel, or 10 with Shift |
| Right-click | Fit, center, reset, change the stacking order, and so on |
| Drop an image | Add it as a source |

## Node editor

Sockets of the same color connect to each other: yellow is video, purple is an effect, gray is a number, and pink is on/off.

### Adding and connecting

| Action | Result |
|---|---|
| Shift + A, or right-click | Add a node. Type to search by name, effect or file name |
| Drag from socket to socket | Connect. Drop on empty space to choose a node to add there |
| Drag the end of a link | Reconnect it, or drop it on empty space to remove it |
| Click a link, then Delete | Remove the link |
| Option + click a socket | Remove all of its links |
| Drop a node on a link | Insert it |
| Option + drag a node | Pull it out of its link. The two sides reconnect |
| Drop an image or a `.metal` file | Add an image source, or import a filter |

An effect is used in one of two ways. Put it directly into a video link, or connect its purple socket to a stack. While one is in use, the sockets for the other are blocked. One effect can connect to any number of stacks.

### Editing

| Action | Result |
|---|---|
| Drag a value sideways | Change it. Hold Shift for finer steps |
| Double-click a value | Type a number |
| Right-click a value | Reset it to the default |
| Click オン / オフ, or M | Switch the node on or off |
| Click 元の絵も重ねる | For filters drawn behind the original, such as shadows: show the original as well, or only the shadow |
| Drag a row of a stack or merge node | Change the order |
| Click the arrow in an effect's header, or H | Fold the settings |
| Click the number in an effect's header | Stop sharing its settings with other nodes |
| Click the lock on a source | Keep it from moving in the preview |
| Double-click a node's name | Rename it |
| Shift + D / Option + D | Duplicate / duplicate with shared settings |
| Command + C, X, V | Copy, cut and paste, also between scenes |
| X or Delete | Delete. The two sides reconnect |
| Command + Z | Undo |

### Text

Add a 文字 source, then click its rows to change the text, font, size and color. Option + Return starts a new line while typing. The text stays centered where it is as its size changes.

To make it turn in 3D, connect these two effects after it, in this order:

1. 3D化 gives it a thickness (厚み) and rounded edges (丸み)
2. 回転 turns it and draws its sides. It turns around the vertical axis at first. 軸の向き at 90 makes the axis horizontal, and 軸を奥へ倒す at 90 points it at you

They work on any source with a transparent background. Put them before a merge, because merging makes everything flat again.

### Getting around

| Action | Result |
|---|---|
| Scroll, or Space + drag | Move |
| Pinch, Command + scroll, or mouse wheel | Zoom |
| Home | Show all nodes |
| Option + Command + L | Arrange the nodes |

## Recipes

- **Apply an effect once in a while**: drag from the pink socket on the filter's オン row to empty space, and choose オン・オフの周期. The interval runs from one start to the next, and both the interval and the length can have a range to pick from
- **Vary the strength each time**: connect a 数値の周期 to the gray socket of a setting
- **Drive several settings with one number**: drag from a gray socket to empty space and choose 値, then connect the new node to the other settings
- **Give several sources one shadow**: combine them in a merge node, and apply the shadow after it
- **Distort only the shadow**: turn off 元の絵も重ねる on the shadow, put a glitch below it in the same stack, and connect the source to the top of the merge node as well
- **Add a moving background behind an avatar**: add one from 模様 (patterns), such as 六角形 (hexagons) or 青海波 (overlapping waves), and connect it below the avatar in the merge node. 流れる線 (flowing lines) and 光の粒 (particles) have a transparent background, and so do patterns with 背景の濃さ at 0, so they can go in front of another pattern. For 集中線 (speed lines), insert the filter into the avatar's link

## Scenes

Switch, add, rename, reorder and delete scenes in the シーン menu. The menu bar icon can switch scenes too. Each scene has its own placement and links, while a duplicated scene shares its source contents and filter settings with the original.

## Output and window

- **Size and frame rate**: click the current setting at the top right of the window to choose 1280×720 or 1920×1080, at 30 or 60 fps. It applies to every scene. You can change it during a call, but the size that meeting apps see changes only after every app stops using the camera
- **Layout**: use the button at the right end of the title bar, or 表示 → レイアウト. Double-click the divider to reset it
- **Appearance**: 表示 → 外観 switches between light, dark, and the system setting

## Updating and removing

To update, quit Minamo and drag the new version to Applications. Don't do this during a call: if the camera extension has changed, the camera disappears for a few seconds, and some meeting apps switch to the Mac's real camera.

To remove Minamo, quit it and move it to the Trash. macOS removes the camera extension along with it.

Settings are saved in `~/Library/Application Support/Minamo`.
