# Windows Manager

Open **Mac → Windows Manager** to arrange an app’s front window without leaving the desktop. This page adapts WindowFlow 0.3.0. Controls stay in Toolbox. There is no separate floating controller.

## First use

1. Choose an open app. Nothing moves until you choose an action. You can arrange the selected app’s front window without switching to it. Toolbox checks its existing permission when you use a command. If macOS blocks it, the status line explains what happened. Retry by choosing the command again.
2. Click **Preview Target** to outline the front window. Choose **Current Display** or pick a destination. To use the inside halves of two monitors, choose **Left Display** and **Right Half**, or **Right Display** and **Left Half**.
3. **Fill Desktop** leaves the Dock and menu bar available, so Finder can sit over your work. Exit native Full Screen first. **Undo Last Arrangement** backs up one move. **Restore Window** returns the selected window to its original position.
4. Use **More Layouts** for top, bottom, corners, thirds and two-thirds. Turn on **Show in menu bar** to act on the foreground app without returning to this page. Pause suspends commands and edge snapping while Toolbox runs.

If a window resizes partway and stays there, choose **Undo Last Arrangement** to go back or choose another layout. If the window stays at its original size and position, you can try another layout straight away. Toolbox stops sending commands to a window if it cannot verify where it ended up.

**Minimize in Full Screen** is off by default. Turn it on, reveal the title bar in Full Screen and click the yellow middle button. Toolbox exits Full Screen and minimizes that window to the Dock. Reopen it to return to Full Screen. Ordinary windows reopen windowed. Keep Toolbox running and the option active. Pausing, switching the option off or quitting forgets pending restores.

For other apps, allow Toolbox in System Settings → Privacy & Security → Accessibility. The app must expose its disabled minimize button, full-screen state and Dock notifications to macOS Accessibility. Toolbox watches pointer movement and left clicks without blocking them. When the pointer reveals the full-screen title bar, a click-through yellow indicator covers the disabled middle button. Toolbox checks the exact button and remembers the window only in memory. It does not record click positions or window titles.

**Snap windows to edges** remembers your setting between launches. Drag a title bar to either side of a display. Pause at a shared edge. Keep dragging onto either free rectangle. It turns blue and previews the matching half of that display. The chooser follows you up and down along the edge. Release on a blue target to snap, or drag past the chooser toward the middle of the display to cancel. Return to the edge to try again during the same drag. You can also release at the edge and click a rectangle. A lock marks only a window snapped by Toolbox in this session. Moving, resizing, minimizing or closing it releases the lock, even if another window has the same size and position. Hold Option to bypass snapping. Dragging Toolbox to the top still fills the desktop.

![Left target highlighted](../../../images/Mac/Window%20Snap%20Left.png) ![Right target highlighted](../../../images/Mac/Window%20Snap%20Right.png) ![Left side locked by a snapped window](../../../images/Mac/Window%20Snap%20Locked.png)

Toolbox tries an equal split first. If an app stops shrinking at a wider size, its neighbor gets the remaining space. A gallery choice can resize the window you just snapped, but never an unrelated window. If both minimum widths cannot fit, choose a different window. Messages dismiss automatically after five seconds.

After a side snap, click a window preview in the free half or click the empty background, press Escape or click × to keep just the first snap. Each eligible document or Finder folder appears separately. Manually arranged windows stay available in the gallery. Other apps require Accessibility access. The picker skips hidden, minimized, full-screen and nonresizable windows and stays closed when nothing qualifies. Window previews use ScreenCaptureKit on this Mac. Without Screen Recording access you can still choose by app icon and title. Open Settings in the picker to review access. Previews and titles are not saved or logged. macOS may also tile windows according to your Mac settings.

## Implementation and checks

Use the Mac tool route, Toolbox’s appearance, Logs and What's New. Selection, Undo and Restore live in memory. The picker uses the chosen app. The menu uses the foreground app. Before writing, the service checks access, display geometry, the same front window in the target app and an unchanged foreground app. It verifies the result and stops if recovery cannot be confirmed. Diagnostics use operation IDs and omit names, titles and document content. No network service is involved.

- [ ] On the signed app, check the Mac card, search, keyboard access, appearance, minimum size and that no floating controller opens.
- [ ] Verify the sidebar starts with Options and has no permission controls. Try a blocked command and retry using the same button. Check Preview Target on a blank window, both displays, repeat placement, undo and restore. Keep sample files disposable and restore the starting frames.
- [ ] Test Finder over a filled window, a second app, a window closing, a display changing, menu hover, pause and resume.
- [ ] Drag Toolbox to both outside edges, the top and both sides of a shared edge. Drag again from a snapped position. Test moving away, Option, Escape, VoiceOver and reduced motion and transparency.
- [ ] Reopen the tool and relaunch Toolbox. Compare the visible version, console messages and SQLite rows for `windows-manager`. Record build, steps, observed results, remaining gaps and test counts in the PR.
