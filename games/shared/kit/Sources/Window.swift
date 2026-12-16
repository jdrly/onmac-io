// A launcher's window: the game's picture and wordmark across the top, the body under it, a
// footer. And the stage: the same game inside the pack's window. Both from the frames of
// the design file (not published); a game hands in its art and its views.

import AppKit
import SwiftUI

// A picture in a box. `image` is where the whole picture lies in the box's own coordinates
// (the design crops by drawing the picture larger than the box); nil fits it into the box.
struct ArtPlacement {
  let file: String
  let box: CGRect
  var image: CGRect? = nil
}

struct ArtView: View {
  let art: ArtPlacement

  var body: some View {
    Group {
      if let picture = Kit.art(art.file) {
        if let rect = art.image {
          Color.clear.overlay(alignment: .topLeading) {
            Image(nsImage: picture)
              .resizable()
              .interpolation(.high)
              .frame(width: rect.width, height: rect.height)
              .offset(x: rect.minX, y: rect.minY)
          }
        } else {
          Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        }
      } else {
        Color.clear
      }
    }
    .frame(width: art.box.width, height: art.box.height)
    .clipped()
    .accessibilityHidden(true)
  }
}

// A game's header: the picture behind (its box is the header, 480 by 176), the wordmark on it.
struct HeaderArt {
  let name: String          // what the wordmark says, for VoiceOver
  let hero: ArtPlacement
  let logo: ArtPlacement
}

enum LauncherMetrics {
  static let width: CGFloat = 480
  static let headerHeight: CGFloat = 176
  static let side: CGFloat = 24
}

struct LauncherHeader: View {
  let art: HeaderArt
  @Environment(\.theme) private var theme
  @Environment(\.kitChrome) private var chrome

  var body: some View {
    ZStack(alignment: .topLeading) {
      ArtView(art: art.hero)
      // dark at the very top for the window's buttons, then into the window's colour at the bottom
      LinearGradient(stops: [
        .init(color: Color(rgba: 0x00000066), location: 0),
        .init(color: theme.bgClear, location: 0.30),
        .init(color: theme.bgVeil, location: 0.72),
        .init(color: theme.bg, location: 1),
      ], startPoint: .top, endPoint: .bottom)
      if chrome == .picture {
        TrafficLights().offset(x: 16, y: 16)
      }
      ArtView(art: art.logo)
        .offset(x: art.logo.box.minX, y: art.logo.box.minY)
        .accessibilityHidden(false)
        .accessibilityLabel(art.name)
        .accessibilityAddTraits(.isHeader)
    }
    .frame(width: LauncherMetrics.width, height: LauncherMetrics.headerHeight, alignment: .topLeading)
    .clipped()
  }
}

// The whole window of one game. Its height is what its content needs.
struct LauncherWindow<Content: View>: View {
  let art: HeaderArt
  @ViewBuilder let content: () -> Content
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      LauncherHeader(art: art)
      VStack(alignment: .leading, spacing: 22) {
        content()
      }
      .padding(EdgeInsets(top: 14, leading: LauncherMetrics.side, bottom: 22, trailing: LauncherMetrics.side))
      .frame(width: LauncherMetrics.width, alignment: .leading)
    }
    .frame(width: LauncherMetrics.width)
    .background(theme.bg)
    .foregroundStyle(theme.fg)
  }
}

// For a window without a title bar (.windowStyle(.hiddenTitleBar)) that is as high as its
// content (.windowResizability(.contentSize)): the content starts at the window's top edge,
// under the window's buttons. SwiftUI makes such a window as high as its content plus the
// title bar it does not show (measured on macOS 27: 32 pt too high); this moves the content
// up by that height, which takes it off the window's again.
private struct UnderTitleBar: ViewModifier {
  @State private var titleBar = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height

  func body(content: Content) -> some View {
    content
      .padding(.top, -titleBar)
      .background(TitleBarProbe { height in
        if height > 0 && height != titleBar { titleBar = height }
      })
  }
}

// The title bar's height of the window the view is in, once it is in one
private struct TitleBarProbe: NSViewRepresentable {
  let report: (CGFloat) -> Void

  func makeNSView(context: Context) -> NSView { Probe(report: report) }
  func updateNSView(_ view: NSView, context: Context) {}

  final class Probe: NSView {
    let report: (CGFloat) -> Void

    init(report: @escaping (CGFloat) -> Void) {
      self.report = report
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window else { return }
      let height = window.frame.height - window.contentLayoutRect.height
      DispatchQueue.main.async { [report] in report(height) }
    }
  }
}

extension View {
  func underTitleBar() -> some View { modifier(UnderTitleBar()) }
}

// The last line of a window: that the app is unofficial, and on its right the rare actions.
struct LauncherFooter<Trailing: View>: View {
  let text: String
  @ViewBuilder let trailing: () -> Trailing
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .center, spacing: 16) {
      Text(text)
        .kitText(11, line: 15)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      trailing()
    }
  }
}

extension LauncherFooter where Trailing == EmptyView {
  init(text: String) {
    self.init(text: text) { EmptyView() }
  }
}

// MARK: - The stage

// A game inside the pack's window: its wordmark and main action on the left, its settings on
// the right, its picture faded behind. The game's theme has to be set on it.
struct StageArt {
  let name: String
  let logo: ArtPlacement      // its box's size is the wordmark's; the stage puts it at its top left
  let backdrop: ArtPlacement  // its box is the stage
}

struct GameStage<Action: View, Settings: View>: View {
  let art: StageArt
  @ViewBuilder let action: () -> Action
  @ViewBuilder let settings: () -> Settings
  @Environment(\.theme) private var theme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    HStack(alignment: .top, spacing: 24) {
      VStack(alignment: .leading, spacing: 16) {
        ArtView(art: art.logo)
          .frame(height: 56)
          .accessibilityHidden(false)
          .accessibilityLabel(art.name)
          .accessibilityAddTraits(.isHeader)
        action()
      }
      .frame(width: 236, alignment: .leading)
      HStack(alignment: .top, spacing: 16) {
        settings()
      }
      .frame(maxWidth: .infinity, alignment: .topLeading)
    }
    .padding(20)
    .frame(width: art.backdrop.box.width, height: art.backdrop.box.height, alignment: .topLeading)
    .background {
      ZStack {
        ArtView(art: art.backdrop)
        LinearGradient(stops: [
          .init(color: theme.bgRaised, location: 0),
          .init(color: theme.bgRaised, location: 0.34),
          .init(color: theme.bgVeil, location: 1),
        ], startPoint: .leading, endPoint: .trailing)
      }
    }
    .clipShape(shape)
    .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
    .foregroundStyle(theme.fg)
  }
}

// MARK: - Pictures without a window

// Draws a view into a PNG at 2x without putting anything on screen: the view sits in a window
// that is never shown. The window's buttons are the design's three dots (KitChrome.picture).
@MainActor
enum KitPicture {
  static func write<V: View>(_ view: V, background: Color, to file: URL) {
    let appearance = NSAppearance(named: .darkAqua)
    let root = view
      .environment(\.kitChrome, .picture)
      .environment(\.controlActiveState, .key)
      .environment(\.colorScheme, .dark)
      .fixedSize()
    let host = NSHostingView(rootView: root)
    let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 480, height: 400), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = appearance
    window.backgroundColor = NSColor(background)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    let size = host.fittingSize
    window.setContentSize(size)
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    // a turn of the run loop, so that views backed by AppKit have drawn themselves
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))

    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    rep.size = size
    appearance?.performAsCurrentDrawingAppearance {
      if let context = NSGraphicsContext(bitmapImageRep: rep) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(background).setFill()
        CGRect(origin: .zero, size: size).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
      host.cacheDisplay(in: host.bounds, to: rep)
    }
    try? rep.representation(using: .png, properties: [:])?.write(to: file)
    window.close()
  }
}
