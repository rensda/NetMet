import AppKit

/// Where everything is at one size of the panel. Nothing gets scaled: more width and height go to the charts, and the columns below them spread out.
struct PanelLayout {
    /// Of the whole panel, with its border.
    let size: NSSize
    /// How many adapters or disks the list of the device has.
    let sources: Int

    static let standard = PanelLayout(size: PanelScene.size, sources: 0)

    /// Between the border on the left and the one on the right.
    var width: CGFloat { size.width - 2 }
    var contentWidth: CGFloat { width - 2 * PanelScene.margin }

    /// The height above the standard one.
    private var extra: CGFloat { max(0, size.height - PanelScene.size.height) }
    /// What a list with too many rows needs of it, at most half.
    private var sourceExtra: CGFloat {
        sources > PanelScene.visibleSources ? min(CGFloat(sources) * PanelScene.rowHeight - PanelScene.sourceListHeight, (extra / 2).rounded(.down)) : 0
    }
    /// The chart gets the rest.
    var chartExtra: CGFloat { extra - sourceExtra }
    var chartHeight: CGFloat { 351 + chartExtra }
    /// Chart and settings together, or a page.
    var bodyHeight: CGFloat { 489 + extra }

    var sourceListHeight: CGFloat { PanelScene.sourceListHeight + sourceExtra }
    var sourceScrollLimit: CGFloat { sources > PanelScene.visibleSources ? CGFloat(sources) * PanelScene.rowHeight - sourceListHeight : 0 }
    /// How much of the body is hidden if the panel is lower than usual.
    var scrollLimit: CGFloat { max(0, PanelScene.size.height - size.height) }

    /// The visible part between tabs and tools, inside the border.
    var body: NSRect {
        NSRect(x: 0, y: PanelScene.tabHeight, width: width, height: size.height - 2 - PanelScene.tabHeight - PanelScene.toolHeight)
    }

    /// The left and right edge of a tab, on whole points.
    func tabFrame(_ index: Int, of count: Int) -> NSRect {
        let left = (width * CGFloat(index) / CGFloat(count)).rounded()
        let right = (width * CGFloat(index + 1) / CGFloat(count)).rounded()
        return NSRect(x: left, y: 0, width: right - left, height: PanelScene.tabHeight)
    }

    /// The three columns below the chart. Only the fans have none. They share the whole width, but do not get much wider than their content.
    func columns(of device: PanelDevice) -> [(x: CGFloat, width: CGFloat)] {
        let gap: CGFloat = 32
        /// At the standard size.
        let widths: [CGFloat] = switch device {
        case .network: [116, 224, 194]
        case .disk: [96, 264, 174]
        case .cpu: [136, 182, 216]
        case .gpu, .memory: [184, 176, 174]
        case .cooling: []
        case .power: [208, 176, 150]
        }
        let stretch = (contentWidth + gap) / (widths.reduce(0, +) + CGFloat(widths.count) * gap)
        var columns: [(x: CGFloat, width: CGFloat)] = []
        var left: CGFloat = 0
        for width in widths {
            let space = (width + gap) * stretch - gap
            columns.append((x: PanelScene.margin + (left * stretch).rounded(), width: min(1.5 * width, space).rounded(.down)))
            left += width + gap
        }
        return columns
    }

    // MARK: Pages

    /// Longer lines would be hard to read.
    var pageWidth: CGFloat { min(contentWidth, 800) }
    /// How far a page is moved to the right, so that it is in the middle.
    var pageX: CGFloat { ((contentWidth - pageWidth) / 2).rounded() }

    /// One of `count` places side by side on a page, on whole points.
    func pageColumn(_ index: Int, of count: Int, gap: CGFloat, in width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let left = ((width + gap) * CGFloat(index) / CGFloat(count)).rounded()
        let right = ((width + gap) * CGFloat(index + 1) / CGFloat(count)).rounded()
        return (x: left, width: right - left - gap)
    }
}
