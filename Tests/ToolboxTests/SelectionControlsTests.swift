import SwiftUI
import XCTest
@testable import Toolbox

/// Snapshot the actual controls without changing focus, user preferences or device settings.
final class SelectionControlsTests: XCTestCase {
    @MainActor private func pixels<Content: View>(_ content: Content, dark: Bool, active: Bool) throws -> RGBAPixels {
        let view = content.background(Theme.card).environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.controlActiveState, active ? .key : .inactive)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try RGBAPixels(XCTUnwrap(bitmap.cgImage), alpha: .premultipliedLast)
    }

    private struct Colors {
        var green = 0, red = 0, orange = 0, blue = 0
        var blueY = 0
        init(_ pixels: RGBAPixels) throws {
            for y in 0..<pixels.height {
                for x in 0..<pixels.width {
                    let pixel = try pixels.components(x, y)
                    let r = Int(pixel.r), g = Int(pixel.g), b = Int(pixel.b)
                    if g - max(r, b) > 35 { green += 1 }
                    if r - max(g, b) > 80 && abs(g - b) < 42 { red += 1 }
                    if r - g > 55 && g - b > 65 { orange += 1 }
                    if b - r > 65 && b > g { blue += 1; blueY += y }
                }
            }
        }
    }

    @MainActor func testConnectedIncludesGreenTextAndRedDisconnectInBothAppearances() async throws {
        let files = try meetingFiles()
        let fixture = MeetingPlanFixture()
        try files.store([fixture.first], in: "accounts.json")
        try fixture.save(fixture.first)
        let model = MeetingModel(files: files, planServices: fixture.services)
        await model.open(registerQuit: false)
        try await waitUntil("the fictional plan connects") { model.login == nil }
        XCTAssertTrue(model.canUsePlan)
        let view = MeetingPlanSettings().frame(width: 410).environment(model)
        for dark in [true, false] {
            for active in [true, false] {
                let image = try pixels(view, dark: dark, active: active)
                let colors = try Colors(image)
                // The checkmark alone is smaller than this threshold.
                let scale = image.width / 410
                XCTAssertGreaterThan(colors.green, 80 * scale * scale)
                XCTAssertGreaterThan(colors.red, 800 * scale * scale)
            }
        }
        model.connect(fixture.first, disconnect: true)
        try await waitUntil("the fictional account disconnects") { model.login == nil }
        let signedOut = try Colors(pixels(view, dark: true, active: true))
        XCTAssertEqual(signedOut.green, 0)
        XCTAssertEqual(signedOut.red, 0)
    }

    @MainActor func testWarmUpIsOrangeOnlyWhenAvailableAndReadyIsGreen() throws {
        for dark in [true, false] {
            for active in [true, false] {
                for status in [MeetingWarmupStatus.optional, .ready, .checking, .active] {
                    let view = MeetingWarmupAction(status: status) {}
                    let image = try pixels(view, dark: dark, active: active)
                    let colors = try Colors(image)
                    XCTAssertEqual(colors.orange > image.width * image.height / 4, status == .optional)
                    XCTAssertEqual(colors.green > 25, status == .ready)
                }
            }
        }
    }

    @MainActor func testCalendarSuccessRequiresCompletedSyncAndNoNewFailure() throws {
        for direct in [true, false] {
            for (busy, failed, updated) in [(false, false, false), (true, false, true), (false, false, true), (false, true, true)] {
                let status = MeetingCalendarStatus(direct: direct, busy: busy, failed: failed, updated: updated ? Date() : nil)
                let colors = try Colors(pixels(status, dark: true, active: false))
                XCTAssertEqual(colors.green > 25, updated && !busy && !failed)
                XCTAssertEqual(colors.red > 25, failed)
            }
        }
    }

    @MainActor func testNativeRadioDotFollowsSelectionEvenWithoutFocus() throws {
        for dark in [true, false] {
            var centers = [Double]()
            for selection in [false, true] {
                let radio = Picker("Options", selection: .constant(selection)) {
                    Text("First").tag(false)
                    Text("Second").tag(true)
                }.toolboxRadioGroup()
                let image = try pixels(radio, dark: dark, active: false)
                let colors = try Colors(image)
                XCTAssertGreaterThan(colors.blue, 50)
                centers.append(Double(colors.blueY) / Double(max(1, colors.blue) * image.height))
            }
            let first = try XCTUnwrap(centers.first)
            let last = try XCTUnwrap(centers.last)
            XCTAssertGreaterThan(abs(last - first), 0.35)
        }
    }

    @MainActor func testStatusColorsHaveReadableContrastOnTheirBackgrounds() {
        for dark in [true, false] {
            var environment = EnvironmentValues()
            environment.colorScheme = dark ? .dark : .light
            func rgb(_ color: Color) -> RGBAColor {
                let result = color.resolve(in: environment)
                return RGBAColor(red: Double(result.red), green: Double(result.green), blue: Double(result.blue))
            }
            for surface in [Theme.background, Theme.card, Theme.inset] {
                for color in [Theme.success, Theme.caution, Theme.error] {
                    let contrast = ColorContrast(text: rgb(color), background: rgb(surface))
                    XCTAssertTrue(contrast.aaNormal, "Dark \(dark), \(rgb(color)) on \(rgb(surface)) has \(contrast.text)")
                }
            }
            XCTAssertTrue(ColorContrast(text: rgb(Theme.attentionText), background: rgb(Theme.attention)).aaNormal)
            XCTAssertTrue(ColorContrast(text: rgb(Theme.prominentText), background: rgb(Theme.warning)).aaNormal)
            XCTAssertTrue(ColorContrast(text: rgb(Theme.prominentText), background: rgb(Theme.selectionFill)).aaNormal)
        }
    }

    @MainActor func testOptionsAndNarrowToolbarsFitTheirLongestSegmentLabels() throws {
        try fits(ResizeMode.allCases, width: 188, size: .small, text: \.label)
        try fits(CompressLevel.allCases, width: 188, text: \.label)
        try fits(RedactStyle.allCases, width: 188, text: \.label)
        try fits(RedactImageModel.Scope.allCases, width: 188, text: \.rawValue)
        try fits(FaceBlurStyle.allCases, width: 188, text: \.label)
        try fits(BeautifyShadow.allCases, width: 128, size: .small, text: \.label)
        try fits(AnnotateFormat.allCases, width: 132, text: \.rawValue)
        try fits(BlurStyle.allCases, width: 132, text: \.rawValue)
        try fits(VideoCompressQuality.allCases, width: 188, text: \.rawValue)
        try fits(CaptionStyle.Position.allCases, width: 134, text: \.rawValue)
        try fits(RecordingSourceKind.allCases, width: 240, text: \.rawValue)
        try fits(ColorPickerModel.Mode.allCases, width: 290, text: \.rawValue)
        try fits(LogRange.allCases, width: 480, text: \.rawValue)
        try fits(VaultFilter.allCases, width: 368) { "\($0.title) (999,999)" }
        try fits([StorageExplorerModel.Tab.explore, .hogs], width: 220) { $0 == .explore ? "Explore" : "Space Hogs" }
    }

    @MainActor private func fits<Choice: Hashable>(_ choices: [Choice], width: CGFloat, size: ControlSize = .regular, text: @escaping (Choice) -> String) throws {
        for selected in choices {
            let view = ToolboxTabs(title: "Options", selection: .constant(selected), choices: choices) { Text(text($0)) }
            let host = NSHostingView(rootView: view.controlSize(size).fixedSize())
            XCTAssertLessThanOrEqual(host.fittingSize.width, width, "Check \(Choice.self) with \(text(selected)) selected")
        }
    }
}
