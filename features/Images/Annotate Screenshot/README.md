# Annotate Screenshot

**Category:** Images  
**SF Symbol:** `pencil.and.outline`  
**Catalog entry:** `Sources/Toolbox/Models/ToolCatalog.swift` (id `Images/Annotate Screenshot`)

Mark up a screenshot or draw on a blank canvas.

## Design reference
`images/Images/Annotate Screenshot.png` shows the home-screen card. The editor uses the shared Images styling with a toolbar above the drawing and a 240 pt panel for tool settings and file controls. Copy and Export stay in the toolbar.

## Current state
Built. Code in `Sources/Toolbox/Tools/Images/AnnotateScreenshot/`:

| File | What it holds |
| --- | --- |
| `AnnotationTool.swift` | Tools, shortcuts and availability by mode |
| `AnnotationEraser.swift` | Round brush cursor, stroke targeting and splitting lines and pen strokes |
| `AnnotationCut.swift` | Local masks for erasing part of a shape, label, arrow, highlight or numbered step |
| `AnnotateScreenshot.swift` | Annotations, styles, geometry, shared renderer, blur cache and PNG/JPEG encoding |
| `BlankCanvas.swift` | Pan, zoom, guide dots, labels, drawing bounds and image rendering |
| `BlankCanvasControls.swift` | Window sessions, navigation and full-screen transitions |
| `CanvasConnections.swift` | Attached arrow ends and shape boundaries |
| `CanvasFile.swift` | Versioned .toolboxcanvas files with embedded pictures |
| `AnnotatePixelSelection.swift` | MS Paint-style Rectangle Select and Free-Form Select: pixel extraction, white fill erase, floating move/stamp, clipboard copy/cut/paste |
| `AnnotateScreenshotModel.swift` | Document, selection, undo/redo, crop, copy and save (`@Observable`, per window) |
| `AnnotateCanvas.swift` | `NSView` canvas: mouse gestures, grips, crop overlay, inline text editor, drop |
| `AnnotateCapture.swift` | Capture Area: `AreaSelector` + ScreenCaptureKit |
| `AnnotateScreenshotView.swift` | Empty state, toolbar, settings and pinned file controls |
| `AnnotatePreview.swift` | Movable canvas preview or draggable screenshot thumbnail |
| `AnnotateExportSheet.swift` | Format and JPEG quality dialog |

Tools and keys: Select `V`, Free-Form Select `F`, Rectangle Select `M`, Arrow `A`, Line `L`, Rectangle `R`, Ellipse `E`, Text `T`, Highlighter `H`, Numbered Step `N`, Pen `P`, Eraser `X`, Add Image `I` on a canvas, Blur `B` (blur or pixelate), Crop `C`, plus New / Clear `⌘N`.

Hover over a tool in the toolbar to see its name and shortcut. The title appears above the tool in the standard workspace and below it in full screen. The [Eraser example](../../../images/Images/Annotation%20Eraser.png) shows the shortcut and size control. The [pink cursor](../../../images/Images/Eraser%20Cursor.png) keeps the icon outside the ring so you can see the cut.

Choose **Eraser** beside Pen on a screenshot or blank canvas. Adjust **Size** and hover to preview exactly what a click will remove. Move away to cancel the preview. Start on a mark to protect neighboring marks, or start in empty space to erase across several marks. A cut through a line or pen stroke leaves independently editable pieces. Shapes, arrows, highlights, text and numbered steps keep their uncut portions. Each drag takes one ⌘Z to undo. Images, grid dots and blur regions stay intact.

Editable canvases containing partial cuts on shapes or text use file version 2 so older versions of Toolbox cannot silently show erased content. The editor still opens version 1 drawings.

- Input: drop or choose an image, paste with ⌘V (image data or a copied file), or Capture Area (needs Screen Recording permission; Toolbox hides itself while you select).
- Style: color (palette + custom), width, shadow, text size, fill for rectangle/ellipse, blur effect and amount. Selecting a mark loads its style into the panel; changing the panel restyles it.
- Screenshot marks are stored in image pixels; widths and text sizes are in "canvas points" (the longest side counts as 900), so they look the same on a small or a 5K screenshot.
- Blur and pixelate are drawn on the screenshot only, under every other mark, and are baked into the export.
- Undo/redo (⌘Z / ⇧⌘Z) covers drawing, moving, restyling, cropping and opening another image. Crop moves the marks with the picture.
- Copy puts the selected pixels on the clipboard when there is a pixel selection. Otherwise it copies the full image. Export offers PNG or JPEG with a quality slider for JPEG. Each export creates a new file in Downloads.
- Tests live in `Tests/ToolboxTests/AnnotateScreenshotTests.swift`, `AnnotatePixelSelectionTests.swift`, `AnnotationEraserTests.swift` and `AnnotateBlankCanvasTests.swift`.

## Blank Canvas

The [example workflow](../../../images/Images/Blank%20Canvas.png) shows a two-way arrow between Review and Revise. Moving either shape keeps the arrow attached.

1. In Images → Annotate Screenshot, click **Blank Canvas** next to Capture Area. Draw in any direction. Turn off **Dot grid** for a plain white background.
2. Drag to make a rectangle or ellipse, then double-click it to add a centered label. Return finishes the label and Shift-Return adds a line. A label stays with its shape. Use Text (T) for standalone text.
3. Choose Arrow (A), select **One Way** or **Two Way** under Direction and drag between shapes. Attached ends follow each shape as you move or resize it. Drag one end away to detach it or onto another shape to reconnect.
4. Paste a picture with ⌘V, drop a file where you want it or press I to pick one. With Select (V), drag the picture to move it. Drag a corner to resize proportionally or a side to stretch it. Blur, Crop and pixel selection are available on screenshots.
5. Drag empty space with Select, hold Space and drag with any drawing tool, or scroll with two fingers to pan. Pinch, use the mouse wheel or press ⌘+ and ⌘− to zoom. Click the percentage or press ⌘1 for actual size. **Fit** (⌘0) keeps the drawing in view as you resize the window until you pan or zoom.
6. **Preview** starts on in the bottom-right corner. Drag anywhere on the preview to move it or clear the checkbox to hide it. **Full Screen** beside Fit keeps the toolbar visible. Show or hide the right panel with its toolbar icon. Exit or Escape returns to the standard workspace.

### Saving a diagram

- **Save Canvas** (⌘S) creates an editable `.toolboxcanvas` file in Downloads. Each copy includes the shapes, labels, arrow connections, pictures and grid preference. Repeated saves get a number. Use **Open Saved Canvas…** on the start screen or **Open…** at the bottom of the canvas panel. You can undo opening another drawing.
- **Copy** (⌘C) and **Export** (⇧⌘S) in the toolbar produce a flat image of the entire drawing, including content outside the window. The background is white. Guide dots, the preview and selection handles stay out of the image. Large drawings scale down to fit a 16,384-pixel side and about 32 million pixels total.
- The file uses a versioned binary property list with embedded PNG images. The editor checks file size (256 MiB), total embedded picture pixels (128 million), annotation values and connector references on save and open. It checks pictures before adding or duplicating them and saves a snapshot in the background. A failed open leaves the current drawing in place.
- Each window has its own document, history, zoom, preview and full-screen controls. Toolbox keeps closed drawings in memory until you quit. Opening another window restores the most recently closed drawing. Save Canvas keeps an editable copy across launches.

## How to use Annotate Screenshot
1. Open Annotate Screenshot and drop an image, press Command-V to paste one, or click Capture Area to select part of the screen.
2. Pick a tool from the toolbar or press its key: A for Arrow, R for Rectangle, T for Text, N for Numbered Step, B for Blur and so on.
3. Set the color, width, shadow and text size. Select an annotation to move or restyle it, and press Command-Z to undo.
4. Click Copy, use Export (⌘S) to choose PNG or JPEG, or drag the screenshot thumbnail into another app. Your original stays untouched.

## Questions
- **How do I draw an arrow on a screenshot on Mac?** Choose Arrow (or press A) and drag from where the arrow starts to where it should point. Hold Shift to keep it straight.
- **Can I add numbered steps?** Yes. Choose Numbered Step (N) and click where each step goes. Every click adds the next number; deleting one renumbers the rest.
- **Can I hide a password or an email address?** Yes. Choose Blur (B), pick Blur or Pixelate and drag over the detail. Blur regions hide the screenshot underneath, never your other annotations. To cover many images at once, or find faces and text automatically, use Redact Image.
- **Does it upload my screenshots?** No. Everything runs on this Mac. (The "is it free" answer of the website copy is not written here; that is a product decision.)

## Not built
Rotation and a Save As panel are unavailable. Zoom and editable files are specific to Blank Canvas. Use Save Canvas for drawings or Export for screenshots before quitting Toolbox.
