import AppKit
import QuartzCore
import SwiftUI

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

struct HeaderArt {
  let name: String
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
      LinearGradient(stops: [
        .init(color: Color(rgba: 0x00000066), location: 0),
        .init(color: theme.bgClear, location: 0.30),
        .init(color: theme.bgVeil, location: 0.72),
        .init(color: theme.bg, location: 1),
      ], startPoint: .top, endPoint: .bottom)
      if chrome == .picture {
        TrafficLights().offset(x: TrafficLights.inset, y: TrafficLights.inset)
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

private struct TitleBarProbe: NSViewRepresentable {
  let report: (CGFloat) -> Void

  func makeNSView(context: Context) -> Probe { Probe(report: report) }
  func updateNSView(_ view: Probe, context: Context) { view.updateTitleBar() }

  final class Probe: NSView {
    let report: (CGFloat) -> Void

    init(report: @escaping (CGFloat) -> Void) {
      self.report = report
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      updateTitleBar(onAttach: true)
    }

    func updateTitleBar(onAttach: Bool = false) {
      guard let window else { return }
      if #available(macOS 26, *), window.toolbar != nil {
        window.toolbar = nil
      } else if !onAttach {
        return
      }
      let height = window.frame.height - window.contentLayoutRect.height
      DispatchQueue.main.async { [report] in report(height) }
    }
  }
}

extension View {
  func underTitleBar() -> some View { modifier(UnderTitleBar()) }
}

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

struct StageArt {
  let name: String
  let logo: ArtPlacement
  let backdrop: ArtPlacement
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

private struct RenderedPicture: @unchecked Sendable {
  let rep: NSBitmapImageRep
}

@MainActor
enum KitPicture {
  nonisolated private static let encoders: DispatchGroup = {
    atexit { KitPicture.finish() }
    return DispatchGroup()
  }()

  nonisolated static func finish() {
    encoders.wait()
  }

  static func write<V: View>(_ view: V, background: Color, to file: URL) {
    func fail(_ reason: String) -> Never {
      FileHandle.standardError.write(Data("Cannot render \(file.path): \(reason)\n".utf8))
      exit(1)
    }
    guard let appearance = NSAppearance(named: .darkAqua) else { fail("dark appearance unavailable") }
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
    for _ in 0..<3 {
      CATransaction.flush()
      RunLoop.current.run(until: Date().addingTimeInterval(0.01))
      host.layoutSubtreeIfNeeded()
    }

    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fail("bitmap allocation failed") }
    rep.size = size
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else { fail("graphics context unavailable") }
    appearance.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      NSColor(background).setFill()
      CGRect(origin: .zero, size: size).fill()
      NSGraphicsContext.restoreGraphicsState()
      host.cacheDisplay(in: host.bounds, to: rep)
    }
    window.close()
    let picture = RenderedPicture(rep: rep)
    DispatchQueue.global(qos: .userInitiated).async(group: encoders) {
      do {
        guard let png = picture.rep.representation(using: .png, properties: [:]) else {
          throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: file)
      } catch {
        FileHandle.standardError.write(Data("Cannot write \(file.path): \(error.localizedDescription)\n".utf8))
        _exit(1)
      }
    }
  }
}
